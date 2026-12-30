import Foundation

/// Configuration for the decaying hotword memory (forgetting-curve model).
/// Every tunable lives here so the app can expose it in Settings and tests can
/// pin deterministic values.
public struct HotwordMemoryConfig: Codable, Equatable, Sendable {
    /// Half-life of a memory in days: after this many days without use a word
    /// keeps half of its weight.
    public var halfLifeDays: Double
    /// Entries whose effective weight falls below this are pruned.
    public var minEffectiveWeight: Double
    /// Accumulated weight at which an unconfirmed correction becomes a
    /// candidate hotword that is offered to the user once.
    public var promotionThreshold: Double
    /// Maximum words returned per ranking scope (global + one app scope).
    public var maxWordsPerScope: Int
    /// Weight added when a tracked word is seen in a successful transcript.
    public var usageGain: Double
    /// Weight added when the user corrects a mis-transcription to this word.
    public var correctionGain: Double

    public init(
        halfLifeDays: Double = 7,
        minEffectiveWeight: Double = 0.75,
        promotionThreshold: Double = 4.0,
        maxWordsPerScope: Int = 40,
        usageGain: Double = 1.0,
        correctionGain: Double = 2.0
    ) {
        self.halfLifeDays = halfLifeDays
        self.minEffectiveWeight = minEffectiveWeight
        self.promotionThreshold = promotionThreshold
        self.maxWordsPerScope = maxWordsPerScope
        self.usageGain = usageGain
        self.correctionGain = correctionGain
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
    /// False until the user accepted the first promotion offer.
    public var confirmed: Bool
    /// Wrong forms that were corrected into `word`, with occurrence counts.
    public var wrongForms: [String: Int]

    public init(
        word: String,
        scope: String,
        weight: Double = 0,
        hits: Int = 0,
        errors: Int = 0,
        lastSeenAt: Date,
        lastDecayAt: Date,
        confirmed: Bool = false,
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
        self.wrongForms = wrongForms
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
    /// threshold. Stored weight becomes the effective weight at `now`, so a
    /// later decay continues from the same curve.
    public func decayed(_ entries: [HotwordMemoryEntry], at now: Date) -> [HotwordMemoryEntry] {
        var result: [HotwordMemoryEntry] = []
        result.reserveCapacity(entries.count)
        for var entry in entries {
            let effective = effectiveWeight(entry, at: now)
            entry.weight = effective
            entry.lastDecayAt = now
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

    /// Records that `wrong` was corrected to `correct` in `scope`. New entries
    /// start unconfirmed and are offered for promotion once their weight passes
    /// the threshold.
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
            result[index] = entry
        } else {
            var wrongForms: [String: Int] = [:]
            if !cleanWrong.isEmpty { wrongForms[cleanWrong] = 1 }
            result.append(HotwordMemoryEntry(
                word: cleanCorrect,
                scope: targetScope,
                weight: config.correctionGain,
                hits: 0,
                errors: 1,
                lastSeenAt: now,
                lastDecayAt: now,
                confirmed: false,
                wrongForms: wrongForms
            ))
        }
        return result
    }

    // MARK: - Promotion & ranking

    /// Unconfirmed entries that reached the promotion threshold and should be
    /// offered to the user.
    public func pendingPromotions(_ entries: [HotwordMemoryEntry], at now: Date) -> [HotwordMemoryEntry] {
        entries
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
