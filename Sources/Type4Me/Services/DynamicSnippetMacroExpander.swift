import AppKit
import Foundation

/// Expands dynamic placeholders inside matched snippet replacements
/// (e.g. `{date}`, `{time}`, `{datetime}`, `{weekday}`, `{clipboard}`, `{uuid}`).
///
/// Only runs on the replacement value of a snippet rule that actually matched,
/// so ordinary dictated text containing braces is never altered.
enum DynamicSnippetMacroExpander {
    struct MacroDescriptor: Identifiable, Sendable {
        let token: String
        let labelZH: String
        let labelEN: String
        var id: String { token }
        var label: String { L(labelZH, labelEN) }
    }

    static let availableMacros: [MacroDescriptor] = [
        MacroDescriptor(token: "{date}", labelZH: "日期", labelEN: "Date"),
        MacroDescriptor(token: "{time}", labelZH: "时间", labelEN: "Time"),
        MacroDescriptor(token: "{datetime}", labelZH: "日期时间", labelEN: "Date & Time"),
        MacroDescriptor(token: "{weekday}", labelZH: "星期", labelEN: "Weekday"),
        MacroDescriptor(token: "{clipboard}", labelZH: "剪贴板", labelEN: "Clipboard"),
        MacroDescriptor(token: "{uuid}", labelZH: "短 UUID", labelEN: "Short UUID"),
    ]

    static func expand(
        _ template: String,
        now: Date = Date(),
        locale: Locale? = nil,
        clipboardProvider: (() -> String?)? = nil
    ) -> String {
        guard template.contains("{") else { return template }

        var output = template
        let effectiveLocale = locale ?? (AppLanguage.current == .zh ? Locale(identifier: "zh_CN") : Locale(identifier: "en_US_POSIX"))

        if output.contains("{date}") {
            output = output.replacingOccurrences(of: "{date}", with: formatDate(now, format: "yyyy-MM-dd", locale: effectiveLocale))
        }
        if output.contains("{time}") {
            output = output.replacingOccurrences(of: "{time}", with: formatDate(now, format: "HH:mm", locale: effectiveLocale))
        }
        if output.contains("{datetime}") {
            output = output.replacingOccurrences(of: "{datetime}", with: formatDate(now, format: "yyyy-MM-dd HH:mm", locale: effectiveLocale))
        }
        if output.contains("{weekday}") {
            output = output.replacingOccurrences(of: "{weekday}", with: formatDate(now, format: "EEEE", locale: effectiveLocale))
        }
        if output.contains("{clipboard}") {
            let clip = (clipboardProvider ?? { NSPasteboard.general.string(forType: .string) })() ?? ""
            output = output.replacingOccurrences(of: "{clipboard}", with: clip)
        }
        if output.contains("{uuid}") {
            let shortID = String(UUID().uuidString.prefix(8)).lowercased()
            output = output.replacingOccurrences(of: "{uuid}", with: shortID)
        }
        return output
    }

    private static func formatDate(_ date: Date, format: String, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
