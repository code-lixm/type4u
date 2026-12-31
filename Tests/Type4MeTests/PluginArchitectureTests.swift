import XCTest
@testable import Type4Me
@testable import Type4UPluginCore
@testable import Type4MeIntelliSenseCore

final class PluginArchitectureTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PluginArchitectureTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    // MARK: - 1. Manifest & Capability Authorization

    func testManifestRoundTripAndLeastPrivilegeAuthorization() throws {
        let manifest = PluginManifest(
            id: "com.example.tinyasr",
            name: "TinyASR",
            version: "1.0.0",
            summary: "Local ASR",
            slots: [.asr],
            permissions: [.audioRead, .storage],
            runtime: .stdioProcess(executable: "tinyasr-plugin", args: ["--lang", "zh"])
        )

        let data = try JSONEncoder().encode(manifest)
        let decoded = try JSONDecoder().decode(PluginManifest.self, from: data)
        XCTAssertEqual(decoded, manifest)
        XCTAssertTrue(decoded.isCompatible)
        XCTAssertTrue(decoded.runtime.isExternal)

        // Authorized capability passes
        if case .failure(let err) = PluginCapabilityAuthorizer.authorize(manifest: decoded, isEnabled: true, required: .audioRead) {
            XCTFail("Expected authorized capability, got \(err)")
        }
        // Undeclared high-impact capability is rejected
        if case .failure(let err) = PluginCapabilityAuthorizer.authorize(manifest: decoded, isEnabled: true, required: .inputActuate) {
            XCTAssertEqual(err, .missingPermission(pluginID: decoded.id, permission: .inputActuate))
        } else {
            XCTFail("Expected missingPermission rejection")
        }
        // Disabled plugin is rejected even for declared capability
        if case .failure(let err) = PluginCapabilityAuthorizer.authorize(manifest: decoded, isEnabled: false, required: .audioRead) {
            XCTAssertEqual(err, .pluginDisabled(pluginID: decoded.id))
        } else {
            XCTFail("Expected pluginDisabled rejection")
        }
    }

    // MARK: - 2. Kernel Safety Policy Guardrails

    func testKernelSafetyPolicyBlocksSensitiveAndGatesDestructiveActions() {
        let clickAction = InputActionRequest(kind: .click, elementRef: "e1", targetLabel: "Submit")

        // Emergency stop overrides everything
        XCTAssertEqual(
            PluginSafetyPolicy.evaluate(
                action: clickAction,
                context: PluginSafetyContext(isEmergencyStopped: true)
            ),
            .emergencyStopped
        )

        // Password fields & Keychain are unconditionally blocked
        if case .blockedSensitive = PluginSafetyPolicy.evaluate(
            action: InputActionRequest(kind: .typeText, text: "secret"),
            context: PluginSafetyContext(frontmostBundleID: "com.apple.Safari", focusedRole: "AXSecureTextField", targetElementIsSecure: true)
        ) {
            // expected
        } else {
            XCTFail("Expected AXSecureTextField to be blocked")
        }

        if case .blockedSensitive = PluginSafetyPolicy.evaluate(
            action: clickAction,
            context: PluginSafetyContext(frontmostBundleID: "com.apple.keychainaccess")
        ) {
            // expected
        } else {
            XCTFail("Expected Keychain Access to be blocked")
        }

        // Destructive button or terminal Return triggers confirmation gate
        if case .requiresConfirmation = PluginSafetyPolicy.evaluate(
            action: InputActionRequest(kind: .click, targetLabel: "删除全部文件"),
            context: PluginSafetyContext(frontmostBundleID: "com.apple.finder")
        ) {
            // expected
        } else {
            XCTFail("Expected destructive button to require confirmation")
        }

        if case .requiresConfirmation = PluginSafetyPolicy.evaluate(
            action: InputActionRequest(kind: .pressKey, key: "return"),
            context: PluginSafetyContext(frontmostBundleID: "com.superlogical.rex")
        ) {
            // expected
        } else {
            XCTFail("Expected Return in Rex terminal to require confirmation")
        }

        // Ordinary non-destructive click in a regular app is allowed
        XCTAssertEqual(
            PluginSafetyPolicy.evaluate(
                action: InputActionRequest(kind: .click, targetLabel: "打开设置"),
                context: PluginSafetyContext(frontmostBundleID: "com.apple.Safari")
            ),
            .allowed
        )
    }

    // MARK: - 3. Skydive Plan Parsing & AX Snapshot Formatting

    func testSkydivePlanDecisionParsesFencedSnakeCaseJSON() {
        let raw = """
        ```json
        {"status":"act","message":"点击搜索按钮","target_ref":"e4","action":{"kind":"click","element_ref":"e4","target_label":"搜索"}}
        ```
        """
        let parsed = SkydivePlanDecision.parse(raw)
        XCTAssertEqual(parsed?.status, .act)
        XCTAssertEqual(parsed?.message, "点击搜索按钮")
        XCTAssertEqual(parsed?.targetRef, "e4")
        XCTAssertEqual(parsed?.action?.kind, .click)
        XCTAssertEqual(parsed?.action?.elementRef, "e4")
        XCTAssertEqual(parsed?.action?.targetLabel, "搜索")

        let snap = AXTreeSnapshot(
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            windowTitle: "GitHub",
            windowFrame: ScreenRect(x: 0, y: 24, width: 1200, height: 800),
            elements: [
                AXElementNode(ref: "e1", role: "AXButton", title: "Reload", frame: ScreenRect(x: 10, y: 40, width: 32, height: 24)),
                AXElementNode(ref: "e2", role: "AXSecureTextField", title: "Password", frame: ScreenRect(x: 100, y: 200, width: 200, height: 30), isSecure: true),
            ]
        )
        let summary = snap.compactPromptSummary()
        XCTAssertTrue(summary.contains("e1 [AXButton] \"Reload\""))
        XCTAssertTrue(summary.contains("[SECURE]"))
    }

    // MARK: - 4. PluginInstallManager Checksum & Folder Install

    func testPluginInstallManagerChecksumAndFolderLifecycle() throws {
        let payload = Data("type4u-plugin-binary".utf8)
        let digest = PluginInstallManager.sha256Hex(of: payload)
        XCTAssertNoThrow(try PluginInstallManager.verifyChecksum(of: payload, expectedHex: digest))
        XCTAssertThrowsError(try PluginInstallManager.verifyChecksum(of: payload, expectedHex: String(repeating: "0", count: 64)))

        let srcDir = tempDir.appendingPathComponent("demo-src", isDirectory: true)
        let installRoot = tempDir.appendingPathComponent("installed", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)

        let manifest = PluginManifest(
            id: "com.example.echo",
            name: "Echo Plugin",
            version: "1.0.0",
            summary: "Test stdio plugin",
            slots: [.pipeline],
            permissions: [.voiceEvents],
            runtime: .stdioProcess(executable: "/usr/bin/python3", args: ["run.py"])
        )
        try JSONEncoder().encode(manifest).write(to: srcDir.appendingPathComponent("manifest.json"))

        let installed = try PluginInstallManager.installFromDirectory(srcDir, into: installRoot)
        XCTAssertEqual(installed.manifest.id, "com.example.echo")
        XCTAssertEqual(PluginInstallManager.scanInstalled(in: installRoot).count, 1)

        try PluginInstallManager.uninstall(pluginID: "com.example.echo", from: installRoot)
        XCTAssertTrue(PluginInstallManager.scanInstalled(in: installRoot).isEmpty)
    }

    // MARK: - 5. Live Out-of-Process Bidirectional JSON-RPC 2.0 Stdio Plugin

    func testExternalStdioPluginBidirectionalRPCAndPermissionEnforcement() async throws {
        let scriptURL = tempDir.appendingPathComponent("plugin.py")
        let pythonScript = """
        import json, sys

        def send(obj):
            sys.stdout.write(json.dumps(obj) + "\\n")
            sys.stdout.flush()

        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            msg = json.loads(line)
            req_id = msg.get("id")
            method = msg.get("method")
            if method == "ping":
                send({"jsonrpc": "2.0", "id": req_id, "result": {"pong": True, "echo": msg.get("params")}})
            elif method == "probe_host_denied":
                # Attempt an undeclared host capability (input.actuate) and forward the kernel's denial back.
                send({"jsonrpc": "2.0", "id": "cb-1", "method": "host.input.actuate", "params": {"kind": "click"}})
                cb_resp = json.loads(sys.stdin.readline())
                send({"jsonrpc": "2.0", "id": req_id, "result": cb_resp.get("error", {}).get("code", 0)})
        """
        try pythonScript.write(to: scriptURL, atomically: true, encoding: .utf8)

        let manifest = PluginManifest(
            id: "com.example.py-rpc",
            name: "Python Echo",
            version: "1.0.0",
            summary: "Out-of-process JSON-RPC test",
            slots: [.agent],
            permissions: [.voiceEvents], // Intentionally does NOT declare .inputActuate
            runtime: .stdioProcess(executable: "/usr/bin/python3", args: ["-u", scriptURL.path])
        )

        let proc = ExternalPluginProcess(
            manifest: manifest,
            pluginDirectory: tempDir,
            capabilityHandler: { m, req in
                let auth = PluginCapabilityAuthorizer.authorize(manifest: m, isEnabled: true, required: .inputActuate)
                switch auth {
                case .success:
                    return PluginRPCResponse(id: req.id ?? "", result: .string("allowed"))
                case .failure:
                    return PluginRPCResponse(id: req.id ?? "", error: .unauthorized)
                }
            }
        )

        try await proc.start()
        defer { Task { await proc.stop() } }

        let pingRes = try await proc.call(method: "ping", params: .string("hello-type4u"))
        XCTAssertEqual(pingRes?.objectValue?["pong"]?.boolValue, true)
        XCTAssertEqual(pingRes?.objectValue?["echo"]?.stringValue, "hello-type4u")

        // Verify kernel rejects unauthorized host capability callback with -32001
        let deniedCode = try await proc.call(method: "probe_host_denied")
        XCTAssertEqual(deniedCode?.intValue, -32001)

        await proc.stop()
    }

    // MARK: - 6. PluginHost Builtin Registration

    @MainActor
    func testPluginHostRegistersAllBuiltinSlots() {
        let suiteName = "PluginHostTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let host = PluginHost(defaults: defaults)
        XCTAssertEqual(host.builtinPlugins.count, 9)
        XCTAssertNotNil(host.plugin(id: BuiltinPluginIDs.voiceMBTI))
        XCTAssertNotNil(host.plugin(id: BuiltinPluginIDs.scenePresets))
        XCTAssertNotNil(host.plugin(id: BuiltinPluginIDs.skydiveDesktop))
        XCTAssertNotNil(host.plugin(id: BuiltinPluginIDs.voiceprint))
        XCTAssertNotNil(host.plugin(id: BuiltinPluginIDs.semanticRevise))

        host.setEnabled(false, for: BuiltinPluginIDs.skydiveDesktop)
        XCTAssertFalse(host.isEnabled(BuiltinPluginIDs.skydiveDesktop))
        host.setEnabled(true, for: BuiltinPluginIDs.skydiveDesktop)
        XCTAssertTrue(host.isEnabled(BuiltinPluginIDs.skydiveDesktop))
    }

    // MARK: - 7. Dynamic Island Geometry, VLM VisualBox & TinyASR Provider

    func testDynamicIslandNotchAndExternalMonitorGeometry() {
        let notched = DynamicIslandGeometry.NotchMetrics(
            hasPhysicalNotch: true,
            notchWidth: 220,
            notchHeight: 38,
            screenFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1131)
        )
        let notchedInsets = DynamicIslandGeometry.shadowInsets(for: notched)
        let notchedFrame = DynamicIslandGeometry.panelFrame(for: notched, islandWidth: 388, islandHeight: 38)
        XCTAssertEqual(notchedInsets.top, 0, accuracy: 0.1)
        XCTAssertEqual(notchedInsets.horizontal, 0, accuracy: 0.1)
        XCTAssertEqual(notchedInsets.bottom, 0, accuracy: 0.1)
        XCTAssertEqual(notchedFrame.maxY, 1169, accuracy: 1.0, "Notched display must fuse flush to physical top edge")
        XCTAssertEqual(notchedFrame.width, 388, accuracy: 0.5)
        XCTAssertEqual(notchedFrame.midX, 900, accuracy: 1.0)

        let external = DynamicIslandGeometry.NotchMetrics(
            hasPhysicalNotch: false,
            notchWidth: 0,
            notchHeight: 38,
            screenFrame: CGRect(x: 1920, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 1920, y: 0, width: 1920, height: 1055)
        )
        let extInsets = DynamicIslandGeometry.shadowInsets(for: external)
        let extFrame = DynamicIslandGeometry.panelFrame(for: external, islandWidth: 388, islandHeight: 38)
        XCTAssertEqual(extInsets, DynamicIslandGeometry.ShadowInsets(top: 0, horizontal: 0, bottom: 0))
        XCTAssertEqual(extFrame.width, 388, accuracy: 0.5)
        XCTAssertEqual(extFrame.height, 38, accuracy: 0.5)
        // Visible capsule top sits 6pt below visibleFrame.maxY (1055 - 6 = 1049)
        XCTAssertEqual(extFrame.maxY, 1049, accuracy: 1.0, "External visible pill must float 6pt below menu bar")
        XCTAssertEqual(extFrame.midX, 1920 + 960, accuracy: 1.0)
    }

    @MainActor
    func testAppStateBarPhaseDidSetNotifiesHiddenTransition() {
        let state = AppState()
        var observed: [FloatingBarPhase] = []
        state.onBarPhaseDidChange = { observed.append($0) }

        state.barPhase = .recording
        state.barPhase = .done
        state.barPhase = .hidden
        XCTAssertEqual(observed, [.recording, .done, .hidden])
    }

    func testSkydiveVLMVisualBoxResolvesToExactScreenCoordinates() {
        let raw = """
        {"status":"guide","message":"点击右上角导出按钮","target_ref":null,"visual_box":{"x":0.8,"y":0.1,"width":0.15,"height":0.08},"action":null}
        """
        let decision = SkydivePlanDecision.parse(raw)
        XCTAssertEqual(decision?.status, .guide)
        XCTAssertNotNil(decision?.visualBox)

        let windowFrame = ScreenRect(x: 100, y: 200, width: 1000, height: 500)
        let resolved = decision?.resolvedScreenRect(in: windowFrame)
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved!.x, 900, accuracy: 0.5)
        XCTAssertEqual(resolved!.y, 250, accuracy: 0.5)
        XCTAssertEqual(resolved!.width, 150, accuracy: 0.5)
        XCTAssertEqual(resolved!.height, 40, accuracy: 0.5)
    }

    func testTinyASRProviderRegistryAndHotwordPrioritization() {
        XCTAssertNotNil(ASRProviderRegistry.entry(for: .tinyasr))
        XCTAssertTrue(ASRProviderRegistry.capabilities(for: .tinyasr).supportsRealtimeRecognition)

        let cfg = TinyASRConfig(credentials: ["language": "zh"])
        XCTAssertEqual(cfg?.language, "zh")

        // Filters out noisy dictionary entries and caps cleanly at 32 phrases.
        let noisy = (1...40).map { "专有术语\($0)" } + ["情况；分支", "a", "最佳的（best practice）"]
        let top = ExternalPluginASRClient.prioritizedHotwords(from: noisy, limit: 32)
        XCTAssertEqual(top.count, 32)
        XCTAssertFalse(top.contains("情况；分支"))
        XCTAssertFalse(top.contains("a"))
    }

    // MARK: - 8. External Plugin vs Model Layer Separation & Skydive Independent Vision Model

    func testExternalPluginCatalogExcludesPureASRAndVoiceprintModels() {
        XCTAssertFalse(PluginInstallManager.externalCatalog.isEmpty)
        for item in PluginInstallManager.externalCatalog {
            let slots = Set(item.slots)
            XCTAssertNotEqual(slots, [.asr], "ASR models belong in Model Settings, not External Plugins: \(item.id)")
            XCTAssertNotEqual(slots, [.audioGate], "Voiceprint weights belong in Voiceprint Settings, not External Plugins: \(item.id)")
        }
        XCTAssertTrue(PluginInstallManager.externalCatalog.contains(where: { $0.id == "io.modelcontextprotocol.bridge" }))
    }

    func testSkydiveIndependentModelOverrideAndSyncRegistration() {
        let suite = "SkydiveModelOverrideTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        SkydiveSettings.registerDefaults(defaults)
        XCTAssertEqual(SkydiveSettings.llmProvider(defaults), "")
        XCTAssertEqual(SkydiveSettings.llmModel(defaults), "")

        let base = LLMConfig(
            apiKey: "secret",
            model: "qwen-flash",
            baseURL: "http://127.0.0.1:3425/v1",
            reasoningEffort: "low"
        )
        let unchanged = HostLLMProxy.applyingModelOverride("   ", to: base)
        XCTAssertEqual(unchanged.model, "qwen-flash")

        let overridden = HostLLMProxy.applyingModelOverride("agy-cli/claude-sonnet-5-5", to: base)
        XCTAssertEqual(overridden.model, "agy-cli/claude-sonnet-5-5")
        XCTAssertEqual(overridden.apiKey, "secret")
        XCTAssertEqual(overridden.baseURL, "http://127.0.0.1:3425/v1")
        XCTAssertEqual(overridden.reasoningEffort, "low")

        XCTAssertTrue(SyncedPreferences.synced.contains(SkydiveSettings.llmProviderKey))
        XCTAssertTrue(SyncedPreferences.synced.contains(SkydiveSettings.llmModelKey))
    }

    // MARK: - 9. Freefall Core Patterns (Instant Commands, Streaming DSL, Ink, AX Diff & Bridge)

    func testInstantDesktopCommandMatcherHandlesChineseEnglishAndRepeatScroll() {
        let down = InstantDesktopCommandMatcher.match("向下滚动页面")
        XCTAssertEqual(down?.action.kind, .scroll)
        XCTAssertEqual(down?.action.deltaY, -6)
        XCTAssertEqual(down?.isRepeatableScroll, true)

        let repeatDown = InstantDesktopCommandMatcher.match("再来一点", lastScrollDelta: -6)
        XCTAssertEqual(repeatDown?.action.kind, .scroll)
        XCTAssertEqual(repeatDown?.action.deltaY, -6)

        let nextTab = InstantDesktopCommandMatcher.match("next tab")
        XCTAssertEqual(nextTab?.action.kind, .hotkey)
        XCTAssertEqual(nextTab?.action.key, "tab")
        XCTAssertEqual(nextTab?.action.modifiers, ["ctrl"])

        let zoomIn = InstantDesktopCommandMatcher.match("放大")
        XCTAssertEqual(zoomIn?.action.kind, .hotkey)
        XCTAssertEqual(zoomIn?.action.key, "=")
        XCTAssertEqual(zoomIn?.action.modifiers, ["cmd"])

        let click = InstantDesktopCommandMatcher.match("点一下")
        XCTAssertEqual(click?.action.kind, .click)

        let complexGoal = InstantDesktopCommandMatcher.match("帮我找到页面右上角的导出按钮并点击")
        XCTAssertNil(complexGoal, "Complex multi-step goals must go to the planner, not instant matcher")
    }

    func testStreamingDesktopDSLBufferParsesIncrementalLinesAndRejectsZeroLengthArrow() {
        var buffer = DesktopDSLStreamBuffer()
        let chunk1 = buffer.append("say \"正在定位导出按钮\"\ncircle ")
        XCTAssertEqual(chunk1, [.say("正在定位导出按钮")])

        let chunk2 = buffer.append("e4 \"导出按钮\"\narrow 100 100 100 100 \"degenerate\"\narrow 100 120 340 260 \"点这里\"\nclick #4 \"导出\"\npress cmd+s\ndone \"完成\"")
        XCTAssertEqual(chunk2.count, 4)
        XCTAssertEqual(chunk2[0], .circle(elementRef: "e4", x: nil, y: nil, radius: 26, label: "导出按钮"))
        XCTAssertEqual(chunk2[1], .arrow(from: ScreenPoint(x: 100, y: 120), to: ScreenPoint(x: 340, y: 260), label: "点这里"))
        if case .action(let clickAction, _) = chunk2[2] {
            XCTAssertEqual(clickAction.kind, .click)
            XCTAssertEqual(clickAction.elementRef, "e4")
        } else {
            XCTFail("Expected click action for #4")
        }
        if case .action(let pressAction, _) = chunk2[3] {
            XCTAssertEqual(pressAction.kind, .hotkey)
            XCTAssertEqual(pressAction.key, "s")
            XCTAssertEqual(pressAction.modifiers, ["cmd"])
        } else {
            XCTFail("Expected press cmd+s action")
        }

        let tail = buffer.finish()
        XCTAssertEqual(tail, [.done("完成")])
    }

    func testAXSnapshotDiffDetectsWindowAndFocusTransitions() {
        let before = AXTreeSnapshot(
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            windowTitle: "Home",
            windowFrame: ScreenRect(x: 0, y: 0, width: 1200, height: 800),
            elements: [
                AXElementNode(ref: "e1", role: "AXButton", title: "Export", frame: ScreenRect(x: 10, y: 10, width: 60, height: 28), isFocused: false),
            ]
        )
        let same = AXSnapshotDiff.compare(before: before, after: before)
        XCTAssertFalse(same.changed)

        let after = AXTreeSnapshot(
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            windowTitle: "Export Dialog",
            windowFrame: ScreenRect(x: 0, y: 0, width: 1200, height: 800),
            elements: [
                AXElementNode(ref: "e1", role: "AXButton", title: "Save", frame: ScreenRect(x: 10, y: 10, width: 60, height: 28), isFocused: true),
            ]
        )
        let diff = AXSnapshotDiff.compare(before: before, after: after)
        XCTAssertTrue(diff.changed)
        XCTAssertTrue(diff.summary.contains("Export Dialog"))
    }

    func testFreefallBridgeProviderMappingManifestAndLocalOnlyKeys() throws {
        // 1. Embedded manifest decodes cleanly as a valid Type4U v1 external agent plugin.
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(FreefallBridgeManager.manifestJSONString.utf8))
        XCTAssertTrue(manifest.isCompatible)
        XCTAssertEqual(manifest.id, FreefallBridgeManager.pluginID)
        XCTAssertEqual(manifest.slots, [.agent])
        XCTAssertTrue(manifest.runtime.isExternal)

        // 2. Provider mapping translates Magpie, Claude, Gemini, and OpenAI into Freefall CLI specs.
        let magpieSpec = FreefallBridgeManager.mapProviderSpec(
            providerID: LLMProvider.magpie.rawValue,
            model: "agy-cli/gemini-4-neon",
            baseURL: "http://127.0.0.1:3425/v1",
            apiKey: ""
        )
        XCTAssertEqual(magpieSpec.providerArg, "openai-compatible:agy-cli/gemini-4-neon")
        XCTAssertEqual(magpieSpec.environment["OPENAI_BASE_URL"], "http://127.0.0.1:3425/v1")

        let claudeSpec = FreefallBridgeManager.mapProviderSpec(
            providerID: LLMProvider.claude.rawValue,
            model: "claude-sonnet-4-5",
            baseURL: "https://api.anthropic.com",
            apiKey: "sk-ant-test"
        )
        XCTAssertEqual(claudeSpec.providerArg, "anthropic:claude-sonnet-4-5")
        XCTAssertEqual(claudeSpec.environment["ANTHROPIC_API_KEY"], "sk-ant-test")

        // 3. Wire modes map 1:1 to Freefall Protocol v1.
        XCTAssertEqual(FreefallBridgeManager.freefallWireMode(for: .guide), "guide")
        XCTAssertEqual(FreefallBridgeManager.freefallWireMode(for: .background), "background")
        XCTAssertEqual(FreefallBridgeManager.freefallWireMode(for: .act), "drive")
        XCTAssertEqual(FreefallBridgeManager.freefallWireMode(for: .dryRun), "dry-run")

        // 4. Local-only sync keys registered properly.
        XCTAssertTrue(SyncedPreferences.localOnly.contains(SkydiveSettings.backendKey))
        XCTAssertTrue(SyncedPreferences.localOnly.contains(SkydiveSettings.freefallBrainURLKey))
    }

    // MARK: - 10. Regression Guards for Today's 10-Bug Audit

    func testNonChineseLocaleIntelliSensePromptHitsCachedSystemPrefix() {
        let request = IntelliSenseRequest(
            text: "schedule a standup tomorrow at 9am",
            context: .appOnly(TargetApplicationContext(processIdentifier: nil, bundleIdentifier: "com.apple.Notes", displayName: "Notes")),
            settings: IntelliSenseSettings(),
            expressionProfile: nil,
            vocabularyHints: ["Type4U"]
        )
        let prompt = IntelliSensePromptBuilder.build(request: request, locale: .ja)
        let expectedPrefix = IntelliSensePromptBuilder.staticSystemPrefix(for: .ja)
        let prepared = LLMPreparedPrompt.make(
            text: request.text,
            prompt: prompt,
            inputBoundary: .cachedSystemPrefix(expectedPrefix)
        )
        XCTAssertEqual(prepared.system, IntelliSensePromptBuilder.internationalStaticSystemPrefix)
        XCTAssertTrue(prepared.user.contains("# Dictation to Refine"))
        XCTAssertTrue(prepared.user.contains("schedule a standup tomorrow at 9am"))
        XCTAssertFalse(prepared.user.contains("# 角色与边界"))
    }

    func testMouseYankKillSwitchGraceWindowAndDistanceThreshold() {
        let now = ContinuousClock.now
        let expected = CGPoint(x: 500, y: 300)

        // Synthetic jump > 64pt inside 250ms grace window must NEVER self-trigger emergency stop.
        XCTAssertFalse(HostInputActuator.shouldTriggerMouseYank(
            currentCGPoint: CGPoint(x: 100, y: 100),
            expectedCGPoint: expected,
            now: now,
            suppressUntil: now + .milliseconds(200)
        ))

        // After grace window expires, real physical mouse movement > 64pt triggers emergency stop.
        XCTAssertTrue(HostInputActuator.shouldTriggerMouseYank(
            currentCGPoint: CGPoint(x: 620, y: 300),
            expectedCGPoint: expected,
            now: now + .milliseconds(300),
            suppressUntil: now + .milliseconds(200)
        ))

        // Small jitter <= 64pt after grace window does not trigger emergency stop.
        XCTAssertFalse(HostInputActuator.shouldTriggerMouseYank(
            currentCGPoint: CGPoint(x: 530, y: 320),
            expectedCGPoint: expected,
            now: now + .milliseconds(300),
            suppressUntil: now + .milliseconds(200)
        ))
    }

    func testDesktopOverlayMultiDisplayCGFrameConversion() {
        let primaryHeight: CGFloat = 982
        // 1. Primary MacBook screen (AppKit bottom-left 0,0 -> CG top-left 0,0)
        let primaryCG = DesktopOverlayController.cgFrame(
            forAppKitFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(primaryCG, CGRect(x: 0, y: 0, width: 1512, height: 982))

        // 2. External display stacked ABOVE primary (AppKit y=982..2422 -> CG y=-1440..0)
        let aboveCG = DesktopOverlayController.cgFrame(
            forAppKitFrame: CGRect(x: 0, y: 982, width: 3440, height: 1440),
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(aboveCG, CGRect(x: 0, y: -1440, width: 3440, height: 1440))

        // 3. External display to the RIGHT with taller height (AppKit y=0..1080 -> CG y=-98..982)
        let rightCG = DesktopOverlayController.cgFrame(
            forAppKitFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(rightCG, CGRect(x: 1512, y: -98, width: 1920, height: 1080))
    }

    func testFreefallDisplayDescriptorMatchesStrictProtocolV1Schema() {
        let display = FreefallBridgeManager.makeDisplayDescriptor(
            id: "main",
            widthPt: 1512,
            heightPt: 982,
            scale: 2.0,
            originX: 0,
            originY: 0
        )
        XCTAssertEqual(Set(display.keys), ["id", "width_pt", "height_pt", "scale", "origin"])
        XCTAssertEqual(display["id"] as? String, "main")
        XCTAssertEqual(display["width_pt"] as? Double, 1512)
        XCTAssertEqual(display["height_pt"] as? Double, 982)
        XCTAssertEqual(display["scale"] as? Double, 2.0)
        XCTAssertEqual(display["origin"] as? [Double], [0, 0])
    }

    func testSceneControlledTogglesStayLocalOnlyToPreventCrossMacOverwrite() {
        XCTAssertTrue(SyncedPreferences.localOnly.contains(ScenePresetSettings.activePresetIDKey))
        XCTAssertTrue(SyncedPreferences.localOnly.contains(DynamicIslandSettings.enabledKey))
        XCTAssertTrue(SyncedPreferences.localOnly.contains(AppAutoModeSettings.enabledKey))
        XCTAssertFalse(SyncedPreferences.synced.contains(DynamicIslandSettings.enabledKey))
        XCTAssertFalse(SyncedPreferences.synced.contains(AppAutoModeSettings.enabledKey))
    }
}
