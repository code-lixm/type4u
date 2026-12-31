import Foundation

/// Tracks whether a remembered hotword was auto-promoted by Type4U or
/// manually added / secondarily replaced by the user.
public enum HotwordOrigin: String, Codable, Equatable, Sendable {
    case auto
    case manual
}

/// Configuration for the decaying hotword memory (forgetting-curve model).
/// Every tunable lives here so the app can expose it in Settings and tests can
/// pin deterministic values.
public struct HotwordMemoryConfig: Codable, Equatable, Sendable {
    /// Half-life of a memory in days: after this many days without use a word
    /// keeps half of its weight.
    public var halfLifeDays: Double
    /// Entries whose effective weight falls below this are pruned.
    public var minEffectiveWeight: Double
    /// Accumulated weight at which a tracked correction promotes into an active
    /// hotword.
    public var promotionThreshold: Double
    /// Maximum words returned per ranking scope (global + one app scope).
    public var maxWordsPerScope: Int
    /// Weight added when a tracked word is seen in a successful transcript.
    public var usageGain: Double
    /// Weight added when the user corrects a mis-transcription to this word.
    public var correctionGain: Double
    /// When true (default), words reaching `promotionThreshold` are promoted
    /// automatically (`confirmed = true`, `origin = .auto`) without blocking on
    /// manual confirmation; users can always edit/replace or delete them later.
    public var autoPromote: Bool

    public init(
        halfLifeDays: Double = 7,
        minEffectiveWeight: Double = 0.75,
        promotionThreshold: Double = 4.0,
        maxWordsPerScope: Int = 40,
        usageGain: Double = 1.0,
        correctionGain: Double = 2.0,
        autoPromote: Bool = true
    ) {
        self.halfLifeDays = halfLifeDays
        self.minEffectiveWeight = minEffectiveWeight
        self.promotionThreshold = promotionThreshold
        self.maxWordsPerScope = maxWordsPerScope
        self.usageGain = usageGain
        self.correctionGain = correctionGain
        self.autoPromote = autoPromote
    }

    public static let `default` = HotwordMemoryConfig()
}

/// One remembered word in one scope. `scope == "*"` is the shared/global layer;
/// any other scope is an app bundle identifier.
public struct HotwordMemoryEntry: Codable, Equatable, Sendable {
    public var word: String
    public var scope: String
    public var weight: Double
    public var hits: Int
    public var errors: Int
    public var lastSeenAt: Date
    public var lastDecayAt: Date
    /// True once promoted into active ASR hotwords (auto-promoted by default).
    public var confirmed: Bool
    /// Distinguishes system auto-promoted hotwords (`.auto`) from user-added or
    /// user-replaced hotwords (`.manual`).
    public var origin: HotwordOrigin
    /// If the user performed a secondary replacement on an auto-promoted word,
    /// keeps the original auto-promoted form for traceability.
    public var originalAutoWord: String?
    /// Wrong forms that were corrected into `word`, with occurrence counts.
    public var wrongForms: [String: Int]

    enum CodingKeys: String, CodingKey {
        case word, scope, weight, hits, errors, lastSeenAt, lastDecayAt
        case confirmed, origin, originalAutoWord, wrongForms
    }

    public init(
        word: String,
        scope: String,
        weight: Double = 0,
        hits: Int = 0,
        errors: Int = 0,
        lastSeenAt: Date,
        lastDecayAt: Date,
        confirmed: Bool = false,
        origin: HotwordOrigin = .auto,
        originalAutoWord: String? = nil,
        wrongForms: [String: Int] = [:]
    ) {
        self.word = word
        self.scope = scope
        self.weight = weight
        self.hits = hits
        self.errors = errors
        self.lastSeenAt = lastSeenAt
        self.lastDecayAt = lastDecayAt
        self.confirmed = confirmed
        self.origin = origin
        self.originalAutoWord = originalAutoWord
        self.wrongForms = wrongForms
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        word = try c.decode(String.self, forKey: .word)
        scope = try c.decode(String.self, forKey: .scope)
        weight = try c.decode(Double.self, forKey: .weight)
        hits = try c.decodeIfPresent(Int.self, forKey: .hits) ?? 0
        errors = try c.decodeIfPresent(Int.self, forKey: .errors) ?? 0
        lastSeenAt = try c.decode(Date.self, forKey: .lastSeenAt)
        lastDecayAt = try c.decode(Date.self, forKey: .lastDecayAt)
        confirmed = try c.decodeIfPresent(Bool.self, forKey: .confirmed) ?? false
        origin = try c.decodeIfPresent(HotwordOrigin.self, forKey: .origin) ?? .auto
        originalAutoWord = try c.decodeIfPresent(String.self, forKey: .originalAutoWord)
        wrongForms = try c.decodeIfPresent([String: Int].self, forKey: .wrongForms) ?? [:]
    }
}

/// Pure forgetting-curve engine. No I/O, no clock: every method takes `at`.
public struct HotwordMemoryEngine: Sendable {
    public static let globalScope = "*"
    public var config: HotwordMemoryConfig

    public init(config: HotwordMemoryConfig = .default) {
        self.config = config
    }

    // MARK: - Decay

    /// Weight after applying exponential decay from `lastSeenAt` to `now`.
    public func effectiveWeight(_ entry: HotwordMemoryEntry, at now: Date) -> Double {
        let elapsedDays = max(0, now.timeIntervalSince(entry.lastSeenAt)) / 86_400
        let halfLife = max(config.halfLifeDays, 0.01)
        return entry.weight * pow(0.5, elapsedDays / halfLife)
    }

    /// Applies decay to every entry and prunes the ones that fell under the
    /// threshold. Also auto-promotes any legacy unconfirmed entry above threshold
    /// when `config.autoPromote` is enabled.
    public func decayed(_ entries: [HotwordMemoryEntry], at now: Date) -> [HotwordMemoryEntry] {
        var result: [HotwordMemoryEntry] = []
        result.reserveCapacity(entries.count)
        for var entry in entries {
            let effective = effectiveWeight(entry, at: now)
            entry.weight = effective
            entry.lastDecayAt = now
            if config.autoPromote && !entry.confirmed && effective >= config.promotionThreshold {
                entry.confirmed = true
                entry.origin = .auto
            }
            if effective >= config.minEffectiveWeight {
                result.append(entry)
            }
        }
        return result
    }

    // MARK: - Recording signals

    /// Marks tracked words that were seen in a successful transcript.
    public func recordingUsage(
        _ entries: [HotwordMemoryEntry],
        words: [String],
        scope: String,
        at now: Date
    ) -> [HotwordMemoryEntry] {
        let wanted = Set(words.map(Self.normalize))
        guard !wanted.isEmpty else { return entries }
        var result = entries
        for index in result.indices {
            guard result[index].scope == scope || result[index].scope == Self.globalScope else { continue }
            guard wanted.contains(Self.normalize(result[index].word)) else { continue }
            result[index].weight = effectiveWeight(result[index], at: now) + config.usageGain
            result[index].hits += 1
            result[index].lastSeenAt = now
            result[index].lastDecayAt = now
        }
        return result
    }

    /// Records that `wrong` was corrected to `correct` in `scope`. When
    /// `config.autoPromote` is true (default), entries reaching `promotionThreshold`
    /// are automatically confirmed with `.auto` origin immediately.
    public func recordingCorrection(
        _ entries: [HotwordMemoryEntry],
        wrong: String,
        correct: String,
        scope: String,
        at now: Date
    ) -> [HotwordMemoryEntry] {
        let cleanCorrect = correct.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanWrong = wrong.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCorrect.isEmpty else { return entries }
        var result = entries
        let targetScope = scope.isEmpty ? Self.globalScope : scope
        if let index = result.firstIndex(where: {
            Self.normalize($0.word) == Self.normalize(cleanCorrect) && $0.scope == targetScope
        }) {
            var entry = result[index]
            entry.weight = effectiveWeight(entry, at: now) + config.correctionGain
            entry.errors += 1
            entry.lastSeenAt = now
            entry.lastDecayAt = now
            if !cleanWrong.isEmpty {
                entry.wrongForms[cleanWrong, default: 0] += 1
            }
            if config.autoPromote && !entry.confirmed && entry.weight >= config.promotionThreshold {
                entry.confirmed = true
                entry.origin = .auto
            }
            result[index] = entry
        } else {
            var wrongForms: [String: Int] = [:]
            if !cleanWrong.isEmpty { wrongForms[cleanWrong] = 1 }
            let autoConfirmed = config.autoPromote && config.correctionGain >= config.promotionThreshold
            result.append(HotwordMemoryEntry(
                word: cleanCorrect,
                scope: targetScope,
                weight: config.correctionGain,
                hits: 0,
                errors: 1,
                lastSeenAt: now,
                lastDecayAt: now,
                confirmed: autoConfirmed,
                origin: .auto,
                wrongForms: wrongForms
            ))
        }
        return result
    }

    /// Performs a user secondary replacement on an existing entry, preserving
    /// its history while marking it `.manual` so it is clearly distinguished
    /// from auto-promoted words.
    public func replacingWord(
        _ entries: [HotwordMemoryEntry],
        originalWord: String,
        newWord: String,
        scope: String,
        at now: Date
    ) -> [HotwordMemoryEntry] {
        let cleanNew = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanNew.isEmpty else { return entries }
        let oldNorm = Self.normalize(originalWord)
        let newNorm = Self.normalize(cleanNew)
        var result = entries
        guard let index = result.firstIndex(where: {
            Self.normalize($0.word) == oldNorm && $0.scope == scope
        }) else {
            return entries
        }
        var updated = result[index]
        if updated.originalAutoWord == nil && updated.origin == .auto {
            updated.originalAutoWord = updated.word
        }
        updated.word = cleanNew
        updated.confirmed = true
        updated.origin = .manual
        updated.weight = max(effectiveWeight(updated, at: now), config.promotionThreshold)
        updated.lastSeenAt = now
        updated.lastDecayAt = now

        // Merge if the target replacement word already exists in the same scope.
        if oldNorm != newNorm,
           let dupIndex = result.firstIndex(where: {
               Self.normalize($0.word) == newNorm && $0.scope == scope
           }),
           dupIndex != index {
            var merged = result[dupIndex]
            merged.word = cleanNew
            merged.confirmed = true
            merged.origin = .manual
            merged.originalAutoWord = merged.originalAutoWord ?? updated.originalAutoWord
            merged.weight = max(effectiveWeight(merged, at: now), updated.weight)
            merged.hits += updated.hits
            merged.errors += updated.errors
            merged.lastSeenAt = now
            merged.lastDecayAt = now
            for (k, v) in updated.wrongForms { merged.wrongForms[k, default: 0] += v }
            result[dupIndex] = merged
            result.remove(at: index)
        } else {
            result[index] = updated
        }
        return result
    }

    // MARK: - Promotion & ranking

    /// Unconfirmed entries that reached the promotion threshold (only non-empty
    /// when `config.autoPromote == false` or before migration).
    public func pendingPromotions(_ entries: [HotwordMemoryEntry], at now: Date) -> [HotwordMemoryEntry] {
        guard !config.autoPromote else { return [] }
        return entries
            .filter { !$0.confirmed && effectiveWeight($0, at: now) >= config.promotionThreshold }
            .sorted { effectiveWeight($0, at: now) > effectiveWeight($1, at: now) }
    }

    /// Hotwords to feed the ASR engine: global layer plus the active app layer,
    /// ranked by effective weight, deduplicated case-insensitively.
    public func rankedWords(
        _ entries: [HotwordMemoryEntry],
        scope: String?,
        at now: Date,
        limit: Int? = nil
    ) -> [String] {
        let cap = limit ?? config.maxWordsPerScope
        let activeScope = scope.flatMap { $0.isEmpty ? nil : $0 }
        let scored = entries.compactMap { entry -> (String, Double)? in
            guard entry.confirmed else { return nil }
            guard entry.scope == Self.globalScope || entry.scope == activeScope else { return nil }
            return (entry.word, effectiveWeight(entry, at: now))
        }
        let sorted = scored.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return lhs.0.localizedCaseInsensitiveCompare(rhs.0) == .orderedAscending
        }
        var seen = Set<String>()
        var words: [String] = []
        for (word, _) in sorted {
            let key = Self.normalize(word)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            words.append(word)
            if words.count >= cap { break }
        }
        return words
    }

    public static func normalize(_ word: String) -> String {
        word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
