import AppKit
import Foundation
import Type4UPluginCore

/// UserDefaults settings for the built-in Skydive Desktop plugin.
enum SkydiveSettings {
    static let defaultModeKey = "tf_skydiveDefaultMode"
    static let requireConfirmKey = "tf_skydiveRequireConfirm"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            defaultModeKey: SkydiveExecutionMode.guide.rawValue,
            requireConfirmKey: true,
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
}

/// One step entry recorded during a Skydive desktop Guide/Act session.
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

    private init() {}

    /// Launches a Skydive session in `.guide` (overlay annotations only, zero mouse hijack)
    /// or `.act` (AX-first guarded multi-step execution with Esc/mouse kill-switch).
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
        lastSummary = chosenMode == .guide
            ? L("正在分析当前窗口并标注引导…", "Inspecting active window to place on-screen guide…")
            : L("正在执行受护栏保护的桌面任务…", "Running guarded desktop workflow…")

        HostInputActuator.shared.armKillSwitch { [weak self] in
            self?.handleEmergencyStop()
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

    private func runLoop(goal: String, mode: SkydiveExecutionMode, maxSteps: Int) async {
        defer {
            isRunning = false
            HostInputActuator.shared.disarmKillSwitch()
        }

        let effectiveMax = mode == .guide ? 1 : max(1, min(maxSteps, 10))
        var activeGoal = goal
        var historyLines: [String] = []

        for stepIdx in 1...effectiveMax {
            guard !Task.isCancelled, !HostInputActuator.shared.isEmergencyStopped else { return }

            // Fold any mid-flight voice steering instructions before observing the next state.
            if !steerQueue.isEmpty {
                let steers = steerQueue.joined(separator: "；")
                steerQueue.removeAll()
                activeGoal += "（用户中途补充指示：\(steers)）"
                historyLines.append("User live steer: \(steers)")
            }

            // 1. OBSERVE: AX-first element tree (+ optional window frame).
            guard let snapshot = HostAXInspector.captureFrontmostSnapshot() else {
                let msg = L("无法读取当前窗口控件树，请检查辅助功能权限。", "Could not inspect active window. Check Accessibility permission.")
                steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .blocked, message: msg))
                lastSummary = msg
                DesktopOverlayController.shared.clear()
                return
            }

            // Draw subtle blue border around target window while operating.
            var frameAnnotations: [OverlayAnnotation] = []
            if let winFrame = snapshot.windowFrame {
                frameAnnotations.append(OverlayAnnotation(kind: .windowBorder, rect: winFrame))
            }
            DesktopOverlayController.shared.show(
                annotations: frameAnnotations,
                statusBanner: mode == .guide
                    ? L("Skydive 指路中：分析界面…", "Skydive Guide: inspecting window…")
                    : L("Skydive 第 \(stepIdx) 步：规划动作…", "Skydive Step \(stepIdx): planning…"),
                mode: mode
            )

            // 2. PLAN via Host LLM Proxy (reuses configured Magpie / Gemini / OpenAI / Claude / Ollama).
            let systemPrompt = Self.plannerSystemPrompt(mode: mode)
            var userPayload = """
            Goal: \(activeGoal)
            Mode: \(mode.rawValue)
            Step: \(stepIdx) / \(effectiveMax)

            Active Window AX Tree:
            \(snapshot.compactPromptSummary())
            """
            if !historyLines.isEmpty {
                userPayload += "\n\nPrevious Steps:\n" + historyLines.joined(separator: "\n")
            }

            let rawReply: String
            do {
                rawReply = try await HostLLMProxy.shared.complete(systemPrompt: systemPrompt, userText: userPayload)
            } catch {
                let msg = L("规划模型调用失败：\(error.localizedDescription)", "Planner LLM failed: \(error.localizedDescription)")
                steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .blocked, message: msg))
                lastSummary = msg
                DesktopOverlayController.shared.clear()
                return
            }

            guard !Task.isCancelled, !HostInputActuator.shared.isEmergencyStopped else { return }

            guard let plan = SkydivePlanDecision.parse(rawReply) else {
                let msg = L("模型未返回有效的桌面计划 JSON。", "Model returned an unparseable desktop plan.")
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

            let highlightBox = targetElement?.frame ?? plan.highlightRect
            var overlayItems = frameAnnotations
            if let box = highlightBox {
                overlayItems.append(
                    OverlayAnnotation(
                        kind: .highlightRect,
                        rect: box,
                        label: plan.message,
                        stepNumber: stepIdx
                    )
                )
            }

            steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: plan.status, message: plan.message))
            lastSummary = plan.message
            historyLines.append("Step \(stepIdx) [\(plan.status.rawValue)]: \(plan.message)")

            // 3. GUIDE MODE or DONE / BLOCKED: render clear click-through overlay and finish.
            if mode == .guide || plan.status == .guide || plan.status == .done || plan.status == .blocked {
                DesktopOverlayController.shared.show(
                    annotations: overlayItems,
                    statusBanner: plan.message,
                    mode: mode,
                    autoDismissAfter: .seconds(8)
                )
                return
            }

            // 4. ACT MODE: run kernel safety policy & guarded actuation.
            guard let action = plan.action else {
                DesktopOverlayController.shared.show(
                    annotations: overlayItems,
                    statusBanner: plan.message,
                    mode: mode,
                    autoDismissAfter: .seconds(5)
                )
                return
            }

            DesktopOverlayController.shared.show(
                annotations: overlayItems,
                statusBanner: L("Skydive 第 \(stepIdx) 步：\(plan.message)", "Skydive Step \(stepIdx): \(plan.message)"),
                mode: .act
            )

            let requireConfirm = SkydiveSettings.requireConfirmation()
            var verdict = HostInputActuator.shared.execute(
                action,
                resolvedElement: targetElement,
                requireConfirmation: requireConfirm
            )

            if case .requiresConfirmation(let reason) = verdict {
                let approved = await requestUserConfirmation(
                    SkydivePendingConfirmation(reason: reason, action: action, resolvedElement: targetElement)
                )
                guard approved, !Task.isCancelled, !HostInputActuator.shared.isEmergencyStopped else {
                    let msg = L("高危操作已取消：\(reason)", "High-risk action cancelled: \(reason)")
                    steps.append(SkydiveSessionStep(stepIndex: stepIdx, status: .blocked, message: msg))
                    lastSummary = msg
                    DesktopOverlayController.shared.clear()
                    return
                }
                verdict = HostInputActuator.shared.execute(
                    action,
                    resolvedElement: targetElement,
                    requireConfirmation: false
                )
            }

            switch verdict {
            case .allowed:
                // Pause briefly for UI to settle before next observation.
                try? await Task.sleep(for: .milliseconds(320))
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

    private func requestUserConfirmation(_ confirmation: SkydivePendingConfirmation) async -> Bool {
        pendingConfirmation = confirmation
        DesktopOverlayController.shared.show(
            annotations: DesktopOverlayController.shared.state.annotations,
            statusBanner: L("高危确认：\(confirmation.reason)（说「确认」或在插件页点击放行）", "Confirm: \(confirmation.reason) (say 'confirm' or approve in Plugins)"),
            mode: .act
        )
        return await withCheckedContinuation { cont in
            confirmationContinuation = cont
        }
    }

    static func plannerSystemPrompt(mode: SkydiveExecutionMode) -> String {
        let modeGuidance = mode == .guide
            ? "You are in GUIDE mode. NEVER emit an executable input action. Pick the single best AX element `target_ref` (e.g. \"e4\") to highlight on screen and explain concisely in Chinese what the user should click or do."
            : "You are in ACT mode. Pick ONE precise next step using an AX `element_ref` (preferred) or screen coordinates. Stop with status \"done\" once the goal is satisfied, or \"blocked\" if impossible or unsafe."
        return """
        You are Type4U's Skydive macOS desktop agent planner.
        \(modeGuidance)
        Output STRICTLY one single-line JSON object matching:
        {"status":"guide"|"act"|"done"|"blocked","message":"简明中文说明","target_ref":"e1","action":{"kind":"click"|"double_click"|"right_click"|"scroll"|"type_text"|"hotkey"|"press_key","element_ref":"e1","text":null,"key":null,"modifiers":null,"delta_y":null,"target_label":"按钮名"}}
        Rules:
        1. Prefer referencing exact `eN` refs from the provided AX tree instead of guessing pixel coordinates.
        2. Never attempt to read or type into `[SECURE]` password fields.
        3. Omit `action` or set it to null when status is `guide`, `done`, or `blocked`.
        4. No markdown fences, no commentary outside the JSON object.
        """
    }
}
