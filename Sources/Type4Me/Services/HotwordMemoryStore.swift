import Foundation
import Type4MeReviseCore

/// UserDefaults keys and defaults for the decaying hotword memory.
enum HotwordMemorySettings {
    static let enabledKey = "tf_hotwordMemoryEnabled"
    static let halfLifeDaysKey = "tf_hotwordMemoryHalfLifeDays"
    static let intervalMinutesKey = "tf_hotwordMemoryIntervalMinutes"
    static let sceneScopedKey = "tf_hotwordMemorySceneScoped"
    static let providerKey = "tf_hotwordMemoryLLMProvider"
    static let modelKey = "tf_hotwordMemoryLLMModel"

    static let defaultHalfLifeDays = 7.0
    static let defaultIntervalMinutes = 60
    static let halfLifeOptions: [Double] = [1, 3, 7, 14, 30]
    static let intervalOptions: [Int] = [15, 30, 60, 180, 720, 1440]

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            enabledKey: true,
            halfLifeDaysKey: defaultHalfLifeDays,
            intervalMinutesKey: defaultIntervalMinutes,
            sceneScopedKey: true,
            providerKey: "",
            modelKey: "",
        ])
    }

    static func config(defaults: UserDefaults = .standard) -> HotwordMemoryConfig {
        var config = HotwordMemoryConfig.default
        let halfLife = defaults.double(forKey: halfLifeDaysKey)
        if halfLife > 0 { config.halfLifeDays = halfLife }
        return config
    }

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: enabledKey) == nil { return true }
        return defaults.bool(forKey: enabledKey)
    }

    static func isSceneScoped(defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: sceneScopedKey) == nil { return true }
        return defaults.bool(forKey: sceneScopedKey)
    }

    static func intervalMinutes(defaults: UserDefaults = .standard) -> Int {
        let value = defaults.integer(forKey: intervalMinutesKey)
        return value > 0 ? value : defaultIntervalMinutes
    }
}

/// Persistent store for the forgetting-curve hotword memory.
final class HotwordMemoryStore: @unchecked Sendable {
    static let shared = HotwordMemoryStore()
    static let didChangeNotification = Notification.Name("HotwordMemoryDidChange")

    private let lock = NSLock()
    private let fileURL: URL
    private let defaults: UserDefaults
    private var entries: [HotwordMemoryEntry]

    init(fileURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.entries = Self.readEntries(from: self.fileURL)
    }

    private static func defaultFileURL() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent(AppDataLocation.profileDirectoryName)
        return dir.appendingPathComponent("hotword-memory.json")
    }

    var config: HotwordMemoryConfig {
        HotwordMemorySettings.config(defaults: defaults)
    }

    private var engine: HotwordMemoryEngine {
        HotwordMemoryEngine(config: config)
    }

    func allEntries() -> [HotwordMemoryEntry] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }

    func pendingPromotions(now: Date = Date()) -> [HotwordMemoryEntry] {
        engine.pendingPromotions(allEntries(), at: now)
    }

    func reloadFromDisk() {
        let fresh = Self.readEntries(from: fileURL)
        lock.lock()
        entries = fresh
        lock.unlock()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    // MARK: - Signals

    /// Records a user correction (`wrong` was dictated, user changed it to
    /// `correct`) into the memory, scoped to the app when scene scoping is on.
    func recordCorrection(wrong: String, correct: String, bundleIdentifier: String?, at now: Date = Date()) {
        guard HotwordMemorySettings.isEnabled(defaults: defaults) else { return }
        let scope = resolvedScope(bundleIdentifier)
        mutate { entries, engine in
            entries = engine.recordingCorrection(entries, wrong: wrong, correct: correct, scope: scope, at: now)
        }
    }

    /// Records that the memory's confirmed words appeared in a successful
    /// transcript, strengthening them.
    func recordUsage(in text: String, bundleIdentifier: String?, at now: Date = Date()) {
        guard HotwordMemorySettings.isEnabled(defaults: defaults) else { return }
        let scope = resolvedScope(bundleIdentifier)
        let current = allEntries()
        let words = current
            .filter { $0.confirmed }
            .filter { $0.scope == HotwordMemoryEngine.globalScope || $0.scope == scope }
            .map(\.word)
            .filter { text.range(of: $0, options: [.caseInsensitive]) != nil }
        guard !words.isEmpty else { return }
        mutate { entries, engine in
            entries = engine.recordingUsage(entries, words: words, scope: scope, at: now)
        }
    }

    /// Returns active confirmed entries sorted newest-first, optionally filtered by origin.
    func activePromotedEntries(origin: HotwordOrigin? = nil, now: Date = Date()) -> [HotwordMemoryEntry] {
        let eng = engine
        return allEntries()
            .filter { entry in
                guard entry.confirmed else { return false }
                if let origin, entry.origin != origin { return false }
                return eng.effectiveWeight(entry, at: now) >= eng.config.minEffectiveWeight
            }
            .sorted { lhs, rhs in
                if lhs.lastSeenAt != rhs.lastSeenAt { return lhs.lastSeenAt > rhs.lastSeenAt }
                return eng.effectiveWeight(lhs, at: now) > eng.effectiveWeight(rhs, at: now)
            }
    }

    /// Manually confirms an entry (marks origin `.manual`).
    func confirm(word: String, scope: String, at now: Date = Date()) {
        mutate { entries, _ in
            guard let index = entries.firstIndex(where: {
                HotwordMemoryEngine.normalize($0.word) == HotwordMemoryEngine.normalize(word) && $0.scope == scope
            }) else { return }
            entries[index].confirmed = true
            entries[index].origin = .manual
            entries[index].lastSeenAt = now
        }
    }

    /// Secondary user replacement on an auto-promoted (or existing) entry:
    /// swaps the word to `newWord` and re-labels it `.manual` so it is clearly
    /// distinguished from system auto-promoted hotwords.
    func replaceEntry(originalWord: String, scope: String, with newWord: String, at now: Date = Date()) {
        let cleanNew = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanNew.isEmpty else { return }
        mutate { entries, engine in
            entries = engine.replacingWord(
                entries,
                originalWord: originalWord,
                newWord: cleanNew,
                scope: scope,
                at: now
            )
        }
    }

    /// Replaces matching entries across all scopes (used when user edits a hotword
    /// directly inside the main Vocabulary list).
    func replaceAcrossScopes(originalWord: String, with newWord: String, at now: Date = Date()) {
        let cleanNew = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        let normOld = HotwordMemoryEngine.normalize(originalWord)
        guard !cleanNew.isEmpty, !normOld.isEmpty else { return }
        let matchingScopes = allEntries()
            .filter { HotwordMemoryEngine.normalize($0.word) == normOld }
            .map(\.scope)
        guard !matchingScopes.isEmpty else { return }
        mutate { entries, engine in
            for scope in Set(matchingScopes) {
                entries = engine.replacingWord(
                    entries,
                    originalWord: originalWord,
                    newWord: cleanNew,
                    scope: scope,
                    at: now
                )
            }
        }
    }

    /// Adds a word proposed by the LLM curator. When auto-promote is enabled
    /// (default), it immediately takes effect with `.auto` origin so the user
    /// never has to manually confirm — while still allowing secondary replacement
    /// or deletion at any time.
    func propose(word: String, scope: String, at now: Date = Date()) {
        guard HotwordMemorySettings.isEnabled(defaults: defaults) else { return }
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        mutate { entries, engine in
            if let index = entries.firstIndex(where: {
                HotwordMemoryEngine.normalize($0.word) == HotwordMemoryEngine.normalize(clean) && $0.scope == scope
            }) {
                if engine.config.autoPromote && !entries[index].confirmed {
                    entries[index].confirmed = true
                    entries[index].origin = .auto
                    entries[index].weight = max(entries[index].weight, engine.config.promotionThreshold)
                    entries[index].lastSeenAt = now
                }
                return
            }
            entries.append(HotwordMemoryEntry(
                word: clean,
                scope: scope,
                weight: engine.config.promotionThreshold,
                lastSeenAt: now,
                lastDecayAt: now,
                confirmed: engine.config.autoPromote,
                origin: .auto
            ))
        }
    }

    /// User removed/rejected a memory entry in one scope.
    func dismiss(word: String, scope: String) {
        mutate { entries, _ in
            entries.removeAll {
                HotwordMemoryEngine.normalize($0.word) == HotwordMemoryEngine.normalize(word) && $0.scope == scope
            }
        }
    }

    /// Removes matching memory entries across all scopes (when deleted in VocabularyTab).
    func dismissAcrossScopes(word: String) {
        let norm = HotwordMemoryEngine.normalize(word)
        guard !norm.isEmpty else { return }
        mutate { entries, _ in
            entries.removeAll { HotwordMemoryEngine.normalize($0.word) == norm }
        }
    }

    /// Periodic maintenance: decay weights, prune stale entries, and keep the
    /// cache invalidation hooks in sync.
    @discardableResult
    func runMaintenance(now: Date = Date()) -> Int {
        var count = 0
        mutate { entries, engine in
            entries = engine.decayed(entries, at: now)
            count = entries.count
        }
        return count
    }

    // MARK: - ASR hotword resolution

    /// Hotwords for a recording: the global user/builtin list plus the active
    /// app's confirmed memory words (and global memory words), ranked by weight.
    func effectiveHotwords(for bundleIdentifier: String?, at now: Date = Date()) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func append(_ word: String) {
            let key = HotwordMemoryEngine.normalize(word)
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            result.append(word)
        }
        for word in HotwordStorage.loadEffective() { append(word) }
        let scope = HotwordMemorySettings.isSceneScoped(defaults: defaults) ? bundleIdentifier : nil
        let memoryWords = engine.rankedWords(allEntries(), scope: scope, at: now)
        for word in memoryWords { append(word) }
        return result
    }

    // MARK: - Internals

    private func resolvedScope(_ bundleIdentifier: String?) -> String {
        guard HotwordMemorySettings.isSceneScoped(defaults: defaults),
              let bundleIdentifier, !bundleIdentifier.isEmpty
        else { return HotwordMemoryEngine.globalScope }
        return bundleIdentifier
    }

    private func mutate(_ body: (inout [HotwordMemoryEntry], HotwordMemoryEngine) -> Void) {
        lock.lock()
        let engine = self.engine
        var copy = entries
        body(&copy, engine)
        entries = copy
        lock.unlock()
        persist(copy)
        VocabularyHintBuilder.invalidateCache()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    private func persist(_ entries: [HotwordMemoryEntry]) {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            DebugFileLogger.log("hotword memory persist failed: \(error.localizedDescription)")
        }
    }

    private static func readEntries(from url: URL) -> [HotwordMemoryEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([HotwordMemoryEntry].self, from: data)) ?? []
    }
}

/// Runs the memory maintenance asynchronously at a user-configurable interval,
/// and optionally lets a configured LLM propose canonical hotwords from the
/// accumulated mis-transcription forms.
final class HotwordMemoryCoordinator: @unchecked Sendable {
    static let shared = HotwordMemoryCoordinator()

    private let store: HotwordMemoryStore
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    init(store: HotwordMemoryStore = .shared) {
        self.store = store
    }

    func start() {
        guard !AppDataLocation.isRunningTests else { return }
        lock.lock()
        if task != nil { lock.unlock(); return }
        task = Task.detached(priority: .utility) { [weak self] in
            // Run lightweight local decay on startup without making an immediate
            // network LLM request; periodic consolidation runs after each interval.
            if let self, HotwordMemorySettings.isEnabled() {
                _ = self.store.runMaintenance(now: Date())
            }
            while !Task.isCancelled {
                let seconds = UInt64(max(1, HotwordMemorySettings.intervalMinutes()) * 60) * 1_000_000_000
                try? await Task.sleep(nanoseconds: seconds)
                guard !Task.isCancelled, let self else { return }
                await self.runOnce()
            }
        }
        lock.unlock()
    }

    func stop() {
        lock.lock()
        task?.cancel()
        task = nil
        lock.unlock()
    }

    /// One maintenance pass: decay + prune, then optional LLM consolidation.
    func runOnce(now: Date = Date()) async {
        guard HotwordMemorySettings.isEnabled() else { return }
        _ = store.runMaintenance(now: now)
        await HotwordMemoryLLMRefiner.refineIfConfigured(store: store, now: now)
    }
}

/// Optional LLM consolidation step for the hotword memory. The provider and
/// model come from Settings; when no provider/model is configured this is a
/// no-op.
enum HotwordMemoryLLMRefiner {
    private static let lock = NSLock()
    private static var lastRefinedSignature: String?

    private static let prompt = """
    You are a hotword memory curator for a dictation app.
    Given a list of user-corrected words (JSON), return ONLY a JSON array of strings.
    Each string is the canonical hotword worth boosting in speech recognition.
    Drop noise, filler words and single characters. Keep proper nouns, product names and technical terms.
    """

    static func resetSignatureForTesting() {
        lock.lock()
        lastRefinedSignature = nil
        lock.unlock()
    }

    static func refineIfConfigured(store: HotwordMemoryStore, now: Date) async {
        let defaults = UserDefaults.standard
        let providerRaw = defaults.string(forKey: HotwordMemorySettings.providerKey) ?? ""
        let modelOverride = (defaults.string(forKey: HotwordMemorySettings.modelKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let provider: LLMProvider
        if let parsed = LLMProvider(rawValue: providerRaw) {
            provider = parsed
        } else {
            provider = KeychainService.selectedLLMProvider
        }
        guard var config = KeychainService.loadLLMProviderConfig(for: provider)?.toLLMConfig() else { return }
        if !modelOverride.isEmpty {
            config = LLMConfig(
                apiKey: config.apiKey,
                model: modelOverride,
                baseURL: config.baseURL,
                reasoningEffort: config.reasoningEffort
            )
        }
        let unconfirmed = store.allEntries().filter { !$0.confirmed }
        var scopeByNormalizedWord: [String: String] = [:]
        var candidates: [[String: String]] = []
        for entry in unconfirmed {
            let norm = HotwordMemoryEngine.normalize(entry.word)
            if scopeByNormalizedWord[norm] == nil {
                scopeByNormalizedWord[norm] = entry.scope
            }
            for wrong in entry.wrongForms.keys.sorted() {
                candidates.append(["wrong": wrong, "correct": entry.word, "scope": entry.scope])
            }
        }
        guard !candidates.isEmpty else { return }
        let signature = candidates
            .map { "\($0["scope"] ?? "")|\($0["wrong"] ?? "")|\($0["correct"] ?? "")" }
            .sorted()
            .joined(separator: "\n")
        let alreadyRefined: Bool = {
            lock.lock(); defer { lock.unlock() }
            return lastRefinedSignature == signature
        }()
        guard !alreadyRefined else { return }

        guard let payload = try? JSONSerialization.data(withJSONObject: candidates),
              let payloadText = String(data: payload, encoding: .utf8) else { return }
        let client = LLMClientFactory.make(for: provider, bypassProxy: ProxyBypassMode.current.bypassLLM)
        do {
            let response = try await client.process(
                text: payloadText,
                prompt: prompt,
                config: config,
                inputBoundary: .inline
            )
            let words = parseWords(response)
            for word in words {
                let norm = HotwordMemoryEngine.normalize(word)
                let scope = scopeByNormalizedWord[norm] ?? HotwordMemoryEngine.globalScope
                store.propose(word: word, scope: scope, at: now)
            }
            lock.lock()
            lastRefinedSignature = signature
            lock.unlock()
        } catch {
            DebugFileLogger.log("hotword memory LLM refine failed: \(error.localizedDescription)")
        }
    }

    static func parseWords(_ response: String) -> [String] {
        guard let start = response.firstIndex(of: "["),
              let end = response.lastIndex(of: "]"),
              start < end else { return [] }
        let slice = String(response[start...end])
        guard let data = slice.data(using: .utf8),
              let words = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
