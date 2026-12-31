import AppKit
import Foundation
import Type4UPluginCore

/// Selects which desktop planning brain powers Skydive sessions.
enum SkydiveEngineBackend: String, CaseIterable, Identifiable, Sendable {
    /// Zero-install pure Swift engine built into Type4U (instant local commands,
    /// streaming line-by-line DSL, Background AX-only mode, ink annotations & AX diff proof).
    case native
    /// Delegates planning to the optional out-of-process `com.type4u.plugin.freefall-bridge`
    /// plugin connected to an existing or isolated `freefall-brain` WebSocket server.
    case freefallBridge = "freefall_bridge"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .native:         return L("Type4U 原生引擎（零安装）", "Type4U Native (Zero-Install)")
        case .freefallBridge: return L("Freefall Brain 外部插件", "Freefall Brain (Plugin)")
        }
    }
}

/// UserDefaults settings for the built-in Skydive Desktop plugin.
enum SkydiveSettings {
    static let defaultModeKey = "tf_skydiveDefaultMode"
    static let requireConfirmKey = "tf_skydiveRequireConfirm"
    static let alwaysUseVisionKey = "tf_skydiveAlwaysUseVision"
    static let llmProviderKey = "tf_skydiveLLMProvider"
    static let llmModelKey = "tf_skydiveLLMModel"
    static let backendKey = "tf_skydiveBackend"
    static let freefallBrainURLKey = "tf_freefallBrainURL"

    static let defaultFreefallBrainURL = "ws://127.0.0.1:8765/v1/session"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            defaultModeKey: SkydiveExecutionMode.guide.rawValue,
            requireConfirmKey: true,
            alwaysUseVisionKey: false,
            llmProviderKey: "",
            llmModelKey: "",
            backendKey: SkydiveEngineBackend.native.rawValue,
            freefallBrainURLKey: defaultFreefallBrainURL,
        ])
    }

    static func defaultMode(_ defaults: UserDefaults = .standard) -> SkydiveExecutionMode {
        let raw = defaults.string(forKey: defaultModeKey) ?? SkydiveExecutionMode.guide.rawValue
        return SkydiveExecutionMode(rawValue: raw) ?? .guide
    }

    static func requireConfirmation(_ defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: requireConfirmKey) == nil { return true }
        return defaults.bool(forKey: requireConfirmKey)
    }

    static func alwaysUseVision(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: alwaysUseVisionKey)
    }

    static func llmProvider(_ defaults: UserDefaults = .standard) -> String {
        (defaults.string(forKey: llmProviderKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func llmModel(_ defaults: UserDefaults = .standard) -> String {
        (defaults.string(forKey: llmModelKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func backend(_ defaults: UserDefaults = .standard) -> SkydiveEngineBackend {
        let raw = defaults.string(forKey: backendKey) ?? SkydiveEngineBackend.native.rawValue
        return SkydiveEngineBackend(rawValue: raw) ?? .native
    }

    static func freefallBrainURL(_ defaults: UserDefaults = .standard) -> String {
        let raw = (defaults.string(forKey: freefallBrainURLKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? defaultFreefallBrainURL : raw
    }
}

/// One step entry recorded during a Skydive desktop Guide/Background/Act/Dry-Run session.
struct SkydiveSessionStep: Identifiable, Equatable {
    let id = UUID()
    let stepIndex: Int
    let status: SkydivePlanDecision.Status
    let message: String
    let timestamp: Date = Date()
}

/// Pending high-risk action awaiting explicit user or voice approval.
struct SkydivePendingConfirmation: Equatable {
    let reason: String
    let action: InputActionRequest
    let resolvedElement: AXElementNode?
}

/// Builtin Skydive-grade Desktop Guide & Control plugin running strictly on top
/// of Type4U's 6 Host Kernel Primitives (`voice.*`, `ax.*`, `screen.*`,
/// `overlay.*`, `input.*`, `llm.*`).
///
/// Combines Freefall's highest-impact speed & safety patterns natively in pure Swift:
/// - **Instant commands (< 1 ms, zero LLM)**: scroll, tabs, zoom, pointer clicks, hotkeys, repeat.
/// - **Line-by-line streaming DSL**: executes each command as soon as its newline arrives.
/// - **4 execution modes**: Guide (ink-only), Background (AX-only, zero mouse hijack), Act (Drive), Dry-run.
/// - **Closed-loop AX diff verification**: compares before/after AX trees after every step.
/// - **Optional Freefall Brain bridge**: seamlessly delegates to `com.type4u.plugin.freefall-bridge` when selected.
@MainActor
@Observable
final class SkydiveDesktopPlugin {
    static let shared = SkydiveDesktopPlugin()

    private(set) var isRunning = false
    private(set) var activeMode: SkydiveExecutionMode = .guide
    private(set) var currentGoal: String = ""
    private(set) var steps: [SkydiveSessionStep] = []
    private(set) var pendingConfirmation: SkydivePendingConfirmation? = nil
    private(set) var lastSummary: String = ""

    private var runTask: Task<Void, Never>?
    private var steerQueue: [String] = []
    private var confirmationContinuation: CheckedContinuation<Bool, Never>?
    private var lastScrollDelta: Int? = nil

    private init() {}

    /// Launches a Skydive session in `.guide` (ink-only), `.background` (AX-only, zero cursor hijack),
    /// `.act` (Drive), or `.dryRun` (preview-only).
    func start(goal: String, mode: SkydiveExecutionMode? = nil, maxSteps: Int = 6) {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard PluginHost.shared.isEnabled(BuiltinPluginIDs.skydiveDesktop) else {
            lastSummary = L("Skydive 桌面插件当前已停用，请先在插件中心开启。", "Skydive Desktop plugin is disabled. Enable it in Plugins first.")
            return
        }

        stop(clearOverlay: true)
        let chosenMode = mode ?? SkydiveSettings.defaultMode()
        activeMode = chosenMode
        currentGoal = trimmed
        steps = []
        steerQueue = []
        pendingConfirmation = nil
        isRunning = true

        HostInputActuator.shared.armKillSwitch { [weak self] in
            self?.handleEmergencyStop()
        }

        // 0. Zero-LLM Instant Command fast-path (< 1 ms, skips model completely).
        if let instant = InstantDesktopCommandMatcher.match(trimmed, lastScrollDelta: lastScrollDelta) {
            runTask = Task { @MainActor [weak self] in
                await self?.runInstantCommand(instant, mode: chosenMode)
            }
            return
        }

        lastSummary = Self.initialStatusBanner(for: chosenMode)
        // Optional external Freefall Brain bridge delegation when selected & ready.
        if SkydiveSettings.backend() == .freefallBridge,
           FreefallBridgeManager.shared.canHandleSession {
            runTask = Task { @MainActor [weak self] in
                await self?.runViaFreefallBridge(goal: trimmed, mode: chosenMode)
            }
            return
        }

        runTask = Task { @MainActor [weak self] in
            await self?.runLoop(goal: trimmed, mode: chosenMode, maxSteps: maxSteps)
        }
    }

    func stop(clearOverlay: Bool = true) {
        runTask?.cancel()
        runTask = nil
        isRunning = false
        resolveConfirmation(approved: false)
        HostInputActuator.shared.disarmKillSwitch()
        if clearOverlay {
            DesktopOverlayController.shared.clear()
        }
        DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)
    }

    /// Receives live voice steering while a Skydive session is active.
    /// Returns `true` when the utterance was consumed by the running desktop session.
    @discardableResult
    func handleVoiceUtterance(_ text: String) -> Bool {
        guard isRunning else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()

        // Spoken abort phrases immediately halt actuation and clear overlays.
        let abortTokens = ["停止", "停下", "别动", "取消", "退出", "stop", "abort", "cancel"]
        if abortTokens.contains(where: { lower == $0 || lower.hasPrefix($0) }) {
            if pendingConfirmation != nil {
                resolveConfirmation(approved: false)
            }
            lastSummary = L("已按语音指令立即停止。", "Stopped by voice command.")
            stop(clearOverlay: true)
            return true
        }

        // If waiting on a destructive confirmation gate, recognize spoken confirm/deny.
        if pendingConfirmation != nil {
            let approveTokens = ["确认", "继续", "同意", "执行", "confirm", "yes", "proceed", "ok"]
            if approveTokens.contains(where: { lower.contains($0) }) {
                resolveConfirmation(approved: true)
                return true
            }
            resolveConfirmation(approved: false)
            return true
        }

        // Otherwise inject as mid-flight live steering into the next loop step.
        steerQueue.append(trimmed)
        lastSummary = L("已收到语音转向：\(trimmed)", "Live steering received: \(trimmed)")
        DebugFileLogger.log("skydive: live steer queued chars=\(trimmed.count)")
        return true
    }

    func resolveConfirmation(approved: Bool) {
        pendingConfirmation = nil
        if let cont = confirmationContinuation {
            confirmationContinuation = nil
            cont.resume(returning: approved)
        }
    }

    private func handleEmergencyStop() {
        lastSummary = L("内核硬急停已触发（Esc 或鼠标接管），任务已终止。", "Kernel emergency stop triggered (Esc or mouse takeover).")
        steps.append(SkydiveSessionStep(stepIndex: steps.count + 1, status: .blocked, message: lastSummary))
        stop(clearOverlay: true)
    }

    // MARK: - 0. Instant Local Command Path (< 1 ms, Zero LLM)

    private func runInstantCommand(
        _ match: InstantDesktopCommandMatcher.MatchResult,
        mode: SkydiveExecutionMode
    ) async {
        defer {
            isRunning = false
            HostInputActuator.shared.disarmKillSwitch()
            DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)
        }

        if match.isRepeatableScroll, let delta = match.action.deltaY {
            lastScrollDelta = delta
        }

        // Guide and Dry-run modes never execute input actions — show a crisp preview banner instead.
        if mode == .guide || mode == .dryRun {
            let msg = L("直达指令预演（\(mode.rawValue) 未执行）：\(match.summary)", "Instant preview (\(mode.rawValue), not executed): \(match.summary)")
            steps.append(SkydiveSessionStep(stepIndex: 1, status: .guide, message: msg))
            lastSummary = msg
            DesktopOverlayController.shared.show(annotations: [], statusBanner: msg, mode: mode, autoDismissAfter: .seconds(3))
            return
        }

        let effectiveAction = InputActionRequest(
            kind: match.action.kind,
            elementRef: match.action.elementRef,
            x: match.action.x,
            y: match.action.y,
            deltaY: match.action.deltaY,
            text: match.action.text,
            key: match.action.key,
            modifiers: match.action.modifiers,
            targetLabel: match.action.targetLabel,
            backgroundOnly: mode == .background
        )

        let verdict = await executeWithConfirmation(action: effectiveAction, resolvedElement: nil)
        switch verdict {
        case .allowed:
            let msg = L("毫秒直达：\(match.summary)", "Instant: \(match.summary)")
            steps.append(SkydiveSessionStep(stepIndex: 1, status: .done, message: msg))
            lastSummary = msg
            DesktopOverlayController.shared.show(annotations: [], statusBanner: msg, mode: mode, autoDismissAfter: .seconds(2))
        case .blockedSensitive(let reason):
            let msg = L("内核安全护栏已拦截：\(reason)", "Blocked by kernel safety policy: \(reason)")
            steps.append(SkydiveSessionStep(stepIndex: 1, status: .blocked, message: msg))
            lastSummary = msg
            DesktopOverlayController.shared.clear()
        case .emergencyStopped, .requiresConfirmation:
            DesktopOverlayController.shared.clear()
        }
    }

    // MARK: - 1. External Freefall Brain Bridge Path

    private func runViaFreefallBridge(goal: String, mode: SkydiveExecutionMode) async {
        defer {
            isRunning = false
            HostInputActuator.shared.disarmKillSwitch()
            DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)
        }
        DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)
        lastSummary = L("Freefall Brain 正在规划：\(goal)", "Freefall Brain planning: \(goal)")
        DesktopOverlayController.shared.show(annotations: [], statusBanner: lastSummary, mode: mode)

        do {
            let summary = try await FreefallBridgeManager.shared.runTask(goal: goal, mode: mode)
            steps.append(SkydiveSessionStep(stepIndex: 1, status: .done, message: summary))
            lastSummary = summary
            DesktopOverlayController.shared.show(
                annotations: DesktopOverlayController.shared.state.annotations,
                statusBanner: summary,
                mode: mode,
                autoDismissAfter: .seconds(5)
            )
        } catch {
            DebugFileLogger.log("freefall-bridge: failed (\(error.localizedDescription)), falling back to native Skydive")
            lastSummary = L("Freefall Brain 暂不可用，已自动回退 Type4U 原生引擎…", "Freefall Brain unavailable, falling back to Type4U Native…")
            await runLoop(goal: goal, mode: mode, maxSteps: 6)
        }
    }

    // MARK: - 2. Native Streaming DSL + Vision + AX-Diff Loop

    private func runLoop(goal: String, mode: SkydiveExecutionMode, maxSteps: Int) async {
        defer {
            isRunning = false
            HostInputActuator.shared.disarmKillSwitch()
            DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)
        }

        DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)
        let effectiveMax = (mode == .guide || mode == .dryRun) ? 1 : max(1, min(maxSteps, 10))
        var activeGoal = goal
        var historyLines: [String] = []
        var lastStepMissedTarget = false

        for stepIdx in 1...effectiveMax {
            guard !Task.isCancelled, !HostInputActuator.shared.isEmergencyStopped else { return }

            // Fold any mid-flight voice steering instructions before observing the next state.
            if !steerQueue.isEmpty {
                let steers = steerQueue.joined(separator: "；")
                steerQueue.removeAll()
                activeGoal += "\n[Live user steering]: \(steers)"
                historyLines.append("User steered: \(steers)")
            }

            // 1. OBSERVE: AX tree first (fast, <15 ms); attach screenshot only when sparse/needed/always-on.
            guard let snapshot = HostAXInspector.captureFrontmostSnapshot() else {
                let msg = L("未获得辅助功能权限或无前台窗口，无法感知桌面。", "Accessibility permission or frontmost window unavailable.")
                steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .blocked, message: msg))
                lastSummary = msg
                DesktopOverlayController.shared.clear()
                return
            }

            let wantsVision = (snapshot.elements.count < 12)
                || SkydiveSettings.alwaysUseVision()
                || lastStepMissedTarget
            let screenshot: ScreenCaptureResult? = (wantsVision && HostScreenCaptureProvider.hasScreenRecordingPermission)
                ? HostScreenCaptureProvider.capture(request: ScreenCaptureRequest(target: .frontmostWindow, maxDimension: 1280, jpegQuality: 0.72))
                : nil

            var frameAnnotations: [OverlayAnnotation] = []
            if let winFrame = snapshot.windowFrame ?? screenshot?.frame {
                frameAnnotations.append(OverlayAnnotation(kind: .windowBorder, rect: winFrame))
            }
            let bannerText = Self.stepBanner(mode: mode, stepIdx: stepIdx, hasVision: screenshot != nil)
            DesktopOverlayController.shared.show(annotations: frameAnnotations, statusBanner: bannerText, mode: mode)
            DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)

            // 2. PLAN & STREAM-EXECUTE line by line!
            let systemPrompt = Self.plannerSystemPrompt(mode: mode, hasScreenshot: screenshot != nil)
            var userPayload = """
            Goal: \(activeGoal)
            Mode: \(mode.rawValue)
            Step: \(stepIdx) / \(effectiveMax)

            Active Window AX Tree:
            \(snapshot.compactPromptSummary())
            """
            if let sc = screenshot {
                userPayload += "\n\nAttached Window Screenshot: \(sc.pixelWidth)x\(sc.pixelHeight) px covering frame x=\(Int(sc.frame.x)) y=\(Int(sc.frame.y)) w=\(Int(sc.frame.width)) h=\(Int(sc.frame.height)). You may use either pixel coordinates inside that window frame, AX refs (`e1`..`eN`), or legacy JSON `visual_box`."
            }
            if !historyLines.isEmpty {
                userPayload += "\n\nPrevious Steps & AX Verification:\n" + historyLines.joined(separator: "\n")
            }

            var streamBuffer = DesktopDSLStreamBuffer()
            var overlayItems = frameAnnotations
            let captureFrame = screenshot?.frame ?? snapshot.windowFrame

            // Execute each parsed DSL command line live as SSE tokens arrive — the first
            // click or highlight runs while the model is still streaming line 2.
            let (cmdStream, cmdContinuation) = AsyncStream<DesktopCommandLine>.makeStream()
            let consumerTask = Task { @MainActor () -> (handledCount: Int, acted: Bool, stopLoop: Bool) in
                var handledCount = 0
                var executedAnyAction = false
                var shouldTerminate = false
                for await cmd in cmdStream {
                    guard !Task.isCancelled, !HostInputActuator.shared.isEmergencyStopped else { break }
                    handledCount += 1
                    let outcome = await self.applyDSLCommand(
                        cmd,
                        stepIdx: stepIdx,
                        mode: mode,
                        snapshot: snapshot,
                        captureFrame: captureFrame,
                        overlayItems: &overlayItems
                    )
                    if outcome.acted { executedAnyAction = true }
                    if outcome.stopLoop {
                        shouldTerminate = true
                        break
                    }
                }
                return (handledCount, executedAnyAction, shouldTerminate)
            }

            let rawReply: String
            do {
                rawReply = try await HostLLMProxy.shared.completeStreaming(
                    systemPrompt: systemPrompt,
                    userText: userPayload,
                    imageBase64JPEG: screenshot?.base64JPEG,
                    providerOverride: SkydiveSettings.llmProvider(),
                    modelOverride: SkydiveSettings.llmModel(),
                    onDelta: { [weak self] delta in
                        await MainActor.run {
                            guard self != nil, !Task.isCancelled, !HostInputActuator.shared.isEmergencyStopped else { return }
                            for cmd in streamBuffer.append(delta) {
                                cmdContinuation.yield(cmd)
                            }
                        }
                    }
                )
            } catch {
                cmdContinuation.finish()
                consumerTask.cancel()
                let msg = L("规划模型调用失败：\(error.localizedDescription)", "Planner LLM failed: \(error.localizedDescription)")
                steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .blocked, message: msg))
                lastSummary = msg
                DesktopOverlayController.shared.clear()
                return
            }

            for cmd in streamBuffer.finish() {
                cmdContinuation.yield(cmd)
            }
            cmdContinuation.finish()
            let streamResult = await consumerTask.value

            guard !Task.isCancelled, !HostInputActuator.shared.isEmergencyStopped else { return }

            if streamResult.handledCount > 0 {
                if streamResult.stopLoop || mode == .guide || mode == .dryRun {
                    DesktopOverlayController.shared.show(
                        annotations: overlayItems,
                        statusBanner: lastSummary,
                        mode: mode,
                        autoDismissAfter: .seconds(8)
                    )
                    return
                }

                if streamResult.acted {
                    try? await Task.sleep(for: .milliseconds(260))
                    if let afterSnap = HostAXInspector.captureFrontmostSnapshot() {
                        let diff = AXSnapshotDiff.compare(before: snapshot, after: afterSnap)
                        lastStepMissedTarget = !diff.changed
                        historyLines.append("Step \(stepIdx) verified: \(diff.summary)")
                        DebugFileLogger.log("skydive: step=\(stepIdx) ax-diff changed=\(diff.changed) summary=\(diff.summary)")
                    }
                } else {
                    lastStepMissedTarget = true
                    historyLines.append("Step \(stepIdx): no action executed")
                }
                continue
            }

            // Legacy JSON fallback for models that prefer JSON output.
            guard let plan = SkydivePlanDecision.parse(rawReply) else {
                let msg = L("模型未返回有效的桌面指令或 JSON。", "Model returned an unparseable desktop plan.")
                steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .blocked, message: msg))
                lastSummary = msg
                DesktopOverlayController.shared.clear()
                return
            }

            let targetElement = plan.targetRef.flatMap { ref in
                snapshot.elements.first(where: { $0.ref == ref })
            } ?? plan.action?.elementRef.flatMap { ref in
                snapshot.elements.first(where: { $0.ref == ref })
            }

            let visualRect = plan.resolvedScreenRect(in: screenshot?.frame ?? snapshot.windowFrame)
            let highlightBox = targetElement?.frame ?? visualRect
            lastStepMissedTarget = (highlightBox == nil)

            if let box = highlightBox {
                overlayItems.append(
                    OverlayAnnotation(kind: .highlightRect, rect: box, label: plan.message, stepNumber: stepIdx)
                )
            }

            steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: plan.status, message: plan.message))
            lastSummary = plan.message
            historyLines.append("Step \(stepIdx) [\(plan.status.rawValue)]: \(plan.message)")
            DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)

            if mode == .guide || mode == .dryRun || plan.status == .guide || plan.status == .done || plan.status == .blocked {
                DesktopOverlayController.shared.show(
                    annotations: overlayItems,
                    statusBanner: plan.message,
                    mode: mode,
                    autoDismissAfter: .seconds(8)
                )
                return
            }

            guard var action = plan.action else {
                DesktopOverlayController.shared.show(
                    annotations: overlayItems,
                    statusBanner: plan.message,
                    mode: mode,
                    autoDismissAfter: .seconds(5)
                )
                return
            }

            let resolvedX = action.x ?? (targetElement == nil ? visualRect?.centerX : nil)
            let resolvedY = action.y ?? (targetElement == nil ? visualRect?.centerY : nil)
            action = InputActionRequest(
                kind: action.kind,
                elementRef: action.elementRef,
                x: resolvedX,
                y: resolvedY,
                deltaY: action.deltaY,
                text: action.text,
                key: action.key,
                modifiers: action.modifiers,
                targetLabel: action.targetLabel,
                backgroundOnly: mode == .background || action.backgroundOnly
            )

            DesktopOverlayController.shared.show(
                annotations: overlayItems,
                statusBanner: L("Skydive 第 \(stepIdx) 步：\(plan.message)", "Skydive Step \(stepIdx): \(plan.message)"),
                mode: mode
            )

            let verdict = await executeWithConfirmation(action: action, resolvedElement: targetElement)
            switch verdict {
            case .allowed:
                try? await Task.sleep(for: .milliseconds(260))
                if let afterSnap = HostAXInspector.captureFrontmostSnapshot() {
                    let diff = AXSnapshotDiff.compare(before: snapshot, after: afterSnap)
                    lastStepMissedTarget = !diff.changed
                    historyLines.append("Step \(stepIdx) verified: \(diff.summary)")
                }
            case .blockedSensitive(let reason):
                let msg = L("内核安全护栏已拦截：\(reason)", "Blocked by kernel safety policy: \(reason)")
                steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .blocked, message: msg))
                lastSummary = msg
                DesktopOverlayController.shared.clear()
                return
            case .emergencyStopped, .requiresConfirmation:
                DesktopOverlayController.shared.clear()
                return
            }
        }

        DesktopOverlayController.shared.show(
            annotations: [],
            statusBanner: lastSummary,
            mode: mode,
            autoDismissAfter: .seconds(4)
        )
    }

    private func applyDSLCommand(
        _ cmd: DesktopCommandLine,
        stepIdx: Int,
        mode: SkydiveExecutionMode,
        snapshot: AXTreeSnapshot,
        captureFrame: ScreenRect?,
        overlayItems: inout [OverlayAnnotation]
    ) async -> (acted: Bool, stopLoop: Bool) {
        switch cmd {
        case .say(let text):
            lastSummary = text
            steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: mode == .guide ? .guide : .act, message: text))
            DesktopOverlayController.shared.show(annotations: overlayItems, statusBanner: text, mode: mode)
            DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)
            return (false, false)

        case .clearOverlay:
            overlayItems.removeAll(where: { $0.kind != .windowBorder })
            DesktopOverlayController.shared.show(annotations: overlayItems, statusBanner: lastSummary, mode: mode)
            return (false, false)

        case .point(let ref, let x, let y, let label):
            let el = ref.flatMap { r in snapshot.elements.first(where: { $0.ref == r }) }
            let box: ScreenRect?
            if let frame = el?.frame {
                box = frame
            } else if let x, let y {
                let pt = Self.resolvePoint(x: x, y: y, captureFrame: captureFrame)
                box = ScreenRect(x: pt.x - 18, y: pt.y - 18, width: 36, height: 36)
            } else {
                box = nil
            }
            if let box {
                overlayItems.append(OverlayAnnotation(kind: .highlightRect, rect: box, label: label ?? el?.title, stepNumber: stepIdx))
                if let label, !label.isEmpty { lastSummary = label }
                DesktopOverlayController.shared.show(annotations: overlayItems, statusBanner: lastSummary, mode: mode)
            }
            return (false, false)

        case .highlight(let ref, let rect, let label):
            let el = ref.flatMap { r in snapshot.elements.first(where: { $0.ref == r }) }
            let resolvedRect = el?.frame ?? rect
            if let resolvedRect {
                overlayItems.append(OverlayAnnotation(kind: .highlightRect, rect: resolvedRect, label: label ?? el?.title, stepNumber: stepIdx))
                if let label, !label.isEmpty { lastSummary = label }
                DesktopOverlayController.shared.show(annotations: overlayItems, statusBanner: lastSummary, mode: mode)
            }
            return (false, false)

        case .circle(let ref, let x, let y, let radius, let label):
            let el = ref.flatMap { r in snapshot.elements.first(where: { $0.ref == r }) }
            let center: ScreenPoint?
            if let frame = el?.frame {
                center = ScreenPoint(x: frame.centerX, y: frame.centerY)
            } else if let x, let y {
                center = Self.resolvePoint(x: x, y: y, captureFrame: captureFrame)
            } else {
                center = nil
            }
            if let center {
                let r = max(14, radius)
                overlayItems.append(
                    OverlayAnnotation(
                        kind: .circle,
                        rect: ScreenRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2),
                        label: label ?? el?.title,
                        stepNumber: stepIdx
                    )
                )
                if let label, !label.isEmpty { lastSummary = label }
                DesktopOverlayController.shared.show(annotations: overlayItems, statusBanner: lastSummary, mode: mode)
            }
            return (false, false)

        case .arrow(let from, let to, let label):
            let p1 = Self.resolvePoint(x: from.x, y: from.y, captureFrame: captureFrame)
            let p2 = Self.resolvePoint(x: to.x, y: to.y, captureFrame: captureFrame)
            overlayItems.append(
                OverlayAnnotation(
                    kind: .arrow,
                    rect: ScreenRect(x: p1.x, y: p1.y, width: 1, height: 1),
                    endPoint: p2,
                    label: label,
                    stepNumber: stepIdx
                )
            )
            if let label, !label.isEmpty { lastSummary = label }
            DesktopOverlayController.shared.show(annotations: overlayItems, statusBanner: lastSummary, mode: mode)
            return (false, false)

        case .action(let rawAction, let summary):
            let el = rawAction.elementRef.flatMap { r in snapshot.elements.first(where: { $0.ref == r }) }
            if let frame = el?.frame {
                overlayItems.append(OverlayAnnotation(kind: .highlightRect, rect: frame, label: summary, stepNumber: stepIdx))
            } else if let x = rawAction.x, let y = rawAction.y {
                let pt = Self.resolvePoint(x: x, y: y, captureFrame: captureFrame)
                overlayItems.append(
                    OverlayAnnotation(
                        kind: .circle,
                        rect: ScreenRect(x: pt.x - 16, y: pt.y - 16, width: 32, height: 32),
                        label: summary,
                        stepNumber: stepIdx
                    )
                )
            }

            // Guide and Dry-Run modes strictly refuse actuation; they only annotate what would happen.
            if mode == .guide || mode == .dryRun {
                let msg = mode == .dryRun
                    ? L("预演（未执行）：\(summary)", "Dry-run (not executed): \(summary)")
                    : summary
                lastSummary = msg
                steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .guide, message: msg))
                DesktopOverlayController.shared.show(annotations: overlayItems, statusBanner: msg, mode: mode)
                return (false, false)
            }

            let resolvedPt: ScreenPoint? = (rawAction.x != nil && rawAction.y != nil)
                ? Self.resolvePoint(x: rawAction.x!, y: rawAction.y!, captureFrame: captureFrame)
                : nil
            let action = InputActionRequest(
                kind: rawAction.kind,
                elementRef: rawAction.elementRef,
                x: resolvedPt?.x ?? rawAction.x,
                y: resolvedPt?.y ?? rawAction.y,
                deltaY: rawAction.deltaY,
                text: rawAction.text,
                key: rawAction.key,
                modifiers: rawAction.modifiers,
                targetLabel: rawAction.targetLabel,
                backgroundOnly: mode == .background || rawAction.backgroundOnly
            )

            lastSummary = summary
            steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .act, message: summary))
            DesktopOverlayController.shared.show(annotations: overlayItems, statusBanner: summary, mode: mode)
            DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)

            let verdict = await executeWithConfirmation(action: action, resolvedElement: el)
            switch verdict {
            case .allowed:
                return (true, false)
            case .blockedSensitive(let reason):
                let msg = L("内核安全护栏已拦截：\(reason)", "Blocked by kernel safety policy: \(reason)")
                steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .blocked, message: msg))
                lastSummary = msg
                return (false, true)
            case .emergencyStopped, .requiresConfirmation:
                return (false, true)
            }

        case .done(let msg):
            lastSummary = msg
            steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .done, message: msg))
            DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)
            return (false, true)

        case .blocked(let msg):
            lastSummary = msg
            steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .blocked, message: msg))
            DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)
            return (false, true)
        }
    }

    private func executeWithConfirmation(
        action: InputActionRequest,
        resolvedElement: AXElementNode?
    ) async -> InputSafetyVerdict {
        let requireConfirm = SkydiveSettings.requireConfirmation()
        var verdict = HostInputActuator.shared.execute(
            action,
            resolvedElement: resolvedElement,
            requireConfirmation: requireConfirm
        )
        if case .requiresConfirmation(let reason) = verdict {
            let approved = await requestUserConfirmation(
                SkydivePendingConfirmation(reason: reason, action: action, resolvedElement: resolvedElement)
            )
            guard approved, !Task.isCancelled, !HostInputActuator.shared.isEmergencyStopped else {
                let msg = L("高危操作已取消：\(reason)", "High-risk action cancelled: \(reason)")
                steps.append(SkydiveSessionStep(stepIndex: steps.count + 1, status: .blocked, message: msg))
                lastSummary = msg
                return .requiresConfirmation(reason: reason)
            }
            verdict = HostInputActuator.shared.execute(
                action,
                resolvedElement: resolvedElement,
                requireConfirmation: false
            )
        }
        return verdict
    }

    private func requestUserConfirmation(_ confirmation: SkydivePendingConfirmation) async -> Bool {
        pendingConfirmation = confirmation
        DesktopOverlayController.shared.show(
            annotations: DesktopOverlayController.shared.state.annotations,
            statusBanner: L("高危确认：\(confirmation.reason)（说「确认」或在灵动岛/插件页点击放行）", "Confirm: \(confirmation.reason) (say 'confirm' or allow in Island/Plugins)"),
            mode: activeMode
        )
        DynamicIslandController.shared.showOrUpdate(for: .hidden, skydive: self)
        return await withCheckedContinuation { cont in
            confirmationContinuation = cont
        }
    }

    private static func resolvePoint(x: Double, y: Double, captureFrame: ScreenRect?) -> ScreenPoint {
        // Support normalized 0..1 coordinates automatically if a model outputs fractional coordinates.
        if let cf = captureFrame, x >= 0, x <= 1, y >= 0, y <= 1 {
            return ScreenPoint(x: cf.x + x * cf.width, y: cf.y + y * cf.height)
        }
        return ScreenPoint(x: x, y: y)
    }

    private static func initialStatusBanner(for mode: SkydiveExecutionMode) -> String {
        switch mode {
        case .guide:
            return L("正在分析当前窗口并画屏指路…", "Inspecting active window to place on-screen guide…")
        case .background:
            return L("后台无抢鼠模式：正在规划 AX 动作…", "Background mode (no cursor hijack): planning AX actions…")
        case .act:
            return L("正在执行受护栏保护的桌面任务…", "Running guarded desktop workflow…")
        case .dryRun:
            return L("预演模式（仅展示不点击）：分析中…", "Dry-run preview (no clicks): analyzing…")
        }
    }

    private static func stepBanner(mode: SkydiveExecutionMode, stepIdx: Int, hasVision: Bool) -> String {
        switch mode {
        case .guide:
            return hasVision
                ? L("Skydive 视觉+AX 指路分析中…", "Skydive Guide (VLM+AX): analyzing…")
                : L("Skydive 指路中：分析界面…", "Skydive Guide: inspecting window…")
        case .background:
            return L("后台无抢鼠 第 \(stepIdx) 步：规划 AX 动作…", "Background Step \(stepIdx): planning AX action…")
        case .act:
            return hasVision
                ? L("Skydive 第 \(stepIdx) 步：视觉定位中…", "Skydive Step \(stepIdx) (VLM): planning…")
                : L("Skydive 第 \(stepIdx) 步：流式规划中…", "Skydive Step \(stepIdx): streaming plan…")
        case .dryRun:
            return L("预演模式：分析待执行步骤…", "Dry-run: planning preview…")
        }
    }

    static func plannerSystemPrompt(mode: SkydiveExecutionMode, hasScreenshot: Bool = false) -> String {
        let locale = LocaleRegionService.resolvedLocale()
        let replyLanguage = locale.englishName
        let modeGuidance: String
        switch mode {
        case .guide:
            modeGuidance = "You are in GUIDE mode. NEVER emit click/type/press commands. Use `point`, `circle`, `highlight`, `arrow`, and `say` in \(replyLanguage) to visually guide the user, then end with `done`."
        case .background:
            modeGuidance = "You are in BACKGROUND mode (no mouse hijack). Prefer AX element refs (`click e5`, `type \"...\"`) so the host actuates controls via Accessibility without moving the user's cursor. Explain concisely in \(replyLanguage)."
        case .act:
            modeGuidance = "You are in ACT (Drive) mode. Emit 1-2 concrete command lines per turn so the host executes line by line as you stream. Explain briefly in \(replyLanguage). Emit `done \"...\"` once finished or `blocked \"...\"` if unsafe/impossible."
        case .dryRun:
            modeGuidance = "You are in DRY-RUN preview mode. Emit the exact command lines you WOULD run plus `say` in \(replyLanguage); the host will only annotate them on screen without clicking."
        }
        let visionGuidance = hasScreenshot
            ? "5. A window screenshot is attached. Prefer AX refs (`e1`..`eN`) first; if a target is inside Canvas/Electron/WebView missing from AX, use normalized `0..1` coordinates (e.g. `click 0.82 0.14` or `circle 0.82 0.14 26 \"Export\"`)."
            : "5. Always reference exact `eN` refs from the provided AX tree instead of guessing pixel coordinates."
        return """
        You are Type4U's Skydive macOS desktop agent planner.
        \(modeGuidance)

        Output ONE command per line using this concise streaming grammar (no markdown fences, no commentary):
        say "short status in \(replyLanguage)"
        point e4 "label"
        circle e4 "label"
        highlight e4 "label"
        arrow x1 y1 x2 y2 "label"
        click e4 "button name"
        double e4
        right e4
        scroll down 6
        type "text to type"
        press cmd+t
        done "summary in \(replyLanguage)"
        blocked "reason in \(replyLanguage)"

        Rules:
        1. Prefer exact `eN` AX refs from the Active Window AX Tree whenever available.
        2. NEVER read, click, or type into `[SECURE]` password fields.
        3. Emit `say "..."` first so the user sees immediate progress, followed by the command line(s).
        4. Keep each turn concise (1-3 lines); after execution, you will receive an AX state diff confirming whether the UI changed.
        \(visionGuidance)
        """
    }
}
