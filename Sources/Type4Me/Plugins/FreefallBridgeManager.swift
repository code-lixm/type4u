import AppKit
import Foundation
import Type4UPluginCore

/// Environment and CLI specification computed from Type4U's active LLM configuration
/// for spawning an isolated `freefall-brain` process (passed strictly via process env,
/// never persisted to disk).
struct FreefallProviderLaunchSpec: Equatable, Sendable {
    let providerArg: String
    let environment: [String: String]
}

/// Installation & live reachability state of the optional Freefall Brain plugin / daemon.
enum FreefallBridgeStatus: Equatable, Sendable {
    case notInstalled
    case externalBrainOnline(url: String)
    case installedReady
    case installing(step: String)
    case failed(String)
}

/// Manages the optional external `com.type4u.plugin.freefall-bridge` plugin and native
/// Freefall Protocol v1 WebSocket auto-attach (`ws://127.0.0.1:8765/v1/session`).
///
/// Three zero-friction paths:
/// 1. If a Freefall Brain is already running at `ws://127.0.0.1:8765/v1/session`, Type4U
///    connects directly via native `URLSessionWebSocketTask` — zero Python install needed.
/// 2. Clicking "Install / Update Freefall Brain" runs an isolated `uv` (or `python3 -m venv`)
///    installation inside `Application Support/Type4Me/plugins/com.type4u.plugin.freefall-bridge/`
///    skipping Freefall's Swift UI, `whisper.cpp`, and mic dependencies.
/// 3. Passes Type4U's active Skydive/Text LLM model & credentials strictly via child env vars.
@MainActor
@Observable
final class FreefallBridgeManager {
    static let shared = FreefallBridgeManager()
    static let pluginID = "com.type4u.plugin.freefall-bridge"
    static let upstreamGitURL = "https://github.com/walidboulanouar/freefall.git"

    private(set) var status: FreefallBridgeStatus = .notInstalled
    private(set) var lastLogLine: String = ""
    private var installTask: Task<Void, Never>?

    private init() {
        refreshStatus()
    }

    nonisolated static var pluginDirectory: URL {
        PluginInstallManager.pluginsDirectory.appendingPathComponent(pluginID, isDirectory: true)
    }

    nonisolated static var venvFreefallBinary: URL {
        pluginDirectory.appendingPathComponent(".venv/bin/freefall")
    }

    nonisolated static var bridgeExecutable: URL {
        pluginDirectory.appendingPathComponent("freefall-bridge")
    }

    nonisolated static var isPluginInstalled: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: pluginDirectory.appendingPathComponent("manifest.json").path)
            && fm.isExecutableFile(atPath: bridgeExecutable.path)
            && fm.isExecutableFile(atPath: venvFreefallBinary.path)
    }

    var canHandleSession: Bool {
        switch status {
        case .installedReady, .externalBrainOnline:
            return true
        default:
            return Self.isPluginInstalled
        }
    }

    func refreshStatus() {
        if case .installing = status { return }
        let brainURLString = SkydiveSettings.freefallBrainURL()
        let installed = Self.isPluginInstalled
        status = installed ? .installedReady : .notInstalled

        Task.detached(priority: .utility) { [weak self] in
            let reachable = Self.probeWebSocketPortReachable(urlString: brainURLString)
            await MainActor.run {
                guard let self else { return }
                if case .installing = self.status { return }
                if reachable {
                    self.status = .externalBrainOnline(url: brainURLString)
                } else if Self.isPluginInstalled {
                    self.status = .installedReady
                } else {
                    self.status = .notInstalled
                }
            }
        }
    }

    /// Maps Type4U's active Skydive/Text LLM config into Freefall's `--provider` syntax
    /// plus child-process environment variables (pure & unit-testable).
    nonisolated static func mapProviderSpec(
        providerID: String,
        model: String,
        baseURL: String,
        apiKey: String
    ) -> FreefallProviderLaunchSpec {
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var env: [String: String] = [:]

        switch providerID {
        case LLMProvider.claude.rawValue:
            if !apiKey.isEmpty { env["ANTHROPIC_API_KEY"] = apiKey }
            if !trimmedBase.isEmpty { env["ANTHROPIC_BASE_URL"] = trimmedBase }
            return FreefallProviderLaunchSpec(
                providerArg: "anthropic:\(trimmedModel.isEmpty ? "claude-sonnet-4-5" : trimmedModel)",
                environment: env
            )
        case LLMProvider.gemini.rawValue:
            if !apiKey.isEmpty { env["GEMINI_API_KEY"] = apiKey }
            return FreefallProviderLaunchSpec(
                providerArg: "gemini:\(trimmedModel.isEmpty ? "gemini-2.5-flash" : trimmedModel)",
                environment: env
            )
        case LLMProvider.deepseek.rawValue:
            if !apiKey.isEmpty { env["DEEPSEEK_API_KEY"] = apiKey }
            return FreefallProviderLaunchSpec(
                providerArg: "deepseek:\(trimmedModel.isEmpty ? "deepseek-chat" : trimmedModel)",
                environment: env
            )
        case LLMProvider.ollama.rawValue:
            if !trimmedBase.isEmpty { env["OLLAMA_HOST"] = trimmedBase }
            return FreefallProviderLaunchSpec(
                providerArg: "ollama:\(trimmedModel.isEmpty ? "qwen2.5vl:7b" : trimmedModel)",
                environment: env
            )
        case LLMProvider.openai.rawValue:
            if !apiKey.isEmpty { env["OPENAI_API_KEY"] = apiKey }
            if !trimmedBase.isEmpty { env["OPENAI_BASE_URL"] = trimmedBase }
            return FreefallProviderLaunchSpec(
                providerArg: "openai:\(trimmedModel.isEmpty ? "gpt-4o" : trimmedModel)",
                environment: env
            )
        default:
            // Magpie gateway, OpenRouter, Bailian, Doubao, Custom: OpenAI-compatible endpoint.
            env["OPENAI_API_KEY"] = apiKey.isEmpty ? "type4u-local-gateway" : apiKey
            if !trimmedBase.isEmpty { env["OPENAI_BASE_URL"] = trimmedBase }
            return FreefallProviderLaunchSpec(
                providerArg: "openai-compatible:\(trimmedModel.isEmpty ? "default" : trimmedModel)",
                environment: env
            )
        }
    }

    /// Builds a strict Freefall Protocol v1 `Display` descriptor (`additionalProperties: false`).
    nonisolated static func makeDisplayDescriptor(
        id: String,
        widthPt: Double,
        heightPt: Double,
        scale: Double,
        originX: Double,
        originY: Double
    ) -> [String: Any] {
        [
            "id": id,
            "width_pt": widthPt,
            "height_pt": heightPt,
            "scale": max(1.0, scale),
            "origin": [originX, originY],
        ]
    }

    /// Maps Type4U's `SkydiveExecutionMode` to Freefall Protocol v1's wire `mode`.
    nonisolated static func freefallWireMode(for mode: SkydiveExecutionMode) -> String {
        switch mode {
        case .guide:      return "guide"
        case .background: return "background"
        case .act:        return "drive"
        case .dryRun:     return "dry-run"
        }
    }

    /// One-click isolated installer / updater for `com.type4u.plugin.freefall-bridge`.
    /// Uses `uv` when available (falling back to `python3 -m venv`), installing only
    /// Freefall's pure Brain package into the plugin's private `.venv/`.
    func installOrUpdate() {
        if case .installing = status { return }
        status = .installing(step: L("正在准备独立插件目录与 Python 环境…", "Preparing isolated plugin folder & Python environment…"))
        lastLogLine = ""

        installTask?.cancel()
        installTask = Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try Self.performIsolatedInstall { line in
                        Task { @MainActor [weak self] in
                            self?.lastLogLine = line
                            self?.status = .installing(step: line)
                        }
                    }
                }.value
                await MainActor.run {
                    guard let self else { return }
                    PluginHost.shared.reloadAll()
                    self.status = .installedReady
                    self.lastLogLine = L("Freefall Brain 插件已就绪", "Freefall Brain plugin ready")
                }
            } catch {
                await MainActor.run {
                    self?.status = .failed(error.localizedDescription)
                }
            }
        }
    }

    func uninstall() {
        installTask?.cancel()
        installTask = nil
        try? PluginHost.shared.uninstallExternal(pluginID: Self.pluginID)
        refreshStatus()
    }

    /// Runs a desktop goal through either an already-running Freefall Brain WebSocket
    /// (`ws://127.0.0.1:8765/v1/session`) or the installed external `freefall-bridge` plugin.
    func runTask(goal: String, mode: SkydiveExecutionMode) async throws -> String {
        let brainURLString = SkydiveSettings.freefallBrainURL()
        let wireMode = Self.freefallWireMode(for: mode)

        // Path 1: Directly attach to an already-running Freefall Brain over native WebSocket (zero Python overhead).
        if Self.probeWebSocketPortReachable(urlString: brainURLString),
           let wsURL = URL(string: brainURLString) {
            return try await runDirectlyOverFreefallWebSocket(wsURL: wsURL, goal: goal, mode: mode, wireMode: wireMode)
        }

        // Path 2: Invoke the installed external `com.type4u.plugin.freefall-bridge` stdio plugin.
        guard Self.isPluginInstalled else {
            throw NSError(
                domain: "Type4U.FreefallBridge",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: L("Freefall Brain 尚未安装且本地 8765 端口未运行。", "Freefall Brain is neither installed nor running on port 8765.")]
            )
        }

        var env: [String: String] = [
            "FREEFALL_BRAIN_URL": brainURLString,
        ]
        if let desc = await HostLLMProxy.shared.resolvedRuntimeDescriptor(
            providerOverride: SkydiveSettings.llmProvider(),
            modelOverride: SkydiveSettings.llmModel()
        ) {
            let spec = Self.mapProviderSpec(
                providerID: desc.providerID,
                model: desc.model,
                baseURL: desc.baseURL,
                apiKey: desc.apiKey
            )
            env["FREEFALL_PROVIDER"] = spec.providerArg
            for (k, v) in spec.environment { env[k] = v }
        }

        let result = try await PluginHost.shared.invokeExternal(
            pluginID: Self.pluginID,
            method: "agent.run",
            params: .object([
                "goal": .string(goal),
                "mode": .string(wireMode),
                "brainURL": .string(brainURLString),
            ]),
            timeoutSeconds: 45,
            extraEnvironment: env
        )
        if let summary = result?.objectValue?["summary"]?.stringValue, !summary.isEmpty {
            return summary
        }
        return L("Freefall Brain 已完成任务。", "Freefall Brain completed task.")
    }

    // MARK: - Native Freefall Protocol v1 WebSocket Client (Auto-Attach)

    private func runDirectlyOverFreefallWebSocket(
        wsURL: URL,
        goal: String,
        mode: SkydiveExecutionMode,
        wireMode: String
    ) async throws -> String {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let ws = session.webSocketTask(with: wsURL)
        ws.resume()
        defer { ws.cancel(with: .normalClosure, reason: nil) }

        func sendEnvelope(type: String, sessionID: String?, data: [String: Any]) async throws {
            var envelope: [String: Any] = [
                "type": type,
                "id": UUID().uuidString,
                "ts": Date().timeIntervalSince1970,
                "data": data,
            ]
            if let sessionID { envelope["session"] = sessionID }
            let raw = try JSONSerialization.data(withJSONObject: envelope)
            let text = String(data: raw, encoding: .utf8) ?? "{}"
            try await ws.send(.string(text))
        }

        let snapshot = HostAXInspector.captureFrontmostSnapshot()
        let screens = NSScreen.screens
        let primaryHeight = screens.first?.frame.height ?? 900
        let mainScreen = NSScreen.main ?? screens.first
        let screenW = Int(mainScreen?.frame.width ?? 1440)
        let screenH = Int(mainScreen?.frame.height ?? 900)
        let displayDescriptors: [[String: Any]] = screens.isEmpty
            ? [Self.makeDisplayDescriptor(id: "main", widthPt: Double(screenW), heightPt: Double(screenH), scale: 2.0, originX: 0, originY: 0)]
            : screens.enumerated().map { idx, screen in
                let cg = DesktopOverlayController.cgFrame(forAppKitFrame: screen.frame, primaryScreenHeight: primaryHeight)
                return Self.makeDisplayDescriptor(
                    id: idx == 0 ? "main" : "display-\(idx)",
                    widthPt: Double(cg.width),
                    heightPt: Double(cg.height),
                    scale: Double(screen.backingScaleFactor),
                    originX: Double(cg.minX),
                    originY: Double(cg.minY)
                )
            }

        // 1. Handshake: `session.create` (Freefall Protocol v1)
        try await sendEnvelope(
            type: "session.create",
            sessionID: nil,
            data: [
                "client": "type4u-macos",
                "platform": "macos",
                "mode": wireMode,
                "modes": ["dry-run", "background", "drive", "guide"],
                "drive_consent": mode == .act,
                "confirmations": SkydiveSettings.requireConfirmation(),
                "target_app": snapshot?.appName ?? NSNull(),
                "displays": displayDescriptors,
                "capabilities": ["ink", "ax"],
            ]
        )

        var sessionID: String? = nil
        var lastSay = L("Freefall Brain 已接管任务", "Freefall Brain task completed")
        var overlayItems: [OverlayAnnotation] = []
        let deadline = Date().addingTimeInterval(30)

        while Date() < deadline && !Task.isCancelled && !HostInputActuator.shared.isEmergencyStopped {
            let message = try await ws.receive()
            let rawData: Data
            switch message {
            case .string(let s): rawData = Data(s.utf8)
            case .data(let d): rawData = d
            @unknown default: continue
            }
            guard let env = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any],
                  let msgType = env["type"] as? String else {
                continue
            }
            let data = (env["data"] as? [String: Any]) ?? [:]

            switch msgType {
            case "session.created":
                sessionID = (data["session"] as? String) ?? (env["session"] as? String)
                // Send current AX elements table before submitting the spoken instruction.
                if let snap = snapshot {
                    let axItems: [[String: Any]] = snap.elements.enumerated().map { idx, el in
                        [
                            "n": idx + 1,
                            "role": el.role,
                            "title": el.title,
                            "enabled": el.isEnabled,
                            "x": Int(el.frame.x),
                            "y": Int(el.frame.y),
                            "w": Int(el.frame.width),
                            "h": Int(el.frame.height),
                        ]
                    }
                    try await sendEnvelope(
                        type: "ax.elements",
                        sessionID: sessionID,
                        data: [
                            "table": snap.compactPromptSummary(),
                            "frame_seq": 1,
                            "frame": ["w": Int(snap.windowFrame?.width ?? Double(screenW)), "h": Int(snap.windowFrame?.height ?? Double(screenH))],
                            "app": snap.appName,
                            "elements": axItems,
                        ]
                    )
                }
                try await sendEnvelope(
                    type: "input.text.append",
                    sessionID: sessionID,
                    data: ["text": goal, "spoken": true]
                )

            case "say":
                if let text = data["text"] as? String, !text.isEmpty {
                    lastSay = text
                    DesktopOverlayController.shared.show(annotations: overlayItems, statusBanner: text, mode: mode)
                }

            case "ink.draw":
                if let shape = data["shape"] as? String {
                    let params = (data["params"] as? [String: Any]) ?? [:]
                    if shape == "clear" {
                        overlayItems.removeAll()
                    } else if shape == "circle",
                              let x = params["x"] as? Double, let y = params["y"] as? Double {
                        let r = max(14, (params["r"] as? Double) ?? 24)
                        overlayItems.append(OverlayAnnotation(kind: .circle, rect: ScreenRect(x: x - r, y: y - r, width: r * 2, height: r * 2), label: params["label"] as? String))
                    } else if shape == "arrow",
                              let x1 = params["x1"] as? Double, let y1 = params["y1"] as? Double,
                              let x2 = params["x2"] as? Double, let y2 = params["y2"] as? Double {
                        overlayItems.append(OverlayAnnotation(kind: .arrow, rect: ScreenRect(x: x1, y: y1, width: 1, height: 1), endPoint: ScreenPoint(x: x2, y: y2), label: params["label"] as? String))
                    } else if shape == "rect",
                              let x = params["x"] as? Double, let y = params["y"] as? Double,
                              let w = params["w"] as? Double, let h = params["h"] as? Double {
                        overlayItems.append(OverlayAnnotation(kind: .highlightRect, rect: ScreenRect(x: x, y: y, width: w, height: h), label: params["label"] as? String))
                    }
                    DesktopOverlayController.shared.show(annotations: overlayItems, statusBanner: lastSay, mode: mode)
                }

            case "computer.commands":
                let cmds = (data["cmds"] as? [[String: Any]]) ?? []
                var results: [[String: Any]] = []
                for wireCmd in cmds {
                    let cmdID = (wireCmd["cmd_id"] as? String) ?? UUID().uuidString
                    let line = (wireCmd["line"] as? String) ?? ""
                    var ok = true
                    var errText: String? = nil

                    if let parsed = DesktopDSLParser.parseLine(line) {
                        if case .action(let rawAction, let summary) = parsed {
                            if mode == .guide || mode == .dryRun {
                                lastSay = summary
                            } else {
                                let el = rawAction.elementRef.flatMap { HostAXInspector.cachedElementNode(forRef: $0) }
                                let action = InputActionRequest(
                                    kind: rawAction.kind,
                                    elementRef: rawAction.elementRef,
                                    x: rawAction.x,
                                    y: rawAction.y,
                                    deltaY: rawAction.deltaY,
                                    text: rawAction.text,
                                    key: rawAction.key,
                                    modifiers: rawAction.modifiers,
                                    targetLabel: rawAction.targetLabel,
                                    backgroundOnly: mode == .background || (wireCmd["ax_only"] as? Bool ?? false)
                                )
                                let verdict = HostInputActuator.shared.execute(
                                    action,
                                    resolvedElement: el,
                                    requireConfirmation: SkydiveSettings.requireConfirmation()
                                )
                                if verdict != .allowed {
                                    ok = false
                                    errText = "Blocked or requires confirmation by Type4U kernel"
                                }
                            }
                        }
                    }
                    var entry: [String: Any] = [
                        "cmd_id": cmdID,
                        "ok": ok,
                        "at": Date().timeIntervalSince1970,
                    ]
                    if let errText { entry["error"] = errText }
                    results.append(entry)
                }
                try await sendEnvelope(type: "computer.command.results", sessionID: sessionID, data: ["results": results])

            case "task.updated":
                if let state = data["state"] as? String, state == "done" || state == "stopped" {
                    if let title = data["title"] as? String, !title.isEmpty, lastSay.isEmpty {
                        lastSay = title
                    }
                    return lastSay
                }

            case "error":
                let msg = (data["message"] as? String) ?? "Freefall Brain returned an error"
                throw NSError(domain: "Type4U.FreefallBridge", code: -2, userInfo: [NSLocalizedDescriptionKey: msg])

            default:
                break
            }
        }
        return lastSay
    }

    // MARK: - Non-Blocking Local Port Probe & Isolated Installer

    nonisolated static func probeWebSocketPortReachable(urlString: String) -> Bool {
        guard let url = URL(string: urlString),
              let host = url.host,
              let port = url.port ?? (url.scheme == "wss" ? 443 : 80) as Int? else {
            return false
        }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let addrList = res else {
            return false
        }
        defer { freeaddrinfo(addrList) }

        let fd = socket(addrList.pointee.ai_family, addrList.pointee.ai_socktype, addrList.pointee.ai_protocol)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var tv = timeval(tv_sec: 0, tv_usec: 180_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        return connect(fd, addrList.pointee.ai_addr, addrList.pointee.ai_addrlen) == 0
    }

    nonisolated private static func performIsolatedInstall(
        onProgress: @escaping @Sendable (String) -> Void
    ) throws {
        let dir = pluginDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        onProgress(L("写入插件清单与 stdio 协议桥接器…", "Writing manifest.json and stdio bridge adapter…"))
        try manifestJSONString.write(
            to: dir.appendingPathComponent("manifest.json"),
            atomically: true,
            encoding: .utf8
        )
        let bridgeURL = dir.appendingPathComponent("freefall-bridge")
        try bridgePythonScript.write(to: bridgeURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bridgeURL.path)

        let venvDir = dir.appendingPathComponent(".venv")
        let uvPath = findExecutable(["/Users/\(NSUserName())/.local/bin/uv", "/opt/homebrew/bin/uv", "/usr/local/bin/uv"])
        let pythonPath = findExecutable(["/Users/\(NSUserName())/.local/bin/python3.12", "/opt/homebrew/bin/python3.12", "/opt/homebrew/bin/python3", "/usr/bin/python3"])

        if let uv = uvPath {
            onProgress(L("使用 uv 创建独立虚拟环境…", "Creating isolated .venv with uv…"))
            try runShell(uv, args: ["venv", "--python", "3.12", venvDir.path], cwd: dir)
            onProgress(L("正在从 GitHub 安装纯 Freefall Brain（跳过录音与桌面壳）…", "Installing Freefall Brain from GitHub via uv…"))
            try runShell(
                uv,
                args: ["pip", "install", "--python", venvDir.appendingPathComponent("bin/python").path, "--upgrade", "git+\(upstreamGitURL)"],
                cwd: dir
            )
        } else if let py = pythonPath {
            onProgress(L("创建独立 Python 虚拟环境…", "Creating isolated Python .venv…"))
            try runShell(py, args: ["-m", "venv", venvDir.path], cwd: dir)
            onProgress(L("正在从 GitHub 安装纯 Freefall Brain…", "Installing Freefall Brain from GitHub via pip…"))
            try runShell(
                venvDir.appendingPathComponent("bin/pip").path,
                args: ["install", "--upgrade", "git+\(upstreamGitURL)"],
                cwd: dir
            )
        } else {
            throw NSError(
                domain: "Type4U.FreefallBridge",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: L("未找到 uv 或 Python 3.11+，请先安装 uv 或 Python 3.12。", "Neither uv nor Python 3.11+ was found on this Mac.")]
            )
        }

        guard FileManager.default.isExecutableFile(atPath: venvFreefallBinary.path) else {
            throw NSError(
                domain: "Type4U.FreefallBridge",
                code: -4,
                userInfo: [NSLocalizedDescriptionKey: L("安装完成但未找到 .venv/bin/freefall 可执行文件。", "Install completed but .venv/bin/freefall was not found.")]
            )
        }
    }

    nonisolated private static func findExecutable(_ candidates: [String]) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    nonisolated private static func runShell(_ executable: String, args: [String], cwd: URL) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        proc.currentDirectoryURL = cwd
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errMsg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "exit \(proc.terminationStatus)"
            throw NSError(
                domain: "Type4U.FreefallBridge",
                code: Int(proc.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: String(errMsg.suffix(300))]
            )
        }
    }

    // MARK: - Embedded Plugin Manifest & Stdio Adapter (Self-Contained, Zero Bundle Bloat)

    nonisolated static let manifestJSONString: String = #"""
    {
      "apiVersion": 1,
      "id": "com.type4u.plugin.freefall-bridge",
      "name": "Freefall Brain Bridge",
      "localizedNameZH": "Freefall Brain 桌面大脑桥接",
      "version": "1.0.0",
      "summary": "Out-of-process stdio bridge connecting Type4U's voice & kernel safety guardrails to upstream walidboulanouar/freefall Brain over Protocol v1.",
      "localizedSummaryZH": "外部 stdio 协议桥接插件：将 Type4U 语音输入与安全护栏连接到上游 Freefall Brain（支持自动复用 127.0.0.1:8765 或按需隔离拉起）。",
      "author": "Type4U / Freefall Ecosystem",
      "iconSymbol": "brain.filled.head.profile",
      "slots": ["agent"],
      "permissions": ["voice.events", "ax.read", "screen.capture", "overlay.draw", "input.actuate", "llm.proxy", "store.rw"],
      "runtime": {
        "type": "stdio",
        "executable": "freefall-bridge",
        "args": []
      },
      "homepageURL": "https://github.com/walidboulanouar/freefall"
    }
    """#

    nonisolated static let bridgePythonScript: String = #"""
    #!/usr/bin/env python3
    """Type4U <-> Freefall Brain stdio JSON-RPC 2.0 adapter (Freefall Protocol v1)."""
    import asyncio
    import json
    import os
    import socket
    import subprocess
    import sys
    import time
    import uuid
    from pathlib import Path

    PLUGIN_DIR = Path(__file__).resolve().parent
    VENV_PYTHON = PLUGIN_DIR / ".venv" / "bin" / "python"
    VENV_FREEFALL = PLUGIN_DIR / ".venv" / "bin" / "freefall"

    # Re-exec inside isolated .venv when launched with system python3.
    if VENV_PYTHON.exists() and Path(sys.executable).resolve() != VENV_PYTHON.resolve():
        os.execv(str(VENV_PYTHON), [str(VENV_PYTHON), __file__, *sys.argv[1:]])

    import websockets  # noqa: E402

    _brain_proc = None
    _pending_host_calls = {}


    def write_rpc(obj):
        sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
        sys.stdout.flush()


    def reply(req_id, result=None, error=None):
        msg = {"jsonrpc": "2.0", "id": req_id}
        if error is not None:
            msg["error"] = error
        else:
            msg["result"] = result
        write_rpc(msg)


    def port_open(host, port):
        try:
            with socket.create_connection((host, port), timeout=0.25):
                return True
        except OSError:
            return False


    def find_free_port():
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.bind(("127.0.0.1", 0))
            return s.getsockname()[1]


    def ensure_brain_url(preferred_url):
        global _brain_proc
        if preferred_url.startswith("ws://127.0.0.1:"):
            try:
                port_str = preferred_url.split(":", 2)[2].split("/", 1)[0]
                if port_open("127.0.0.1", int(port_str)):
                    return preferred_url
            except Exception:
                pass

        if _brain_proc is not None and _brain_proc.poll() is None:
            return os.environ.get("_TYPE4U_SPAWNED_BRAIN_URL", preferred_url)

        if not VENV_FREEFALL.exists():
            raise RuntimeError("Isolated .venv/bin/freefall not installed")

        port = find_free_port()
        provider = os.environ.get("FREEFALL_PROVIDER", "openai-compatible:default")
        cmd = [str(VENV_FREEFALL), "serve", "--host", "127.0.0.1", "--port", str(port), "--provider", provider]
        _brain_proc = subprocess.Popen(
            cmd,
            cwd=str(PLUGIN_DIR),
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            env=os.environ.copy(),
        )
        url = f"ws://127.0.0.1:{port}/v1/session"
        os.environ["_TYPE4U_SPAWNED_BRAIN_URL"] = url
        deadline = time.time() + 12.0
        while time.time() < deadline:
            if _brain_proc.poll() is not None:
                err = (_brain_proc.stderr.read() or b"").decode("utf-8", "replace")[-300:]
                raise RuntimeError(f"freefall serve exited early: {err}")
            if port_open("127.0.0.1", port):
                return url
            time.sleep(0.15)
        raise RuntimeError("Timed out waiting for isolated freefall-brain WebSocket")


    async def call_host(method, params=None):
        req_id = str(uuid.uuid4())
        loop = asyncio.get_running_loop()
        fut = loop.create_future()
        _pending_host_calls[req_id] = fut
        write_rpc({"jsonrpc": "2.0", "id": req_id, "method": method, "params": params})
        return await asyncio.wait_for(fut, timeout=12.0)


    async def run_agent(goal, mode, preferred_url):
        brain_url = ensure_brain_url(preferred_url)
        ax_snap = await call_host("host.ax.snapshot", {"format": "json"})
        summary = "Freefall Brain task completed"

        async with websockets.connect(brain_url, open_timeout=8) as ws:
            async def send_ff(msg_type, session_id, data):
                env = {"type": msg_type, "id": str(uuid.uuid4()), "ts": time.time(), "data": data}
                if session_id is not None:
                    env["session"] = session_id
                await ws.send(json.dumps(env, ensure_ascii=False))

            app_name = (ax_snap or {}).get("appName") if isinstance(ax_snap, dict) else None
            wf = (ax_snap or {}).get("windowFrame") if isinstance(ax_snap, dict) else None
            w = int((wf or {}).get("width", 1440))
            h = int((wf or {}).get("height", 900))
            await send_ff("session.create", None, {
                "client": "type4u-freefall-bridge",
                "platform": "macos",
                "mode": mode,
                "modes": ["dry-run", "background", "drive", "guide"],
                "drive_consent": mode == "drive",
                "confirmations": True,
                "target_app": app_name,
                "displays": [{"id": "main", "width_pt": w, "height_pt": h, "scale": 2.0, "origin": [0, 0]}],
                "capabilities": ["ink", "ax"],
            })

            session_id = None
            deadline = time.time() + 35.0
            while time.time() < deadline:
                raw = await asyncio.wait_for(ws.recv(), timeout=max(1.0, deadline - time.time()))
                env = json.loads(raw)
                mtype = env.get("type")
                data = env.get("data") or {}

                if mtype == "session.created":
                    session_id = data.get("session") or env.get("session")
                    if isinstance(ax_snap, dict):
                        elems = []
                        for idx, el in enumerate(ax_snap.get("elements") or [], 1):
                            elems.append({
                                "n": idx,
                                "role": el.get("role", ""),
                                "title": el.get("title", ""),
                                "enabled": bool(el.get("isEnabled", True)),
                                "x": int(el.get("x", 0)),
                                "y": int(el.get("y", 0)),
                                "w": int(el.get("width", 0)),
                                "h": int(el.get("height", 0)),
                            })
                        await send_ff("ax.elements", session_id, {
                            "table": ax_snap.get("summary", ""),
                            "frame_seq": 1,
                            "frame": {"w": w, "h": h},
                            "app": app_name or "",
                            "elements": elems,
                        })
                    await send_ff("input.text.append", session_id, {"text": goal, "spoken": True})

                elif mtype == "say":
                    text = data.get("text") or ""
                    if text:
                        summary = text
                        await call_host("host.overlay.show", {"banner": text, "mode": "act" if mode == "drive" else mode})

                elif mtype == "ink.draw":
                    shape = data.get("shape")
                    params = data.get("params") or {}
                    if shape == "clear":
                        await call_host("host.overlay.clear")
                    elif shape == "circle":
                        await call_host("host.overlay.show", {
                            "kind": "circle",
                            "x": params.get("x", 0),
                            "y": params.get("y", 0),
                            "radius": params.get("r", 24),
                            "label": params.get("label") or summary,
                            "banner": summary,
                        })
                    elif shape == "arrow":
                        await call_host("host.overlay.show", {
                            "kind": "arrow",
                            "x": params.get("x1", 0),
                            "y": params.get("y1", 0),
                            "toX": params.get("x2", 0),
                            "toY": params.get("y2", 0),
                            "label": params.get("label") or summary,
                            "banner": summary,
                        })
                    elif shape == "rect":
                        await call_host("host.overlay.show", {
                            "kind": "highlight_rect",
                            "x": params.get("x", 0),
                            "y": params.get("y", 0),
                            "width": params.get("w", 28),
                            "height": params.get("h", 28),
                            "label": params.get("label") or summary,
                            "banner": summary,
                        })

                elif mtype == "computer.commands":
                    results = []
                    for c in (data.get("cmds") or []):
                        cid = c.get("cmd_id") or str(uuid.uuid4())
                        line = (c.get("line") or "").strip()
                        ok = True
                        err = None
                        if mode in ("drive", "background") and line:
                            parts = line.split()
                            verb = parts[0].lower() if parts else ""
                            try:
                                if verb == "click" and len(parts) >= 3:
                                    await call_host("host.input.actuate", {
                                        "kind": "click",
                                        "x": float(parts[1]),
                                        "y": float(parts[2]),
                                        "backgroundOnly": mode == "background",
                                    })
                                elif verb == "scroll" and len(parts) >= 2:
                                    delta = -6 if parts[1] == "down" else (6 if parts[1] == "up" else int(parts[1]))
                                    await call_host("host.input.actuate", {"kind": "scroll", "deltaY": delta})
                                elif verb == "type" and len(parts) >= 2:
                                    await call_host("host.input.actuate", {"kind": "type_text", "text": line[5:].strip('"')})
                                elif verb == "press" and len(parts) >= 2:
                                    chord = parts[1].split("+")
                                    await call_host("host.input.actuate", {
                                        "kind": "hotkey" if len(chord) > 1 else "press_key",
                                        "key": chord[-1],
                                        "modifiers": chord[:-1],
                                    })
                            except Exception as exc:
                                ok = False
                                err = str(exc)
                        entry = {"cmd_id": cid, "ok": ok, "at": time.time()}
                        if err:
                            entry["error"] = err
                        results.append(entry)
                    await send_ff("computer.command.results", session_id, {"results": results})

                elif mtype == "task.updated":
                    if data.get("state") in ("done", "stopped"):
                        break

                elif mtype == "error":
                    raise RuntimeError(data.get("message") or "Freefall Brain error")

        return {"summary": summary}


    async def main():
        loop = asyncio.get_running_loop()
        reader = asyncio.StreamReader()
        protocol = asyncio.StreamReaderProtocol(reader)
        await loop.connect_read_pipe(lambda: protocol, sys.stdin)

        async def handle_request(req):
            req_id = req.get("id")
            method = req.get("method")
            params = req.get("params") or {}
            try:
                if method in ("ping", "agent.status"):
                    reply(req_id, {"ok": True, "venv_freefall": VENV_FREEFALL.exists()})
                elif method == "agent.run":
                    res = await run_agent(
                        goal=params.get("goal", ""),
                        mode=params.get("mode", "guide"),
                        preferred_url=params.get("brainURL") or os.environ.get("FREEFALL_BRAIN_URL", "ws://127.0.0.1:8765/v1/session"),
                    )
                    reply(req_id, res)
                elif method == "agent.stop":
                    reply(req_id, {"stopped": True})
                else:
                    reply(req_id, error={"code": -32601, "message": f"Unknown method: {method}"})
            except Exception as exc:
                reply(req_id, error={"code": -32010, "message": str(exc)})

        try:
            while True:
                raw_line = await reader.readline()
                if not raw_line:
                    break
                line = raw_line.decode("utf-8", "replace").strip()
                if not line:
                    continue
                msg = json.loads(line)
                if "method" in msg:
                    asyncio.create_task(handle_request(msg))
                elif "id" in msg and msg["id"] in _pending_host_calls:
                    fut = _pending_host_calls.pop(msg["id"])
                    if "error" in msg and msg["error"]:
                        fut.set_exception(RuntimeError(msg["error"].get("message", "host error")))
                    else:
                        fut.set_result(msg.get("result"))
        finally:
            if _brain_proc is not None and _brain_proc.poll() is None:
                _brain_proc.terminate()


    if __name__ == "__main__":
        asyncio.run(main())
    """#
}
