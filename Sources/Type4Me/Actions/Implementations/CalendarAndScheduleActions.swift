import Foundation

/// Creates a timed event in Apple Calendar via native EventKit.
struct CreateCalendarEventAction: MacAction {
    let name = "create_calendar_event"
    let description = "Create a scheduled event in Apple Calendar (meetings, appointments, dinners, trips, classes, or anything with a specific time slot)."
    let parametersSchema: [String: String] = [
        "title": "Event title (required)",
        "start": "Start date/time in YYYY-MM-DD HH:mm (preferred) or natural language like \"明天下午3点\"",
        "duration_minutes": "Optional duration in minutes (defaults to 60)",
        "location": "Optional location or meeting room",
        "notes": "Optional notes or participants",
        "calendar": "Optional Apple Calendar name",
    ]

    func execute(args: [String: Any]) async -> MacActionResult {
        guard let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return .failure(L("缺少日程标题", "Missing event title"))
        }
        let startRaw = (args["start"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let startDate = NaturalLanguageScheduleParser.parseDate(startRaw) ?? Date().addingTimeInterval(3600)
        let duration: Int
        if let n = args["duration_minutes"] as? Int {
            duration = n
        } else if let n = args["duration_minutes"] as? Double {
            duration = Int(n)
        } else if let s = args["duration_minutes"] as? String, let n = Int(s) {
            duration = n
        } else {
            duration = 60
        }
        let location = (args["location"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = (args["notes"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let calName = (args["calendar"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let msg = try await AppleScheduleService.shared.createCalendarEvent(
                title: title,
                start: startDate,
                durationMinutes: duration,
                location: location,
                notes: notes,
                calendarName: calName
            )
            return .ok(msg)
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

/// Reads upcoming Apple Calendar events and incomplete Apple Reminders.
struct ListScheduleAction: MacAction {
    let name = "list_schedule"
    let description = "Read upcoming Apple Calendar events and incomplete Apple Reminders for today, tomorrow, or this week."
    let parametersSchema: [String: String] = [
        "scope": "Time range: \"today\", \"tomorrow\", or \"week\"",
    ]

    func execute(args: [String: Any]) async -> MacActionResult {
        let scope = (args["scope"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "today"
        do {
            let result = try await AppleScheduleService.shared.listUpcoming(scope: scope)
            return .ok(result.summary)
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}
