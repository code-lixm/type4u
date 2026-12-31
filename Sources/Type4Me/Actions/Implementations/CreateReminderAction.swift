import Foundation

/// Creates a reminder / to-do item in Apple Reminders using native EventKit
/// (supporting Chinese/English natural-language due dates and zero-locale breakage).
struct CreateReminderAction: MacAction {
    let name = "create_reminder"
    let description = "Create a to-do / reminder in Apple Reminders (tasks to remember, errands, deadlines, or follow-ups). Optionally specify due date/time, notes, and list name."
    let parametersSchema: [String: String] = [
        "title": "The reminder / to-do text (required)",
        "due":   "Optional due date/time in YYYY-MM-DD HH:mm (preferred) or natural language like \"今晚8点\", \"明天上午10点\", \"10分钟后\"",
        "notes": "Optional extra details",
        "list":  "Optional Reminders list name; defaults to the default Reminders list",
    ]

    func execute(args: [String: Any]) async -> MacActionResult {
        guard let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return .failure(L("缺少提醒内容", "Missing reminder title"))
        }
        let dueRaw = (args["due"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let dueDate = dueRaw.isEmpty ? nil : NaturalLanguageScheduleParser.parseDate(dueRaw)
        let notes = (args["notes"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = (args["list"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let msg = try await AppleScheduleService.shared.createReminder(
                title: title,
                due: dueDate,
                notes: notes,
                listName: list
            )
            return .ok(msg)
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}
