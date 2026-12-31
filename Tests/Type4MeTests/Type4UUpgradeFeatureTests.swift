import XCTest
@testable import Type4Me
@testable import Type4MeIntelliSenseCore
@testable import Type4MeReviseCore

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

    // MARK: - 8. Smart Adaptive Whisper Sensing & Dual-Screen Dynamic Island

    func testAdaptiveWhisperGainBoostsQuietSpeechOnlyAndLeavesNormalAndNoiseUntouched() {
        let controller = AdaptiveWhisperGainController()

        // 1. Steady low ambient noise floor must NOT be pumped up.
        for _ in 0..<8 {
            let g = controller.evaluateAutoGain(rms: 0.002, isLateNight: true)
            XCTAssertLessThan(g, 1.05, "Ambient noise floor must stay at unity gain")
        }
        XCTAssertFalse(controller.isCurrentlyBoosting)

        // 2. Genuine whispered speech above noise floor smoothly lifts gain.
        var whisperGain: Float = 1.0
        for _ in 0..<8 {
            whisperGain = controller.evaluateAutoGain(rms: 0.015, isLateNight: true)
        }
        XCTAssertGreaterThan(whisperGain, 1.65, "Quiet late-night whisper should be boosted")
        XCTAssertTrue(controller.isCurrentlyBoosting)

        // 3. Normal-volume speech promptly relaxes back toward unity without clipping.
        var normalGain: Float = whisperGain
        for _ in 0..<10 {
            normalGain = controller.evaluateAutoGain(rms: 0.14, isLateNight: true)
        }
        XCTAssertLessThan(normalGain, 1.05, "Normal speech must return to ~1.0x gain")
        XCTAssertFalse(controller.isCurrentlyBoosting)

        // 4. Late-night hour helper: 23:00 & 02:00 are late-night; 14:00 is daytime.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let night23 = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23))!
        let night02 = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 2))!
        let day14 = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 14))!
        XCTAssertTrue(WhisperBoostSettings.isLateNightHour(date: night23, calendar: cal))
        XCTAssertTrue(WhisperBoostSettings.isLateNightHour(date: night02, calendar: cal))
        XCTAssertFalse(WhisperBoostSettings.isLateNightHour(date: day14, calendar: cal))

        // 5. Fresh defaults default to `.auto` smart sensing.
        let suite = "WhisperAutoTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        WhisperBoostSettings.registerDefaults(defaults)
        XCTAssertEqual(WhisperBoostSettings.mode(defaults), .auto)
        WhisperBoostSettings.setMode(.off, defaults: defaults)
        XCTAssertEqual(WhisperBoostSettings.mode(defaults), .off)
        XCTAssertFalse(WhisperBoostSettings.isEnabled(defaults))
    }

    func testDynamicIslandDifferentiatesPhysicalNotchAndExternalMonitorProfiles() {
        let notched = DynamicIslandGeometry.NotchMetrics(
            hasPhysicalNotch: true,
            notchWidth: 220,
            notchHeight: 38,
            screenFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1131)
        )
        let external = DynamicIslandGeometry.NotchMetrics(
            hasPhysicalNotch: false,
            notchWidth: 0,
            notchHeight: 38,
            screenFrame: CGRect(x: 1920, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 1920, y: 0, width: 1920, height: 1055)
        )

        XCTAssertEqual(notched.displayProfile, .physicalNotch)
        XCTAssertEqual(notched.waveformStyle, .notchWing)
        XCTAssertEqual(external.displayProfile, .externalFloatingPill)
        XCTAssertEqual(external.waveformStyle, .externalFloatingWide)

        let notchedRecSize = DynamicIslandGeometry.targetSize(
            for: notched, phase: .recording, showsLiveTranscript: false, skydiveRunning: false, hasPendingConfirm: false
        )
        let externalRecSize = DynamicIslandGeometry.targetSize(
            for: external, phase: .recording, showsLiveTranscript: false, skydiveRunning: false, hasPendingConfirm: false
        )
        // Physical notch spans symmetrically beyond the hardware notch; external pill is a compact wide bar.
        XCTAssertGreaterThan(notchedRecSize.width, notched.notchWidth + 200)
        XCTAssertLessThan(externalRecSize.width, notchedRecSize.width)
        XCTAssertGreaterThanOrEqual(externalRecSize.width, 320)
    }

    // MARK: - 9. OpenApp Chinese Aliases, Natural Schedule Parser & Multi-ToolCall

    func testOpenAppChineseAliasesAndScheduleDateParsing() throws {
        // 1. Chinese app alias lookup resolves WeChat & Apple built-in apps cleanly.
        let wechat = OpenAppAction.candidateLookup(for: "微信")
        XCTAssertTrue(wechat.names.contains("wechat"))
        XCTAssertTrue(wechat.bundleIDs.contains("com.tencent.xinWeChat"))

        let calendar = OpenAppAction.candidateLookup(for: "日历")
        XCTAssertTrue(calendar.bundleIDs.contains("com.apple.iCal"))
        XCTAssertNotNil(OpenAppAction.applicationURL(named: "日历"))
        XCTAssertNotNil(OpenAppAction.applicationURL(named: "提醒事项"))

        // 2. Chinese & ISO natural-language date/time parsing.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 11, minute: 0))!

        let tomorrow330 = try XCTUnwrap(NaturalLanguageScheduleParser.parseDate("明天下午三点半", now: base, calendar: cal))
        let c1 = cal.dateComponents([.year, .month, .day, .hour, .minute], from: tomorrow330)
        XCTAssertEqual(c1.year, 2027)
        XCTAssertEqual(c1.month, 1)
        XCTAssertEqual(c1.day, 1)
        XCTAssertEqual(c1.hour, 15)
        XCTAssertEqual(c1.minute, 30)

        let tonight8 = try XCTUnwrap(NaturalLanguageScheduleParser.parseDate("今晚8点", now: base, calendar: cal))
        let c2 = cal.dateComponents([.year, .month, .day, .hour, .minute], from: tonight8)
        XCTAssertEqual(c2.day, 31)
        XCTAssertEqual(c2.hour, 20)
        XCTAssertEqual(c2.minute, 0)

        let inHalfHour = try XCTUnwrap(NaturalLanguageScheduleParser.parseDate("半小时后", now: base, calendar: cal))
        XCTAssertEqual(inHalfHour.timeIntervalSince(base), 1800, accuracy: 1.0)

        let iso = try XCTUnwrap(NaturalLanguageScheduleParser.parseDate("2027-01-05 14:45", now: base, calendar: cal))
        let c3 = cal.dateComponents([.year, .month, .day, .hour, .minute], from: iso)
        XCTAssertEqual(c3.month, 1)
        XCTAssertEqual(c3.day, 5)
        XCTAssertEqual(c3.hour, 14)
        XCTAssertEqual(c3.minute, 45)

        // 3. Multi-tool_call batch parsing splits Calendar event + Reminder from one reply.
        let reply = """
        <tool_call>{"name":"create_calendar_event","arguments":{"title":"产品评审","start":"2027-01-01 15:00","duration_minutes":60}}</tool_call>
        <tool_call>{"name":"create_reminder","arguments":{"title":"买咖啡豆","due":"2026-12-31 20:00"}}</tool_call>
        """
        let calls = ToolCallParser.parseAll(reply)
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].name, "create_calendar_event")
        XCTAssertEqual(calls[1].name, "create_reminder")
    }

    // MARK: - 10. Voice MBTI Habit Engine & Hardware-Keyboard Scene Presets

    func testVoiceMBTIEngineLearnsINTJHabitsAndEmitsDynamicPromptDirectives() {
        var profile = VoiceMBTIProfile.empty
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let night = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 30))!

        let devUtterances = [
            "直接给结论，检查一下这个微内核架构的 API 协议根因，第一修完接口，第二跑测试。",
            "重构一下 Swift 插件 pipeline，不要废话，马上验证部署。",
            "分析一下同步机制的本质逻辑，明天安排优化这个模型接口。",
            "先修复报错，再提交 main 分支，步骤要清晰。",
        ]
        for text in devUtterances {
            VoiceMBTIEngine.observe(
                VoiceMBTISignal(
                    kind: .dictation,
                    text: text,
                    timestamp: night,
                    locationTag: "公司工位",
                    appCategory: .terminal,
                    modeName: "智能感知",
                    isLateNight: true
                ),
                into: &profile,
                calendar: cal
            )
        }
        VoiceMBTIEngine.observe(
            VoiceMBTISignal(kind: .semanticRevise, timestamp: night, locationTag: "公司工位"),
            into: &profile,
            calendar: cal
        )

        XCTAssertEqual(profile.sampleCount, 4)
        XCTAssertEqual(profile.reviseCount, 1)
        XCTAssertEqual(profile.topLocationTag, "公司工位")
        XCTAssertEqual(profile.mbtiCode, "INTJ")
        XCTAssertGreaterThan(profile.scores.thinking, 0.56)
        XCTAssertGreaterThan(profile.scores.intuition, 0.56)

        let section = VoiceMBTIEngine.promptSection(for: profile, toneOverride: .followMBTI, locationTag: "公司工位")
        XCTAssertNotNil(section)
        XCTAssertTrue(section!.contains("INTJ"))
        XCTAssertTrue(section!.contains("仅用于贴合用户表达风格"))
    }

    func testScenePresetKeyboardAutoMatchAndPerMacLocalOnlyActiveSelection() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScenePresetTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "ScenePresetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let store = ScenePresetStore(fileURL: dir.appendingPathComponent("scene-presets.json"), defaults: defaults)
        let officeKB = ConnectedKeyboard(
            fingerprint: ConnectedKeyboard.makeFingerprint(vendorID: 1452, productID: 591, name: "EK868 BT keyboard"),
            name: "EK868 BT keyboard",
            vendorID: 1452,
            productID: 591,
            transport: "USB",
            isBuiltIn: false
        )
        let builtInKB = ConnectedKeyboard(
            fingerprint: ConnectedKeyboard.makeFingerprint(vendorID: 0, productID: 0, name: "Apple Internal Keyboard"),
            name: "Apple Internal Keyboard",
            vendorID: 0,
            productID: 0,
            transport: "FIFO",
            isBuiltIn: true
        )
        let remoteHID = ConnectedKeyboard(
            fingerprint: ConnectedKeyboard.makeFingerprint(vendorID: 10007, productID: 12984, name: "小米蓝牙语音遥控器"),
            name: "小米蓝牙语音遥控器",
            vendorID: 10007,
            productID: 12984,
            transport: "Bluetooth Low Energy",
            isBuiltIn: false
        )

        store.bindKeyboard(officeKB, toPresetID: ScenePreset.officePresetID)
        let presets = store.allPresets()

        // 1. Connecting the office keyboard auto-selects Office Desk.
        let officeMatch = ScenePresetStore.resolveAutoMatchedPreset(
            connectedKeyboards: [officeKB, builtInKB, remoteHID],
            presets: presets
        )
        XCTAssertEqual(officeMatch?.preset.id, ScenePreset.officePresetID)

        // 2. Unplugging office keyboard (leaving only built-in + non-typing remote) switches to Mobile.
        let portableMatch = ScenePresetStore.resolveAutoMatchedPreset(
            connectedKeyboards: [builtInKB, remoteHID],
            presets: presets
        )
        XCTAssertEqual(portableMatch?.preset.id, ScenePreset.mobilePresetID)

        // 3. Multi-Mac sync contract: active preset ID is localOnly; preset auto-switch is synced.
        XCTAssertTrue(SyncedPreferences.localOnly.contains(ScenePresetSettings.activePresetIDKey))
        XCTAssertTrue(SyncedPreferences.synced.contains(ScenePresetSettings.keyboardAutoSwitchKey))
        XCTAssertTrue(SyncedPreferences.synced.contains(VoiceMBTISettings.enabledKey))
    }

    // MARK: - 11. Global 18-Locale & TimeZone Auto-Detection + Multilingual Prompts

    func testLocaleAutoDetectionCoversMainstreamCountriesAndFallsBackToEnglish() {
        // Explicit system language matches
        XCTAssertEqual(
            SupportedLocaleRegion.detect(preferredLanguages: ["ja-JP"], regionCode: "JP", timeZoneIdentifier: "Asia/Tokyo"),
            .ja
        )
        XCTAssertEqual(
            SupportedLocaleRegion.detect(preferredLanguages: ["ko-KR"], regionCode: "KR", timeZoneIdentifier: "Asia/Seoul"),
            .ko
        )
        XCTAssertEqual(
            SupportedLocaleRegion.detect(preferredLanguages: ["de-DE"], regionCode: "DE", timeZoneIdentifier: "Europe/Berlin"),
            .de
        )
        XCTAssertEqual(
            SupportedLocaleRegion.detect(preferredLanguages: ["zh-Hant-TW"], regionCode: "TW", timeZoneIdentifier: "Asia/Taipei"),
            .zhHant
        )
        XCTAssertEqual(
            SupportedLocaleRegion.detect(preferredLanguages: ["zh-Hans-CN"], regionCode: "CN", timeZoneIdentifier: "Asia/Shanghai"),
            .zhHans
        )

        // Unmatched language tag falls back to timezone / region, and completely unknown falls back to English
        XCTAssertEqual(
            SupportedLocaleRegion.detect(preferredLanguages: ["xx-XX"], regionCode: nil, timeZoneIdentifier: "Europe/Paris"),
            .fr
        )
        XCTAssertEqual(
            SupportedLocaleRegion.detect(preferredLanguages: ["xx-XX"], regionCode: nil, timeZoneIdentifier: "America/Sao_Paulo"),
            .ptBR
        )
        XCTAssertEqual(
            SupportedLocaleRegion.detect(preferredLanguages: ["xx-XX"], regionCode: "ZZ", timeZoneIdentifier: "Etc/UTC"),
            .en
        )

        // All 18 mainstream locales are exposed to Apple Speech & have non-empty voiceprint passages.
        XCTAssertEqual(SupportedLocaleRegion.allCases.count, 18)
        XCTAssertEqual(AppleASRConfig.supportedLocales.count, 18)
        for locale in SupportedLocaleRegion.allCases {
            XCTAssertFalse(locale.voiceprintCalibrationPassage.isEmpty, "Missing calibration passage for \(locale.rawValue)")
        }

        // Prefix-cached system prompt switches cleanly between Chinese and International English.
        XCTAssertEqual(
            IntelliSensePromptBuilder.staticSystemPrefix(for: .zhHans),
            IntelliSensePromptBuilder.staticSystemPrefix
        )
        XCTAssertEqual(
            IntelliSensePromptBuilder.staticSystemPrefix(for: .ja),
            IntelliSensePromptBuilder.internationalStaticSystemPrefix
        )
        XCTAssertNotNil(IntelliSensePromptBuilder.localeGuidanceSection(for: .ja))
        XCTAssertTrue(SemanticRevisionEnvelope.promptSection(previousText: "hello", useChinesePrompt: false).contains("Inline Revision Check"))

        // ASR provider language compatibility matrix distinguishes global vs CJK/EN-primary engines.
        XCTAssertEqual(LocaleRegionService.supportLevel(for: .deepgram, locale: .de), .full)
        XCTAssertEqual(LocaleRegionService.supportLevel(for: .volcano, locale: .zhHans), .full)
        XCTAssertEqual(LocaleRegionService.supportLevel(for: .volcano, locale: .de), .cjkEnglishPrimary)
        XCTAssertEqual(LocaleRegionService.supportLevel(for: .tinyasr, locale: .ja), .modelDependent)
    }

    // MARK: - 12. macOS Native Focus Mode Parsing & Focus-First Scene Switching

    func testSystemFocusMonitorParsesMacOSFocusDBAndPrioritizesFocusOverKeyboard() throws {
        let modeConfigJSON = """
        {
          "data": [{
            "modeConfigurations": {
              "com.apple.focus.work": {
                "mode": {
                  "modeIdentifier": "com.apple.focus.work",
                  "name": "工作",
                  "symbolImageName": "person.lanyardcard.fill"
                }
              },
              "com.user.focus.home-work": {
                "mode": {
                  "modeIdentifier": "com.user.focus.home-work",
                  "name": "家里工作",
                  "symbolImageName": "house.fill"
                }
              }
            }
          }]
        }
        """
        let modes = SystemFocusMonitor.parseConfiguredModes(from: Data(modeConfigJSON.utf8))
        XCTAssertEqual(modes.count, 2)
        XCTAssertEqual(modes.first?.identifier, "com.apple.focus.work")
        XCTAssertEqual(modes.last?.name, "家里工作")

        let assertionsJSON = """
        {
          "data": [{
            "storeAssertionRecords": [
              {
                "assertionStartDateTimestamp": 100.0,
                "assertionDetails": { "assertionDetailsModeIdentifier": "com.apple.focus.work" }
              },
              {
                "assertionStartDateTimestamp": 200.0,
                "assertionDetails": { "assertionDetailsModeIdentifier": "com.user.focus.home-work" }
              }
            ]
          }]
        }
        """
        XCTAssertEqual(
            SystemFocusMonitor.parseActiveModeIdentifier(from: Data(assertionsJSON.utf8)),
            "com.user.focus.home-work"
        )
        XCTAssertNil(
            SystemFocusMonitor.parseActiveModeIdentifier(from: Data(#"{"data":[{"storeAssertionRecords":[]}]}"#.utf8))
        )

        // Focus Mode takes priority over physical keyboard fallback, including cross-Mac custom Focus name match.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FocusSceneTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "FocusSceneTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let store = ScenePresetStore(fileURL: dir.appendingPathComponent("scene-presets.json"), defaults: defaults)
        let customHomeWork = SystemFocusMode(
            identifier: "com.user.focus.home-work-mac-a",
            name: "家里工作",
            symbolName: "house.fill"
        )
        store.bindFocusMode(customHomeWork, toPresetID: ScenePreset.homePresetID)

        let officeKB = ConnectedKeyboard(
            fingerprint: ConnectedKeyboard.makeFingerprint(vendorID: 1452, productID: 591, name: "EK868 BT keyboard"),
            name: "EK868 BT keyboard",
            vendorID: 1452,
            productID: 591,
            transport: "USB",
            isBuiltIn: false
        )
        store.bindKeyboard(officeKB, toPresetID: ScenePreset.officePresetID)

        // Even with office keyboard plugged in, active macOS Focus ("家里工作" from another Mac's ID) wins!
        let focusOnMacB = SystemFocusMode(
            identifier: "com.user.focus.home-work-mac-b",
            name: "家里工作",
            symbolName: "house.fill"
        )
        let focusWin = ScenePresetStore.resolveAutoMatchedPreset(
            activeFocus: focusOnMacB,
            connectedKeyboards: [officeKB],
            presets: store.allPresets()
        )
        XCTAssertEqual(focusWin?.preset.id, ScenePreset.homePresetID)

        // When no Focus Mode is active, keyboard fallback activates Office Desk.
        let kbFallback = ScenePresetStore.resolveAutoMatchedPreset(
            activeFocus: nil,
            connectedKeyboards: [officeKB],
            presets: store.allPresets()
        )
        XCTAssertEqual(kbFallback?.preset.id, ScenePreset.officePresetID)
        XCTAssertTrue(SyncedPreferences.synced.contains(ScenePresetSettings.focusAutoSwitchKey))
    }
}
