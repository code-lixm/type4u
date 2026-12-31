import Foundation
import Type4UPluginCore

/// Voice-triggered Skydive Guide action: highlights the target control directly
/// on the user's screen without moving the mouse.
struct SkydiveDesktopGuideAction: MacAction {
    let name = "desktop_guide"
    let description = "Inspect the current macOS window and draw a click-through highlight box & step callout on screen to show the user where a button, setting, or control is (never moves the mouse)."
    let parametersSchema: [String: String] = [
        "goal": "What the user wants to find or be guided to do in the active app",
    ]

    func execute(args: [String: Any]) async -> MacActionResult {
        guard let goal = (args["goal"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !goal.isEmpty else {
            return .failure(L("请说明想在屏幕上找什么", "Specify what to highlight on screen"))
        }
        let enabled = await MainActor.run { PluginHost.shared.isEnabled(BuiltinPluginIDs.skydiveDesktop) }
        guard enabled else {
            return .failure(L("请先在「插件中心」启用 Skydive 桌面插件", "Enable Skydive Desktop plugin in Plugins first"))
        }
        await MainActor.run {
            SkydiveDesktopPlugin.shared.start(goal: goal, mode: .guide)
        }
        return .ok(L("正在屏幕标注指路…", "Highlighting on screen…"))
    }
}

/// Voice-triggered Skydive Act action: runs guarded multi-step desktop control
/// with Esc/mouse kill-switch and live voice steering.
struct SkydiveDesktopActAction: MacAction {
    let name = "desktop_act"
    let description = "Autonomously operate the active macOS window (click controls, scroll, fill fields) to complete a user desktop task under kernel safety guardrails."
    let parametersSchema: [String: String] = [
        "goal": "Concrete desktop action the user wants performed in the active window",
    ]

    func execute(args: [String: Any]) async -> MacActionResult {
        guard let goal = (args["goal"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !goal.isEmpty else {
            return .failure(L("请说明要执行的桌面操作", "Specify the desktop action to perform"))
        }
        let enabled = await MainActor.run { PluginHost.shared.isEnabled(BuiltinPluginIDs.skydiveDesktop) }
        guard enabled else {
            return .failure(L("请先在「插件中心」启用 Skydive 桌面插件", "Enable Skydive Desktop plugin in Plugins first"))
        }
        let resolvedMode: SkydiveExecutionMode = await MainActor.run {
            let preferred = SkydiveSettings.defaultMode()
            return preferred == .guide ? .act : preferred
        }
        await MainActor.run {
            SkydiveDesktopPlugin.shared.start(goal: goal, mode: resolvedMode)
        }
        if resolvedMode == .background {
            return .ok(L("Skydive 后台无抢鼠执行中（按 Esc 急停）", "Skydive running in background (Esc to stop)"))
        }
        return .ok(L("Skydive 已接管（按 Esc 急停）", "Skydive active (Esc to stop)"))
    }
}
