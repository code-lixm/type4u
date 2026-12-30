import Foundation

/// Outcome of the Kernel's unbypassable safety evaluation before any plugin
/// actuation touches the user's desktop.
public enum InputSafetyVerdict: Equatable, Sendable {
    case allowed
    case blockedSensitive(reason: String)
    case requiresConfirmation(reason: String)
    case emergencyStopped
}

/// Contextual facts observed directly by the Host Kernel (never trusted from a plugin).
public struct PluginSafetyContext: Equatable, Sendable {
    public let frontmostBundleID: String?
    public let focusedRole: String?
    public let targetElementIsSecure: Bool
    public let targetElementLabel: String?
    public let isEmergencyStopped: Bool
    public let requireConfirmationForDestructive: Bool

    public init(
        frontmostBundleID: String? = nil,
        focusedRole: String? = nil,
        targetElementIsSecure: Bool = false,
        targetElementLabel: String? = nil,
        isEmergencyStopped: Bool = false,
        requireConfirmationForDestructive: Bool = true
    ) {
        self.frontmostBundleID = frontmostBundleID
        self.focusedRole = focusedRole
        self.targetElementIsSecure = targetElementIsSecure
        self.targetElementLabel = targetElementLabel
        self.isEmergencyStopped = isEmergencyStopped
        self.requireConfirmationForDestructive = requireConfirmationForDestructive
    }
}

/// Kernel-level safety guardrail enforced on every `input.*` actuation call.
public enum PluginSafetyPolicy {
    private static let sensitiveBundles: Set<String> = [
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.apple.securityagent",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
    ]

    private static let terminalBundles: Set<String> = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "com.github.wez.wezterm",
        "org.alacritty",
        "net.kovidgoyal.kitty",
        "com.superlogical.rex",
        "dev.warp.warp-stable",
        "dev.warp.warp",
    ]

    private static let destructiveKeywords: [String] = [
        "delete", "remove", "erase", "format", "wipe", "destroy", "drop",
        "pay", "purchase", "checkout", "transfer", "confirm payment",
        "删除", "清空", "抹掉", "销毁", "卸载", "支付", "付款", "转账", "确认付款", "发送邮件",
    ]

    private static let dangerousCommandTokens: [String] = [
        "rm -rf", "sudo ", "mkfs", "dd if=", "shutdown", "reboot", "git push --force",
    ]

    public static func evaluate(
        action: InputActionRequest,
        context: PluginSafetyContext
    ) -> InputSafetyVerdict {
        if context.isEmergencyStopped {
            return .emergencyStopped
        }

        let bundle = context.frontmostBundleID?.lowercased() ?? ""
        if sensitiveBundles.contains(bundle) {
            return .blockedSensitive(reason: "Sensitive security application (\(bundle)) is protected by kernel policy")
        }

        if context.targetElementIsSecure || context.focusedRole == "AXSecureTextField" {
            return .blockedSensitive(reason: "Secure password input field is protected by kernel policy")
        }

        guard context.requireConfirmationForDestructive else {
            return .allowed
        }

        let combinedLabel = [context.targetElementLabel, action.targetLabel]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .joined(separator: " ")

        if !combinedLabel.isEmpty {
            for kw in destructiveKeywords where combinedLabel.contains(kw) {
                return .requiresConfirmation(reason: "Target control \"\(combinedLabel)\" appears destructive or financial")
            }
        }

        if let text = action.text?.lowercased() {
            for token in dangerousCommandTokens where text.contains(token) {
                return .requiresConfirmation(reason: "Typed payload contains privileged/destructive shell token \"\(token.trimmingCharacters(in: .whitespaces))\"")
            }
        }

        let key = action.key?.lowercased() ?? ""
        if terminalBundles.contains(bundle) && (key == "return" || key == "enter") {
            return .requiresConfirmation(reason: "Pressing Return in terminal (\(bundle)) executes a shell command")
        }

        return .allowed
    }
}
