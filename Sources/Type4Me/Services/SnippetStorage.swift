import Foundation
import os
import Type4MeTransferCore
#if canImport(AppKit)
import AppKit
#endif

/// Snippet replacement with two independent stores:
/// - **Built-in file** (`builtin-snippets.json`): seeded from defaults, user-editable via Finder for bulk ops
/// - **User file** (`snippets.json`): managed by Settings UI, auto-loaded on save
/// Both are merged at runtime; user entries override built-in on trigger conflict.
enum SnippetStorage {

    // MARK: - In-memory caches

    private static let fileCacheLock = NSLock()
    private static var cachedBuiltin: [SnippetRule]?  // guarded by fileCacheLock
    private static var cachedUser: [SnippetRule]?     // guarded by fileCacheLock

    // MARK: - File paths

    private static var appSupportDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return dir.appendingPathComponent(AppDataLocation.profileDirectoryName)
    }

    /// Built-in snippets file (seeded from defaults, user-editable for bulk ops)
    static var builtinFileURL: URL { appSupportDir.appendingPathComponent("builtin-snippets.json") }

    /// User snippets file (managed by Settings UI)
    static var userFileURL: URL { appSupportDir.appendingPathComponent("snippets.json") }

    // MARK: - Codable model

    private struct Entry: Codable {
        let trigger: String
        let replacement: String
        /// nil for a literal rule; a `Pinyin.Options.spec` for a pinyin rule.
        let match: String?
    }

    // MARK: - Default snippets (used for initial seeding)

    /// Default ASR correction mappings. Seeded into builtin-snippets.json on first launch.
    /// Triggers are matched case-insensitively and space-insensitively via `buildFlexPattern`.
    ///
    /// Verified against: Volcengine Seed ASR 2.0, Qwen3-ASR 0.6B/1.7B, SenseVoice-Small.
    static let defaultSnippets: [SnippetRule] = [

        // ── vibe coding (ASR 几乎必错) ──
        SnippetRule(trigger: "web coding", replacement: "vibe coding"),
        SnippetRule(trigger: "webb coding", replacement: "vibe coding"),
        SnippetRule(trigger: "vab coding", replacement: "vibe coding"),
        SnippetRule(trigger: "vabe coding", replacement: "vibe coding"),
        SnippetRule(trigger: "vibes coding", replacement: "vibe coding"),
        SnippetRule(trigger: "Vipcoding", replacement: "vibe coding"),
        SnippetRule(trigger: "vipe coding", replacement: "vibe coding"),
        SnippetRule(trigger: "vb coding", replacement: "vibe coding"),
        SnippetRule(trigger: "vib coding", replacement: "vibe coding"),
        SnippetRule(trigger: "va coding", replacement: "vibe coding"),
        SnippetRule(trigger: "vivcoding", replacement: "vibe coding"),
        SnippetRule(trigger: "wife coding", replacement: "vibe coding"),

        // ── Claude ──
        SnippetRule(trigger: "Cloud Code", replacement: "Claude Code"),
        SnippetRule(trigger: "clod", replacement: "Claude"),
        SnippetRule(trigger: "clawed", replacement: "Claude"),
        SnippetRule(trigger: "claud", replacement: "Claude"),

        // ── Anthropic ──
        SnippetRule(trigger: "Asthropic", replacement: "Anthropic"),
        SnippetRule(trigger: "Anthropropic", replacement: "Anthropic"),
        SnippetRule(trigger: "Anthropick", replacement: "Anthropic"),
        SnippetRule(trigger: "Anthrobic", replacement: "Anthropic"),
        SnippetRule(trigger: "and tropic", replacement: "Anthropic"),
        SnippetRule(trigger: "an tropic", replacement: "Anthropic"),
        SnippetRule(trigger: "anthrophic", replacement: "Anthropic"),

        // ── ChatGPT ──
        SnippetRule(trigger: "chat GPT", replacement: "ChatGPT"),

        // ── DeepSeek ──
        SnippetRule(trigger: "deepse", replacement: "DeepSeek"),
        SnippetRule(trigger: "deep sick", replacement: "DeepSeek"),
        SnippetRule(trigger: "deep seek", replacement: "DeepSeek"),
        SnippetRule(trigger: "deep sec", replacement: "DeepSeek"),

        // ── Gemini ──
        SnippetRule(trigger: "jiminy", replacement: "Gemini"),
        SnippetRule(trigger: "gem any", replacement: "Gemini"),

        // ── Qwen ──
        SnippetRule(trigger: "Queen三", replacement: "Qwen3"),
        SnippetRule(trigger: "Queen 三", replacement: "Qwen3"),
        SnippetRule(trigger: "Queen3", replacement: "Qwen3"),
        SnippetRule(trigger: "Queen 3", replacement: "Qwen3"),
        SnippetRule(trigger: "qun三", replacement: "Qwen3"),
        SnippetRule(trigger: "Qu3", replacement: "Qwen3"),
        SnippetRule(trigger: "Queen三点五", replacement: "Qwen3.5"),
        SnippetRule(trigger: "Queen 3.5", replacement: "Qwen3.5"),
        SnippetRule(trigger: "quin三点五", replacement: "Qwen3.5"),
        SnippetRule(trigger: "qun三点五", replacement: "Qwen3.5"),
        SnippetRule(trigger: "quin三点", replacement: "Qwen3"),

        // ── Grok ──
        SnippetRule(trigger: "grock", replacement: "Grok"),

        // ── Llama / Ollama ──
        SnippetRule(trigger: "ELMA", replacement: "Llama"),
        SnippetRule(trigger: "OELMA", replacement: "Ollama"),

        // ── Midjourney / Copilot / Perplexity ──
        SnippetRule(trigger: "mid journey", replacement: "Midjourney"),
        SnippetRule(trigger: "co pilot", replacement: "Copilot"),
        SnippetRule(trigger: "perplex city", replacement: "Perplexity"),

        // ── Hugging Face ──
        SnippetRule(trigger: "hugging phase", replacement: "Hugging Face"),
        SnippetRule(trigger: "hug and face", replacement: "Hugging Face"),

        // ── Codex ──
        SnippetRule(trigger: "codecs", replacement: "Codex"),
        SnippetRule(trigger: "CodeX", replacement: "Codex"),
        SnippetRule(trigger: "Codec", replacement: "Codex"),

        // ── JSON ──
        SnippetRule(trigger: "Jason", replacement: "JSON"),

        // ── fine-tuning ──
        SnippetRule(trigger: "finight tuning", replacement: "fine-tuning"),
        SnippetRule(trigger: "find tuning", replacement: "fine-tuning"),
        SnippetRule(trigger: "fine tuning", replacement: "fine-tuning"),
        SnippetRule(trigger: "fine tune", replacement: "fine-tune"),

        // ── LoRA / QLoRA ──
        SnippetRule(trigger: "lore a", replacement: "LoRA"),
        SnippetRule(trigger: "lor a", replacement: "LoRA"),
        SnippetRule(trigger: "Q lore a", replacement: "QLoRA"),

        // ── agentic ──
        SnippetRule(trigger: "a genetic", replacement: "agentic"),
        SnippetRule(trigger: "a gentic", replacement: "agentic"),

        // ── multimodal / multi-agent ──
        SnippetRule(trigger: "multi modal", replacement: "multimodal"),
        SnippetRule(trigger: "multi agent", replacement: "multi-agent"),
        SnippetRule(trigger: "multiag", replacement: "multi-agent"),

        // ── few-shot / zero-shot / in-context learning ──
        SnippetRule(trigger: "few shot", replacement: "few-shot"),
        SnippetRule(trigger: "zero shot", replacement: "zero-shot"),
        SnippetRule(trigger: "in context learning", replacement: "in-context learning"),

        // ── embedding / context window ──
        SnippetRule(trigger: "imbedding", replacement: "embedding"),
        SnippetRule(trigger: "contexwin", replacement: "context window"),
        SnippetRule(trigger: "context win", replacement: "context window"),

        // ── LangChain / LlamaIndex ──
        SnippetRule(trigger: "long chain", replacement: "LangChain"),
        SnippetRule(trigger: "long train", replacement: "LangChain"),
        SnippetRule(trigger: "llama index", replacement: "LlamaIndex"),
        SnippetRule(trigger: "lama index", replacement: "LlamaIndex"),

        // ── AI frameworks (CrewAI, AutoGen, ComfyUI, ControlNet) ──
        SnippetRule(trigger: "crew AI", replacement: "CrewAI"),
        SnippetRule(trigger: "auto gen", replacement: "AutoGen"),
        SnippetRule(trigger: "auto Jen", replacement: "AutoGen"),
        SnippetRule(trigger: "comfy UI", replacement: "ComfyUI"),
        SnippetRule(trigger: "control net", replacement: "ControlNet"),

        // ── AI coding tools ──
        SnippetRule(trigger: "wind surf", replacement: "Windsurf"),
        SnippetRule(trigger: "Klein", replacement: "Cline"),
        SnippetRule(trigger: "C line", replacement: "Cline"),
        SnippetRule(trigger: "aid her", replacement: "Aider"),
        SnippetRule(trigger: "open router", replacement: "OpenRouter"),
        SnippetRule(trigger: "light LLM", replacement: "LiteLLM"),
        SnippetRule(trigger: "lite LLM", replacement: "LiteLLM"),
        SnippetRule(trigger: "VLLM", replacement: "vLLM"),
        SnippetRule(trigger: "llama CPP", replacement: "llama.cpp"),
        SnippetRule(trigger: "curser", replacement: "Cursor"),
        SnippetRule(trigger: "克色", replacement: "Cursor"),

        // ── Dev tools ──
        SnippetRule(trigger: "get hub", replacement: "GitHub"),
        SnippetRule(trigger: "git hub", replacement: "GitHub"),
        SnippetRule(trigger: "VS code", replacement: "VS Code"),
        SnippetRule(trigger: "Kubanetes", replacement: "Kubernetes"),
        SnippetRule(trigger: "Kubenetes", replacement: "Kubernetes"),
        SnippetRule(trigger: "Nextjs", replacement: "Next.js"),
        SnippetRule(trigger: "type script", replacement: "TypeScript"),
        SnippetRule(trigger: "typepescript", replacement: "TypeScript"),
        SnippetRule(trigger: "graph QL", replacement: "GraphQL"),
        SnippetRule(trigger: "web socket", replacement: "WebSocket"),
        SnippetRule(trigger: "pinecom", replacement: "Pinecone"),

        // ── Infra & formats ──
        SnippetRule(trigger: "DM g", replacement: "DMG"),
        SnippetRule(trigger: "verse cell", replacement: "Vercel"),
        SnippetRule(trigger: "verse L", replacement: "Vercel"),
        SnippetRule(trigger: "super base", replacement: "Supabase"),
        SnippetRule(trigger: "cloud flare", replacement: "Cloudflare"),
        SnippetRule(trigger: "cloud flair", replacement: "Cloudflare"),
        SnippetRule(trigger: "N video", replacement: "NVIDIA"),
        SnippetRule(trigger: "onyx", replacement: "ONNX"),
    ]

    // MARK: - Initialization

    private static let migratedKey = "tf_snippets_migrated_to_file_v2"
    private static let oldUDKey = "tf_snippets"

    /// Migrates old UserDefaults snippets to user file (one-time).
    static func migrateIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: migratedKey) else { return }
        defer { UserDefaults.standard.set(true, forKey: migratedKey) }

        // Migrate old UserDefaults to user file (skip if user file already exists)
        guard !FileManager.default.fileExists(atPath: userFileURL.path) else { return }
        guard let data = UserDefaults.standard.data(forKey: oldUDKey),
              let pairs = try? JSONDecoder().decode([[String]].self, from: data)
        else { return }

        let oldSnippets = pairs.compactMap { pair -> SnippetRule? in
            guard pair.count == 2 else { return nil }
            return SnippetRule(trigger: pair[0], replacement: pair[1])
        }

        if !oldSnippets.isEmpty {
            save(oldSnippets)
        }
    }

    /// One-time conversion of hand-enumerated homophones into pinyin rules.
    ///
    /// A user who dictated an English word such as "issue" ended up with a rule
    /// per Chinese spelling the recognizer produced (一部/一小/一笑/艺校/医校…),
    /// and still missed the next spelling. Rules that share a replacement and a
    /// sound collapse into one pinyin rule, which covers every spelling of that
    /// sound — including ones that were never listed.
    static func migrateHomophonesToPinyinIfNeeded() {
        let key = homophoneMigrationKey
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        defer { UserDefaults.standard.set(true, forKey: key) }
        let rules = load()
        guard !rules.isEmpty else { return }
        let merged = Self.collapsingHomophones(rules)
        guard merged != rules else { return }
        save(merged)
        DebugFileLogger.log("[Snippets] collapsed \(rules.count - merged.count) homophone rules into pinyin rules")
    }

    static let homophoneMigrationKey = "tf_snippetsHomophoneMigrationV1"

    /// Widens existing Chinese-to-Latin pinyin rules from exact sound to near
    /// sound (zh/z, n/l, in/ing …), so a rule that undoes 医校 → issue also
    /// catches 遗笑 and 一笑了 without another edit. One-time.
    static func migratePinyinRulesToNearIfNeeded() {
        let key = nearMigrationKey
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        defer { UserDefaults.standard.set(true, forKey: key) }
        let sound = Pinyin.Options(precision: .sound, wholeWord: true).spec
        let near = Pinyin.Options(precision: .near, wholeWord: true).spec
        let rules = load()
        let widened = rules.map { rule -> SnippetRule in
            guard rule.match == sound, isChineseToLatin(rule) else { return rule }
            return SnippetRule(trigger: rule.trigger, replacement: rule.replacement, match: near)
        }
        guard widened != rules else { return }
        save(widened)
        DebugFileLogger.log("[Snippets] widened Chinese-to-Latin pinyin rules to near sound")
    }

    static let nearMigrationKey = "tf_snippetsNearMigrationV1"

    /// Rules whose triggers are Chinese and share both a replacement and a
    /// sound become one pinyin rule. A rule that maps a Chinese word to an
    /// English one becomes a pinyin rule as well: it was written to undo the
    /// recognizer's choice of Chinese spelling, and the next recording picks a
    /// spelling the user never listed. Everything else keeps its place and order.
    static func collapsingHomophones(_ rules: [SnippetRule]) -> [SnippetRule] {
        func soundKey(_ trigger: String) -> String? {
            guard let syllables = Pinyin.triggerSyllables(trigger), !syllables.isEmpty,
                  trigger.contains(where: { $0.unicodeScalars.allSatisfy { $0.properties.isIdeographic } })
            else { return nil }
            return syllables.map(\.plain).joined(separator: "-")
        }
        var groups: [String: [Int]] = [:]
        for (index, rule) in rules.enumerated() where rule.pinyinOptions == nil {
            guard let key = soundKey(rule.trigger) else { continue }
            groups[key + "\u{1}" + rule.replacement, default: []].append(index)
        }
        var replaced: [Int: SnippetRule] = [:]
        var dropped: Set<Int> = []
        for (_, indices) in groups {
            guard let first = indices.first else { continue }
            let rule = rules[first]
            guard indices.count > 1 || isChineseToLatin(rule) else { continue }
            replaced[first] = SnippetRule(
                trigger: rule.trigger,
                replacement: rule.replacement,
                match: Pinyin.Options(precision: .near, wholeWord: true).spec
            )
            dropped.formUnion(indices.dropFirst())
        }
        guard !replaced.isEmpty else { return rules }
        return rules.enumerated().compactMap { index, rule in
            if dropped.contains(index) { return nil }
            return replaced[index] ?? rule
        }
    }

    /// A rule written to turn a Chinese spelling of an English word back into
    /// that word, such as 医校 → issue.
    static func isChineseToLatin(_ rule: SnippetRule) -> Bool {
        let triggerIsChinese = !rule.trigger.isEmpty
            && rule.trigger.allSatisfy { $0.unicodeScalars.allSatisfy { $0.properties.isIdeographic } }
        let replacementIsLatin = !rule.replacement.isEmpty
            && !rule.replacement.contains { $0.unicodeScalars.contains { $0.properties.isIdeographic } }
        return triggerIsChinese && replacementIsLatin
    }


    // MARK: - User file (Settings UI)

    static func load() -> [SnippetRule] {
        fileCacheLock.lock()
        defer { fileCacheLock.unlock() }
        if let cached = cachedUser { return cached }
        let result = readFile(userFileURL)
        cachedUser = result
        return result
    }

    static let didChangeNotification = Notification.Name("SnippetStorageDidChange")

    static func save(_ snippets: [SnippetRule]) {
        try? saveOrThrow(snippets)
    }
    /// Overload kept for callers still passing the old `(trigger, value)` tuple.
    static func save(_ snippets: [(trigger: String, value: String)]) {
        save(snippets.map { SnippetRule(trigger: $0.trigger, replacement: $0.value) })
    }

    /// Persist global user snippets while surfacing file-system failures.
    /// The regular Settings UI intentionally keeps its best-effort behavior.
    static func saveOrThrow(_ snippets: [(trigger: String, value: String)]) throws {
        try saveOrThrow(snippets.map { SnippetRule(trigger: $0.trigger, replacement: $0.value) })
    }
    static func saveOrThrow(_ snippets: [SnippetRule]) throws {
        try writeFileOrThrow(snippets, to: userFileURL)
        invalidateCache()
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    // MARK: - Built-in file (Finder editable)

    static func loadBuiltin() -> [SnippetRule] {
        fileCacheLock.lock()
        defer { fileCacheLock.unlock() }
        if let cached = cachedBuiltin { return cached }
        let result = readFile(builtinFileURL)
        cachedBuiltin = result
        return result
    }

    static func saveBuiltin(_ snippets: [SnippetRule]) {
        writeFile(snippets, to: builtinFileURL)
        invalidateCache()
    }

    static func builtinCount() -> Int {
        return loadBuiltin().count
    }

    /// Reveal built-in snippets file in Finder.
    static func revealBuiltinInFinder() {
        if !FileManager.default.fileExists(atPath: builtinFileURL.path) {
            saveBuiltin(defaultSnippets)
        }
        #if canImport(AppKit)
        NSWorkspace.shared.activateFileViewerSelecting([builtinFileURL])
        #endif
    }

    // MARK: - App-specific snippets

    /// Registered app for per-app snippet overrides.
    struct AppInfo: Codable, Identifiable, Equatable {
        let bundleId: String
        let name: String
        var id: String { bundleId }
    }

    // MARK: - App-specific file paths

    private static var appSnippetsDir: URL {
        appSupportDir.appendingPathComponent("app-snippets")
    }

    private static var registryFileURL: URL {
        appSnippetsDir.appendingPathComponent("registry.json")
    }

    private static func appSnippetFileURL(bundleId: String) -> URL {
        appSnippetsDir.appendingPathComponent("\(bundleId).json")
    }

    // MARK: - Registry CRUD

    static func loadRegistry() -> [AppInfo] {
        guard let data = try? Data(contentsOf: registryFileURL),
              let apps = try? JSONDecoder().decode([AppInfo].self, from: data)
        else { return [] }
        return apps
    }

    static func saveRegistry(_ apps: [AppInfo]) {
        let dir = registryFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(apps) else { return }
        try? data.write(to: registryFileURL, options: .atomic)
    }

    static func addApp(_ app: AppInfo) {
        var apps = loadRegistry()
        guard !apps.contains(where: { $0.bundleId == app.bundleId }) else { return }
        apps.append(app)
        saveRegistry(apps)
    }

    static func removeApp(bundleId: String) {
        var apps = loadRegistry()
        apps.removeAll { $0.bundleId == bundleId }
        saveRegistry(apps)
        // Delete the per-app snippet file
        try? FileManager.default.removeItem(at: appSnippetFileURL(bundleId: bundleId))
        // Invalidate this app's compiled cache
        _ = appCacheLock.withLock { $0.removeValue(forKey: bundleId) }
    }

    // MARK: - Per-app snippet load/save

    static func loadAppSnippets(bundleId: String) -> [SnippetRule] {
        return readFile(appSnippetFileURL(bundleId: bundleId))
    }

    static func saveAppSnippets(_ snippets: [SnippetRule], bundleId: String) {
        writeFile(snippets, to: appSnippetFileURL(bundleId: bundleId))
        _ = appCacheLock.withLock { $0.removeValue(forKey: bundleId) }
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    // MARK: - Compiled cache

    private struct CompiledRule {
        /// Literal rule matcher; nil for a pinyin rule.
        let regex: NSRegularExpression?
        let pattern: String   // original flex pattern (for conflict detection)
        let template: String  // pre-escaped replacement
        let trigger: String
        let value: String
        /// Syllables of the trigger when this is a pinyin rule, else nil.
        let pinyinRule: [Pinyin.Syllable]?
        let pinyinOptions: Pinyin.Options?
    }

    /// Thread-safe compiled rules cache for global snippets. Rebuilt only when snippets change.
    private static let cacheLock = OSAllocatedUnfairLock(initialState: [CompiledRule]?(nil))

    /// Thread-safe compiled rules cache for per-app snippets, keyed by bundleId.
    private static let appCacheLock = OSAllocatedUnfairLock(initialState: [String: [CompiledRule]]())

    /// Call after saving either file to force recompilation on next apply.
    static func invalidateCache() {
        cacheLock.withLock { $0 = nil }
        appCacheLock.withLock { $0.removeAll() }
        fileCacheLock.lock()
        cachedBuiltin = nil
        cachedUser = nil
        fileCacheLock.unlock()
    }

    private static func compiledRules() -> [CompiledRule] {
        if let cached = cacheLock.withLock({ $0 }) { return cached }
        let rules = compile(load())
        cacheLock.withLock { $0 = rules }
        return rules
    }

    private static func compiledAppRules(bundleId: String) -> [CompiledRule] {
        if let cached = appCacheLock.withLock({ $0[bundleId] }) { return cached }
        let rules = compile(loadAppSnippets(bundleId: bundleId))
        appCacheLock.withLock { $0[bundleId] = rules }
        return rules
    }

    // MARK: - Apply (merge both stores)

    /// Apply built-in + user snippets. User entries override built-in on trigger conflict.
    static func applyEffective(to text: String) -> String {
        applyEffectiveTracking(to: text, bundleId: nil).text
    }

    /// Apply global + app-specific snippets. App rules win on trigger conflict.
    static func applyEffective(to text: String, bundleId: String?) -> String {
        applyEffectiveTracking(to: text, bundleId: bundleId).text
    }

    /// The same replacement pass as `applyEffective(to:bundleId:)`, also reporting
    /// which rules actually rewrote the text and which scope each came from.
    ///
    /// The output and the report come from one pass on purpose. Asking later which
    /// rules "would" match re-runs whatever rules exist by then, and describes rules
    /// that may have been edited, deleted or added since the text was produced.
    static func applyEffectiveTracking(to text: String, bundleId: String?) -> SnippetApplication {
        let appRules: [CompiledRule]
        if let bundleId, !bundleId.isEmpty {
            appRules = compiledAppRules(bundleId: bundleId)
        } else {
            appRules = []
        }
        return apply(to: text, globalRules: compiledRules(), appRules: appRules, bundleId: bundleId)
    }

    /// Rule application over explicit lists, independent of stored snippets.
    static func apply(
        to text: String,
        globalRules: [(trigger: String, value: String)],
        appRules: [(trigger: String, value: String)],
        bundleId: String?
    ) -> SnippetApplication {
        let hasScope = !(bundleId ?? "").isEmpty
        return apply(
            to: text,
            globalRules: compile(globalRules.map { SnippetRule(trigger: $0.trigger, replacement: $0.value) }),
            appRules: hasScope ? compile(appRules.map { SnippetRule(trigger: $0.trigger, replacement: $0.value) }) : [],
            bundleId: bundleId
        )
    }

    private static func compile(_ snippets: [SnippetRule]) -> [CompiledRule] {
        snippets.compactMap { snippet -> CompiledRule? in
            let pattern = buildFlexPattern(snippet.trigger)
            if let options = snippet.pinyinOptions,
               let syllables = Pinyin.triggerSyllables(snippet.trigger) {
                // Pinyin rules scoped to the whole word or any position; their
                // pattern key stays the literal one so app rules can still shadow them.
                return CompiledRule(
                    regex: nil,
                    pattern: pattern,
                    template: "",
                    trigger: snippet.trigger,
                    value: snippet.replacement,
                    pinyinRule: syllables,
                    pinyinOptions: options
                )
            }
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            return CompiledRule(
                regex: regex,
                pattern: pattern,
                template: NSRegularExpression.escapedTemplate(for: snippet.replacement),
                trigger: snippet.trigger,
                value: snippet.replacement,
                pinyinRule: nil,
                pinyinOptions: nil
            )
        }
    }

    /// Global rules run first, skipping any whose pattern an app rule overrides;
    /// app rules run last. A rule is reported only when it matched at the point it
    /// ran, so a rule that fires on an earlier rule's output is included too.
    private static func apply(
        to text: String,
        globalRules: [CompiledRule],
        appRules: [CompiledRule],
        bundleId: String?
    ) -> SnippetApplication {
        let appPatterns = Set(appRules.map(\.pattern))
        var result = text
        var applied: [AppliedSnippetRule] = []
        // Cache the ICU pinyin transcription across all pinyin rules and rebuild
        // only when a rule actually mutates `result`. Avoids O(rules) CFStringTransform
        // calls on the dictation stop hot path (drops snippet latency from ~35ms to <2ms).
        var cachedTranscription: Pinyin.Transcription?

        func run(_ rule: CompiledRule, scope: String?) {
            if let syllables = rule.pinyinRule, let options = rule.pinyinOptions {
                let transcription = cachedTranscription ?? {
                    let computed = Pinyin.Transcription.of(result)
                    cachedTranscription = computed
                    return computed
                }()
                let replacementValue = DynamicSnippetMacroExpander.expand(rule.value)
                guard let replaced = transcription
                    .replacing(matching: syllables, options: options, with: replacementValue) else { return }
                result = replaced
                cachedTranscription = nil
                applied.append(AppliedSnippetRule(trigger: rule.trigger, value: replacementValue, bundleId: scope))
                return
            }
            guard let regex = rule.regex else { return }
            let range = NSRange(result.startIndex..., in: result)
            let matches = regex.matches(in: result, range: range)
            guard !matches.isEmpty else { return }
            let replacementValue = DynamicSnippetMacroExpander.expand(rule.value)
            result = SnippetPattern.replacingMatches(matches, in: result, with: replacementValue)
            cachedTranscription = nil
            applied.append(AppliedSnippetRule(trigger: rule.trigger, value: replacementValue, bundleId: scope))
        }

        for rule in globalRules where !appPatterns.contains(rule.pattern) {
            run(rule, scope: nil)
        }
        for rule in appRules {
            run(rule, scope: bundleId)
        }
        return SnippetApplication(text: result, appliedRules: applied)
    }

    // MARK: - Pattern building

    /// Shared with the iPhone app so synced rules match the same text.
    private static func buildFlexPattern(_ trigger: String) -> String {
        SnippetPattern.flexPattern(for: trigger)
    }

    // MARK: - File I/O helpers

    private static func readFile(_ url: URL) -> [SnippetRule] {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([Entry].self, from: data)
        else { return [] }
        return entries.map { SnippetRule(trigger: $0.trigger, replacement: $0.replacement, match: $0.match) }
    }

    private static func writeFile(_ snippets: [SnippetRule], to url: URL) {
        try? writeFileOrThrow(snippets, to: url)
    }

    private static func writeFileOrThrow(_ snippets: [SnippetRule], to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let entries = snippets.map { Entry(trigger: $0.trigger, replacement: $0.replacement, match: $0.match) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        let data = try encoder.encode(entries)
        try data.write(to: url, options: .atomic)
    }
}

/// One replacement rule that rewrote text, and the scope it came from.
struct AppliedSnippetRule: Codable, Equatable, Hashable, Sendable {
    let trigger: String
    let value: String
    /// `nil` for a global rule; the app's bundle identifier for an app rule.
    let bundleId: String?
}

/// Replacement output together with the rules that produced it.
struct SnippetApplication: Equatable, Sendable {
    let text: String
    let appliedRules: [AppliedSnippetRule]
}
