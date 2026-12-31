import AppKit
import Foundation
import Type4UPluginCore

/// Canonical IDs for Type4U's builtin plugins (dogfooding all 5 extension slots
/// on top of the exact same `PluginManifest` and permission model as external plugins).
enum BuiltinPluginIDs {
    static let voiceprint = "com.type4u.builtin.voiceprint"
    static let hotwordMemory = "com.type4u.builtin.hotword-memory"
    static let semanticRevise = "com.type4u.builtin.semantic-revise"
    static let autoMode = "com.type4u.builtin.auto-mode"
    static let scratchpad = "com.type4u.builtin.scratchpad"
    static let macActions = "com.type4u.builtin.mac-actions"
    static let skydiveDesktop = "com.type4u.builtin.skydive-desktop"
    static let voiceMBTI = "com.type4u.builtin.voice-mbti"
    static let scenePresets = "com.type4u.builtin.scene-presets"
}

/// Unified runtime descriptor for both builtin (in-process) and external (out-of-process) plugins.
struct RegisteredPlugin: Identifiable, Equatable {
    let manifest: PluginManifest
    var isEnabled: Bool
    var health: PluginHealthState
    let directoryURL: URL?

    var id: String { manifest.id }

    var localizedName: String {
        if AppLanguage.current == .zh, let zh = manifest.localizedNameZH, !zh.isEmpty {
            return zh
        }
        return manifest.name
    }

    var localizedSummary: String {
        if AppLanguage.current == .zh, let zh = manifest.localizedSummaryZH, !zh.isEmpty {
            return zh
        }
        return manifest.summary
    }
}

/// Central microkernel Plugin Host coordinating builtin capabilities and external
/// out-of-process plugins through one manifest, permission, and lifecycle registry.
@MainActor
@Observable
final class PluginHost {
    static let shared = PluginHost()
    static let disabledPluginIDsKey = "tf_disabledPluginIDs"

    private(set) var plugins: [RegisteredPlugin] = []
    private var externalProcesses: [String: ExternalPluginProcess] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        reloadAll()
    }

    func reloadAll() {
        let disabledSet = disabledIDSet()
        var list: [RegisteredPlugin] = Self.builtinManifests.map { manifest in
            let enabled = resolveInitialEnabled(for: manifest.id, disabledSet: disabledSet)
            return RegisteredPlugin(
                manifest: manifest,
                isEnabled: enabled,
                health: enabled ? .ready : .disabled,
                directoryURL: nil
            )
        }

        let installedExternal = PluginInstallManager.scanInstalled()
        for item in installedExternal {
            let enabled = !disabledSet.contains(item.manifest.id)
            list.append(
                RegisteredPlugin(
                    manifest: item.manifest,
                    isEnabled: enabled,
                    health: enabled ? .idle : .disabled,
                    directoryURL: item.directoryURL
                )
            )
        }

        plugins = list
    }

    var builtinPlugins: [RegisteredPlugin] {
        plugins.filter { !$0.manifest.runtime.isExternal }
    }

    var externalPlugins: [RegisteredPlugin] {
        plugins.filter { $0.manifest.runtime.isExternal }
    }

    var enabledCount: Int {
        plugins.filter(\.isEnabled).count
    }

    func plugin(id: String) -> RegisteredPlugin? {
        plugins.first(where: { $0.id == id })
    }

    func isEnabled(_ pluginID: String) -> Bool {
        plugin(id: pluginID)?.isEnabled ?? false
    }

    func setEnabled(_ enabled: Bool, for pluginID: String) {
        guard let idx = plugins.firstIndex(where: { $0.id == pluginID }) else { return }
        plugins[idx].isEnabled = enabled
        plugins[idx].health = enabled ? .ready : .disabled

        // Keep builtin plugin toggles in two-way sync with their underlying feature settings.
        switch pluginID {
        case BuiltinPluginIDs.voiceprint:
            defaults.set(enabled, forKey: VoiceprintSettings.enabledKey)
        case BuiltinPluginIDs.hotwordMemory:
            defaults.set(enabled, forKey: HotwordMemorySettings.enabledKey)
        case BuiltinPluginIDs.semanticRevise:
            var settings = ReviseSettingsStore.shared.load()
            settings.enabled = enabled
            _ = try? ReviseSettingsStore.shared.save(settings)
        case BuiltinPluginIDs.autoMode:
            defaults.set(enabled, forKey: AppAutoModeSettings.enabledKey)
        case BuiltinPluginIDs.scratchpad:
            defaults.set(enabled, forKey: VoiceScratchpadSettings.enabledKey)
        case BuiltinPluginIDs.voiceMBTI:
            defaults.set(enabled, forKey: VoiceMBTISettings.enabledKey)
        case BuiltinPluginIDs.scenePresets:
            defaults.set(enabled, forKey: ScenePresetSettings.focusAutoSwitchKey)
            defaults.set(enabled, forKey: ScenePresetSettings.keyboardAutoSwitchKey)
        default:
            var disabled = disabledIDSet()
            if enabled {
                disabled.remove(pluginID)
            } else {
                disabled.insert(pluginID)
            }
            saveDisabledIDSet(disabled)
        }

        if !enabled, let proc = externalProcesses.removeValue(forKey: pluginID) {
            Task { await proc.stop() }
        }
    }

    /// Starts (or reuses) an external stdio plugin process and invokes a JSON-RPC method on it.
    func invokeExternal(
        pluginID: String,
        method: String,
        params: JSONValue? = nil,
        timeoutSeconds: Double = 10,
        extraEnvironment: [String: String] = [:]
    ) async throws -> JSONValue? {
        guard let entry = plugin(id: pluginID),
              entry.isEnabled,
              let dir = entry.directoryURL else {
            throw ExternalPluginError.processNotRunning
        }

        let proc: ExternalPluginProcess
        if let existing = externalProcesses[pluginID],
           existing.extraEnvironment == extraEnvironment {
            proc = existing
        } else {
            if let stale = externalProcesses.removeValue(forKey: pluginID) {
                await stale.stop()
            }
            let created = ExternalPluginProcess(
                manifest: entry.manifest,
                pluginDirectory: dir,
                extraEnvironment: extraEnvironment,
                capabilityHandler: { [weak self] manifest, req in
                    guard let self else {
                        return PluginRPCResponse(id: req.id ?? "", error: .methodNotFound)
                    }
                    return await self.dispatchHostCapability(from: manifest, request: req)
                }
            )
            externalProcesses[pluginID] = created
            proc = created
        }

        do {
            try await proc.start()
            updateHealth(.running, for: pluginID)
            let result = try await proc.call(method: method, params: params, timeoutSeconds: timeoutSeconds)
            updateHealth(.ready, for: pluginID)
            return result
        } catch {
            updateHealth(.error(error.localizedDescription), for: pluginID)
            throw error
        }
    }

    func installExternalFromDirectory(_ sourceURL: URL) throws {
        _ = try PluginInstallManager.installFromDirectory(sourceURL)
        reloadAll()
    }

    func uninstallExternal(pluginID: String) throws {
        if let proc = externalProcesses.removeValue(forKey: pluginID) {
            Task { await proc.stop() }
        }
        try PluginInstallManager.uninstall(pluginID: pluginID)
        reloadAll()
    }

    func stopAllExternalProcesses() {
        let running = externalProcesses.values
        externalProcesses.removeAll()
        for proc in running {
            Task { await proc.stop() }
        }
    }

    /// Permission-checked Host Kernel capability router for external plugins.
    func dispatchHostCapability(
        from manifest: PluginManifest,
        request: PluginRPCRequest
    ) async -> PluginRPCResponse {
        let id = request.id ?? ""
        let enabled = isEnabled(manifest.id)

        func require(_ permission: PluginPermission) -> PluginRPCResponse? {
            switch PluginCapabilityAuthorizer.authorize(manifest: manifest, isEnabled: enabled, required: permission) {
            case .success:
                return nil
            case .failure(let err):
                return PluginRPCResponse(
                    id: id,
                    error: PluginRPCError(code: -32001, message: "Unauthorized: \(err)")
                )
            }
        }

        switch request.method {
        case "host.ax.snapshot":
            if let denied = require(.accessibilityRead) { return denied }
            guard let snap = HostAXInspector.captureFrontmostSnapshot() else {
                return PluginRPCResponse(id: id, result: .null)
            }
            let format = request.params?.objectValue?["format"]?.stringValue ?? "text"
            if format == "json" {
                let elementsJSON: [JSONValue] = snap.elements.map { el in
                    .object([
                        "ref": .string(el.ref),
                        "role": .string(el.role),
                        "title": .string(el.title),
                        "x": .double(el.frame.x),
                        "y": .double(el.frame.y),
                        "width": .double(el.frame.width),
                        "height": .double(el.frame.height),
                        "isEnabled": .bool(el.isEnabled),
                        "isFocused": .bool(el.isFocused),
                        "isSecure": .bool(el.isSecure),
                    ])
                }
                var payload: [String: JSONValue] = [
                    "appName": .string(snap.appName),
                    "bundleIdentifier": .string(snap.bundleIdentifier),
                    "windowTitle": .string(snap.windowTitle),
                    "summary": .string(snap.compactPromptSummary()),
                    "elements": .array(elementsJSON),
                ]
                if let wf = snap.windowFrame {
                    payload["windowFrame"] = .object([
                        "x": .double(wf.x),
                        "y": .double(wf.y),
                        "width": .double(wf.width),
                        "height": .double(wf.height),
                    ])
                }
                return PluginRPCResponse(id: id, result: .object(payload))
            }
            return PluginRPCResponse(id: id, result: .string(snap.compactPromptSummary()))

        case "host.screen.capture":
            if let denied = require(.screenCapture) { return denied }
            guard let shot = HostScreenCaptureProvider.capture() else {
                return PluginRPCResponse(
                    id: id,
                    error: PluginRPCError(code: -32010, message: "Screen capture unavailable or permission not granted")
                )
            }
            return PluginRPCResponse(
                id: id,
                result: .object([
                    "base64JPEG": .string(shot.base64JPEG),
                    "pixelWidth": .int(Int64(shot.pixelWidth)),
                    "pixelHeight": .int(Int64(shot.pixelHeight)),
                    "x": .double(shot.frame.x),
                    "y": .double(shot.frame.y),
                    "width": .double(shot.frame.width),
                    "height": .double(shot.frame.height),
                ])
            )

        case "host.overlay.clear":
            if let denied = require(.overlayDraw) { return denied }
            DesktopOverlayController.shared.clear()
            return PluginRPCResponse(id: id, result: .bool(true))

        case "host.overlay.show":
            if let denied = require(.overlayDraw) { return denied }
            let obj = request.params?.objectValue ?? [:]
            let banner = obj["banner"]?.stringValue
            let label = obj["label"]?.stringValue
            let kind = obj["kind"]?.stringValue.flatMap(OverlayAnnotationKind.init(rawValue:)) ?? .highlightRect
            let stepNumber = obj["stepNumber"]?.intValue
            let mode = obj["mode"]?.stringValue.flatMap(SkydiveExecutionMode.init(rawValue:)) ?? .guide
            let ttlSeconds = obj["ttlSeconds"]?.doubleValue ?? 6.0
            var annotations: [OverlayAnnotation] = []
            if kind == .arrow,
               let x1 = obj["x"]?.doubleValue, let y1 = obj["y"]?.doubleValue,
               let x2 = obj["toX"]?.doubleValue, let y2 = obj["toY"]?.doubleValue {
                annotations.append(
                    OverlayAnnotation(
                        kind: .arrow,
                        rect: ScreenRect(x: x1, y: y1, width: 1, height: 1),
                        endPoint: ScreenPoint(x: x2, y: y2),
                        label: label,
                        stepNumber: stepNumber
                    )
                )
            } else if kind == .circle,
                      let cx = obj["x"]?.doubleValue, let cy = obj["y"]?.doubleValue {
                let r = max(12, obj["radius"]?.doubleValue ?? 24)
                annotations.append(
                    OverlayAnnotation(
                        kind: .circle,
                        rect: ScreenRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2),
                        label: label,
                        stepNumber: stepNumber
                    )
                )
            } else if let x = obj["x"]?.doubleValue,
                      let y = obj["y"]?.doubleValue {
                let w = obj["width"]?.doubleValue ?? 28
                let h = obj["height"]?.doubleValue ?? 28
                annotations.append(
                    OverlayAnnotation(
                        kind: kind,
                        rect: ScreenRect(x: x, y: y, width: w, height: h),
                        label: label,
                        stepNumber: stepNumber
                    )
                )
            }
            DesktopOverlayController.shared.show(
                annotations: annotations,
                statusBanner: banner,
                mode: mode,
                autoDismissAfter: .seconds(max(1, ttlSeconds))
            )
            return PluginRPCResponse(id: id, result: .bool(true))

        case "host.input.actuate":
            if let denied = require(.inputActuate) { return denied }
            guard let obj = request.params?.objectValue,
                  let kindRaw = obj["kind"]?.stringValue,
                  let kind = InputActionKind(rawValue: kindRaw) else {
                return PluginRPCResponse(id: id, error: .invalidParams)
            }
            let elementRef = obj["elementRef"]?.stringValue
            let action = InputActionRequest(
                kind: kind,
                elementRef: elementRef,
                x: obj["x"]?.doubleValue,
                y: obj["y"]?.doubleValue,
                deltaY: obj["deltaY"]?.intValue,
                text: obj["text"]?.stringValue,
                key: obj["key"]?.stringValue,
                modifiers: obj["modifiers"]?.arrayValue?.compactMap(\.stringValue),
                targetLabel: obj["targetLabel"]?.stringValue,
                backgroundOnly: obj["backgroundOnly"]?.boolValue ?? false
            )
            let resolvedElement = elementRef.flatMap { HostAXInspector.cachedElementNode(forRef: $0) }
            let verdict = HostInputActuator.shared.execute(action, resolvedElement: resolvedElement, requireConfirmation: true)
            switch verdict {
            case .allowed:
                return PluginRPCResponse(id: id, result: .string("allowed"))
            case .blockedSensitive(let reason), .requiresConfirmation(let reason):
                return PluginRPCResponse(id: id, error: PluginRPCError(code: -32002, message: reason))
            case .emergencyStopped:
                return PluginRPCResponse(id: id, error: PluginRPCError(code: -32003, message: "Emergency stop active"))
            }

        case "host.llm.complete":
            if let denied = require(.llmProxy) { return denied }
            let obj = request.params?.objectValue ?? [:]
            let system = obj["system"]?.stringValue ?? "You are a helpful assistant."
            let user = obj["user"]?.stringValue ?? ""
            do {
                let text = try await HostLLMProxy.shared.complete(systemPrompt: system, userText: user)
                return PluginRPCResponse(id: id, result: .string(text))
            } catch {
                return PluginRPCResponse(id: id, error: PluginRPCError(code: -32020, message: error.localizedDescription))
            }

        default:
            return PluginRPCResponse(id: id, error: .methodNotFound)
        }
    }

    private func updateHealth(_ health: PluginHealthState, for pluginID: String) {
        if let idx = plugins.firstIndex(where: { $0.id == pluginID }) {
            plugins[idx].health = health
        }
    }

    private func resolveInitialEnabled(for pluginID: String, disabledSet: Set<String>) -> Bool {
        switch pluginID {
        case BuiltinPluginIDs.voiceprint:
            return VoiceprintSettings.isEnabled(defaults)
        case BuiltinPluginIDs.hotwordMemory:
            return HotwordMemorySettings.isEnabled(defaults: defaults)
        case BuiltinPluginIDs.semanticRevise:
            return ReviseSettingsStore.shared.load().enabled
        case BuiltinPluginIDs.autoMode:
            return AppAutoModeSettings.isEnabled(defaults)
        case BuiltinPluginIDs.scratchpad:
            return VoiceScratchpadSettings.isEnabled(defaults)
        case BuiltinPluginIDs.voiceMBTI:
            return VoiceMBTISettings.isEnabled(defaults)
        case BuiltinPluginIDs.scenePresets:
            return ScenePresetSettings.isFocusAutoSwitchEnabled(defaults) || ScenePresetSettings.isKeyboardAutoSwitchEnabled(defaults)
        default:
            return !disabledSet.contains(pluginID)
        }
    }

    private func disabledIDSet() -> Set<String> {
        let arr = defaults.stringArray(forKey: Self.disabledPluginIDsKey) ?? []
        return Set(arr)
    }

    private func saveDisabledIDSet(_ set: Set<String>) {
        defaults.set(Array(set).sorted(), forKey: Self.disabledPluginIDsKey)
    }

    // MARK: - Builtin Plugin Manifests (Dogfooding All 5 Slots)

    static let builtinManifests: [PluginManifest] = [
        PluginManifest(
            id: BuiltinPluginIDs.skydiveDesktop,
            name: "Skydive Desktop Agent",
            localizedNameZH: "Skydive 桌面看屏引导与操控",
            version: "1.0.0",
            summary: "AX + screen perception, click-through desktop highlight guides, guarded autonomous execution, Esc/mouse kill-switch, and live voice steering.",
            localizedSummaryZH: "基于内核 6 组原语的桌面操控与屏幕指路插件：支持只画框指路（Guide）与受护栏保护的实操（Act）、Esc/移鼠硬急停与语音中途转向。",
            iconSymbol: "cursorarrow.rays",
            slots: [.agent],
            permissions: [.voiceEvents, .accessibilityRead, .screenCapture, .overlayDraw, .inputActuate, .llmProxy],
            runtime: .builtin
        ),
        PluginManifest(
            id: BuiltinPluginIDs.voiceprint,
            name: "Bypass Voiceprint Gate",
            localizedNameZH: "零延迟旁路声纹过滤",
            version: "1.0.0",
            summary: "Streams PCM to ASR with 0ms lag while verifying speaker identity in parallel via CAM++ or cloud endpoint.",
            localizedSummaryZH: "说话时 0ms 直通 ASR，停录并行完成整段声纹比对，支持本地 CAM++ 与云端回退。",
            iconSymbol: "person.wave.2.fill",
            slots: [.audioGate],
            permissions: [.audioRead, .storage],
            runtime: .builtin
        ),
        PluginManifest(
            id: BuiltinPluginIDs.semanticRevise,
            name: "Inline Semantic Revision",
            localizedNameZH: "单次 LLM 语义改口",
            version: "1.0.0",
            summary: "Detects spoken corrections inside the same IntelliSense LLM call with terminal-safe minimal Backspace patching.",
            localizedSummaryZH: "在同一次智能感知调用中识别改口与撤销，终端自动走最小退格替换且绝不触发 Cmd+A。",
            iconSymbol: "arrow.triangle.2.circlepath",
            slots: [.pipeline],
            permissions: [.voiceEvents, .accessibilityRead, .inputActuate, .llmProxy],
            runtime: .builtin
        ),
        PluginManifest(
            id: BuiltinPluginIDs.hotwordMemory,
            name: "Forgetting-Curve Hotword Memory",
            localizedNameZH: "遗忘曲线热词记忆",
            version: "1.0.0",
            summary: "Tracks per-app and global correction weights with exponential half-life decay and user-confirmed promotion.",
            localizedSummaryZH: "按半衰期动态衰减并分层记录高频专有名词，达到阈值后提示一键晋升正式热词。",
            iconSymbol: "brain.head.profile",
            slots: [.pipeline],
            permissions: [.voiceEvents, .llmProxy, .storage],
            runtime: .builtin
        ),
        PluginManifest(
            id: BuiltinPluginIDs.autoMode,
            name: "Auto-Mode by App",
            localizedNameZH: "按前台应用自动切模式",
            version: "1.0.0",
            summary: "Keeps a single dictation hotkey and switches processing modes automatically based on the active macOS app.",
            localizedSummaryZH: "始终只按同一个录音键，按终端、聊天、邮件等前台应用自动套用对应处理模式。",
            iconSymbol: "app.badge.checkmark",
            slots: [.pipeline],
            permissions: [.accessibilityRead, .storage],
            runtime: .builtin
        ),
        PluginManifest(
            id: BuiltinPluginIDs.scratchpad,
            name: "Voice Scratchpad Inbox",
            localizedNameZH: "无输入框语音速记箱",
            version: "1.0.0",
            summary: "Captures spoken thoughts into Home's Scratchpad whenever no editable text field is focused.",
            localizedSummaryZH: "光标不在输入框时自动将灵感收入首页速记箱，避免下次复制冲掉剪贴板。",
            iconSymbol: "tray.full.fill",
            slots: [.destination],
            permissions: [.voiceEvents, .storage],
            runtime: .builtin
        ),
        PluginManifest(
            id: BuiltinPluginIDs.macActions,
            name: "Native Mac Actions",
            localizedNameZH: "原生 macOS 语音系统控制",
            version: "1.0.0",
            summary: "18 built-in voice commands for launching apps, volume, brightness, dark mode, reminders, and screenshots.",
            localizedSummaryZH: "18 项原生语音操作：打开应用、调音量亮度、深色模式、提醒事项与快捷截图。",
            iconSymbol: "macwindow.badge.plus",
            slots: [.agent],
            permissions: [.voiceEvents, .inputActuate, .llmProxy],
            runtime: .builtin
        ),
        PluginManifest(
            id: BuiltinPluginIDs.voiceMBTI,
            name: "Voice MBTI Habit Persona",
            localizedNameZH: "MBTI 输入性格与动态 Prompt 画像",
            version: "1.0.0",
            summary: "Infers a 4-axis MBTI communication persona from your dictation habits, active hours, zero-permission environment context, and config switches to continuously personalize LLM prompts.",
            localizedSummaryZH: "根据口述表达、活跃时段、情境环境与切配置习惯动态生成专属 MBTI 表达画像，融入动态提示词让润色与交互越用越懂你。",
            iconSymbol: "person.crop.circle.badge.sparkles",
            slots: [.pipeline],
            permissions: [.voiceEvents, .storage],
            runtime: .builtin
        ),
        PluginManifest(
            id: BuiltinPluginIDs.scenePresets,
            name: "macOS Focus & Synced Scene Presets",
            localizedNameZH: "系统专注模式与多 Mac 场景预设",
            version: "1.0.0",
            summary: "Follows native macOS Focus Modes (Work, Personal, Home Work, Sleep) and Apple Focus Filters to switch your habits automatically, with optional keyboard fallback and per-Mac active presets.",
            localizedSummaryZH: "直接对接 macOS 原生「专注模式」（工作 / 个人 / 睡眠 / 自定义如家里工作）与官方 Focus Filter 自动切换习惯预设，跨 Mac 同步预设库且每台电脑独立保留激活项，并支持物理键盘兜底。",
            iconSymbol: "moon.circle.fill",
            slots: [.pipeline],
            permissions: [.storage],
            runtime: .builtin
        ),
    ]
}
