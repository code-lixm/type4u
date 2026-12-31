import XCTest
@testable import Type4Me
@testable import Type4UPluginCore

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
}
