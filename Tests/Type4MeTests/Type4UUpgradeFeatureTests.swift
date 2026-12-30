import XCTest
@testable import Type4Me
@testable import Type4MeIntelliSenseCore

final class Type4UUpgradeFeatureTests: XCTestCase {
    private var tempDir: URL!
    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Type4UUpgradeFeatureTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defaultsSuiteName = "Type4UUpgradeFeatureTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)!
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: defaultsSuiteName)
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    // MARK: - 1. HotwordHealthAnalyzer

    func testHotwordHealthAnalyzerDetectsAnomaliesAndBuckets() {
        let words = [
            "Type4U",
            "VolcASR",
            "智能感知",
            "情况；分支",
            "最佳的（best practice 最佳实践）",
            "a",
            "这段超过二十四个字符的极长词典解释不应该放在热词表里面",
        ]
        let partitioned = HotwordHealthAnalyzer.partitionAnomalies(in: words)
        XCTAssertEqual(partitioned.clean, ["Type4U", "VolcASR", "智能感知"])
        XCTAssertEqual(partitioned.anomalies.count, 4)

        let memorySet: Set<String> = ["type4u"]
        XCTAssertTrue(HotwordHealthAnalyzer.matches(word: "Type4U", bucket: .englishTerms, memoryNormalizedWords: memorySet))
        XCTAssertTrue(HotwordHealthAnalyzer.matches(word: "Type4U", bucket: .memory, memoryNormalizedWords: memorySet))
        XCTAssertTrue(HotwordHealthAnalyzer.matches(word: "智能感知", bucket: .chinese, memoryNormalizedWords: memorySet))
        XCTAssertFalse(HotwordHealthAnalyzer.matches(word: "情况；分支", bucket: .chinese, memoryNormalizedWords: memorySet))
        XCTAssertTrue(HotwordHealthAnalyzer.matches(word: "情况；分支", bucket: .anomalies, memoryNormalizedWords: memorySet))
    }

    // MARK: - 2. DynamicSnippetMacroExpander

    func testDynamicSnippetMacroExpansionAndPassthrough() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 30
        comps.hour = 23
        comps.minute = 45
        let fixedDate = Calendar(identifier: .gregorian).date(from: comps)!

        let expanded = DynamicSnippetMacroExpander.expand(
            "日期={date} 时间={time} 全={datetime} 贴={clipboard} id={uuid}",
            now: fixedDate,
            locale: Locale(identifier: "en_US_POSIX"),
            clipboardProvider: { "HELLO_CLIP" }
        )
        XCTAssertTrue(expanded.contains("日期=2026-12-30"))
        XCTAssertTrue(expanded.contains("时间=23:45"))
        XCTAssertTrue(expanded.contains("全=2026-12-30 23:45"))
        XCTAssertTrue(expanded.contains("贴=HELLO_CLIP"))
        XCTAssertFalse(expanded.contains("{uuid}"))

        // Fast-path passthrough when no brace exists.
        XCTAssertEqual(DynamicSnippetMacroExpander.expand("普通文本"), "普通文本")

        // SnippetStorage only expands matched rules, never ordinary braces in text.
        let appResult = SnippetStorage.apply(
            to: "今天是 今日日期，保留 {date}",
            globalRules: [(trigger: "今日日期", value: "{date}")],
            appRules: [],
            bundleId: nil
        )
        XCTAssertTrue(appResult.text.contains("保留 {date}"))
        XCTAssertFalse(appResult.text.contains("今天是 今日日期"))
        XCTAssertEqual(appResult.appliedRules.count, 1)
    }

    // MARK: - 3. AppAutoModeStore

    func testAppAutoModeStoreExactAndCategoryResolution() {
        let storeURL = tempDir.appendingPathComponent("app-auto-mode.json")
        let store = AppAutoModeStore(fileURL: storeURL, defaults: defaults)

        let modeDirect = ProcessingMode.direct
        let modeIntelli = ProcessingMode(
            id: ProcessingMode.intelliSenseId,
            name: "智能感知",
            prompt: "polish",
            isBuiltin: true,
            executionKind: .recording
        )
        let modeChat = ProcessingMode(
            id: UUID(),
            name: "聊天口语",
            prompt: "chat",
            isBuiltin: false,
            executionKind: .recording
        )
        let modeAsk = ProcessingMode(
            id: UUID(),
            name: "随便问",
            prompt: "ask",
            isBuiltin: true,
            executionKind: .selectionAsk
        )
        let available = [modeDirect, modeIntelli, modeChat, modeAsk]

        store.upsert(AppAutoModeRule(matchKind: .category, matcher: "messaging", displayName: "聊天", modeID: modeChat.id))
        store.upsert(AppAutoModeRule(matchKind: .bundleIdentifier, matcher: "com.superlogical.rex", displayName: "Rex", modeID: modeDirect.id))

        // Disabled by default -> returns defaultMode unchanged.
        XCTAssertEqual(
            store.resolveMode(defaultMode: modeIntelli, availableModes: available, frontmostBundleIdentifier: "com.superlogical.rex", frontmostAppName: "Rex").id,
            modeIntelli.id
        )

        defaults.set(true, forKey: AppAutoModeSettings.enabledKey)

        // Exact bundle match wins.
        XCTAssertEqual(
            store.resolveMode(defaultMode: modeIntelli, availableModes: available, frontmostBundleIdentifier: "com.superlogical.rex", frontmostAppName: "Rex").id,
            modeDirect.id
        )

        // Category match for messaging app.
        XCTAssertEqual(
            store.resolveMode(defaultMode: modeIntelli, availableModes: available, frontmostBundleIdentifier: "com.tencent.xinWeChat", frontmostAppName: "WeChat").id,
            modeChat.id
        )

        // Non-recording modes (e.g. Selection Ask) are never overridden.
        XCTAssertEqual(
            store.resolveMode(defaultMode: modeAsk, availableModes: available, frontmostBundleIdentifier: "com.superlogical.rex", frontmostAppName: "Rex").id,
            modeAsk.id
        )

        // Round-trip reload from disk.
        let reloaded = AppAutoModeStore(fileURL: storeURL, defaults: defaults)
        XCTAssertEqual(reloaded.allRules().count, 2)
    }

    // MARK: - 4. VoiceScratchpadStore

    func testVoiceScratchpadStoreLifecycleAndPersistence() {
        let storeURL = tempDir.appendingPathComponent("voice-scratchpad.json")
        let store = VoiceScratchpadStore(fileURL: storeURL, defaults: defaults)

        let note = store.capture(text: "晚上把词库网格优化发版", sourceAppName: "Safari")
        XCTAssertNotNil(note)
        XCTAssertEqual(store.allNotes().count, 1)

        if let id = note?.id {
            store.update(id: id, text: "今晚完成词库网格优化并部署")
            XCTAssertEqual(store.allNotes().first?.text, "今晚完成词库网格优化并部署")
        }

        // Reload from disk preserves note.
        let reloaded = VoiceScratchpadStore(fileURL: storeURL, defaults: defaults)
        XCTAssertEqual(reloaded.allNotes().count, 1)
        XCTAssertEqual(reloaded.allNotes().first?.sourceAppName, "Safari")

        // Disabled setting skips capture.
        defaults.set(false, forKey: VoiceScratchpadSettings.enabledKey)
        XCTAssertNil(reloaded.capture(text: "不应写入"))
        XCTAssertEqual(reloaded.allNotes().count, 1)

        reloaded.clearAll()
        XCTAssertTrue(reloaded.allNotes().isEmpty)
    }

    // MARK: - 5. WhisperBoostSettings

    func testWhisperBoostSoftGainAmplifiesQuietSpeechWithoutClipping() {
        let quietSamples: [Int16] = [1000, -1000, 30000, -30000]
        var pcm = Data(capacity: quietSamples.count * 2)
        for s in quietSamples {
            var le = s.littleEndian
            withUnsafeBytes(of: &le) { pcm.append(contentsOf: $0) }
        }

        let boosted = WhisperBoostSettings.applySoftGain(to: pcm, gain: 2.4)
        XCTAssertEqual(boosted.count, pcm.count)

        let outSamples: [Int16] = boosted.withUnsafeBytes { raw in
            let buf = raw.bindMemory(to: Int16.self)
            return (0..<quietSamples.count).map { Int16(littleEndian: buf[$0]) }
        }
        // Quiet sample (~1000) is boosted roughly 2.4x.
        XCTAssertGreaterThan(outSamples[0], 2100)
        XCTAssertLessThan(outSamples[0], 2600)
        XCTAssertEqual(outSamples[1], -outSamples[0])
        // Loud peak (~30000) stays safely within Int16 bounds via tanh soft clip.
        XCTAssertGreaterThan(outSamples[2], 30000)
        XCTAssertLessThanOrEqual(outSamples[2], Int16.max)
    }

    // MARK: - 6. Microphone Blacklist

    func testMicrophoneBlacklistSkipsSilentVirtualMic() {
        let savedBlacklist = UserDefaults.standard.string(forKey: AudioInputDevicePreferenceStore.blacklistedEntriesKey)
        let savedMode = UserDefaults.standard.string(forKey: AudioInputDevicePreferenceStore.modeKey)
        defer {
            if let savedBlacklist {
                UserDefaults.standard.set(savedBlacklist, forKey: AudioInputDevicePreferenceStore.blacklistedEntriesKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AudioInputDevicePreferenceStore.blacklistedEntriesKey)
            }
            if let savedMode {
                UserDefaults.standard.set(savedMode, forKey: AudioInputDevicePreferenceStore.modeKey)
            } else {
                UserDefaults.standard.removeObject(forKey: AudioInputDevicePreferenceStore.modeKey)
            }
        }

        let virtualMic = AudioInputDevice(uid: "MiRemoteV2ch_UID", name: "MiRemoteV 2ch", category: .virtual)
        let builtInMic = AudioInputDevice(uid: "BuiltInMicrophoneDevice", name: "MacBook Pro 麦克风", category: .builtIn)

        AudioInputDevicePreferenceStore.blacklistDevice(uid: virtualMic.uid, name: virtualMic.name)
        XCTAssertTrue(AudioInputDevicePreferenceStore.isBlacklisted(uid: virtualMic.uid))

        // Priority resolution skips blacklisted device and picks built-in.
        let picked = AudioInputDevicePreferenceStore.resolvedDevice(
            devices: [virtualMic, builtInMic],
            priorityEntries: [
                AudioInputDevicePreferenceEntry(uid: virtualMic.uid, name: virtualMic.name),
                AudioInputDevicePreferenceEntry(uid: builtInMic.uid, name: builtInMic.name),
            ]
        )
        XCTAssertEqual(picked?.uid, builtInMic.uid)

        // Even in systemDefault mode, a blacklisted system default routes to built-in mic.
        UserDefaults.standard.set(AudioInputDevicePreferenceMode.systemDefault.rawValue, forKey: AudioInputDevicePreferenceStore.modeKey)
        let resolution = AudioInputDevicePreferenceStore.captureResolution(
            devices: [virtualMic, builtInMic],
            systemDefault: virtualMic
        )
        XCTAssertEqual(resolution, .explicitDevice(uid: builtInMic.uid))

        AudioInputDevicePreferenceStore.unblacklistDevice(uid: virtualMic.uid)
        XCTAssertFalse(AudioInputDevicePreferenceStore.isBlacklisted(uid: virtualMic.uid))
    }

    // MARK: - 7. ProcessingStallWatchdog

    @MainActor
    func testProcessingStallWatchdogFiresWhenStuckAndCancelsWhenRecovered() async throws {
        var stalledPhases: [FloatingBarPhase] = []
        let watchdog = ProcessingStallWatchdog(timeout: .milliseconds(80)) { phase in
            stalledPhases.append(phase)
        }

        // Transitioning out of `.processing` before timeout must cancel the watchdog.
        watchdog.observe(phase: .processing)
        try await Task.sleep(for: .milliseconds(30))
        watchdog.observe(phase: .hidden)
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertTrue(stalledPhases.isEmpty)

        // Staying stuck in `.preparing` beyond timeout must trigger recovery once.
        watchdog.observe(phase: .preparing)
        try await Task.sleep(for: .milliseconds(140))
        XCTAssertEqual(stalledPhases, [.preparing])
    }
}
