import AppKit
import EventKit
import Foundation

/// Pure, testable Chinese & English natural-language date/time parser for
/// Apple Calendar events and Reminders.
enum NaturalLanguageScheduleParser {
    /// Parses ISO strings, relative durations ("半小时后", "10分钟后", "in 2 hours"),
    /// Chinese day/time expressions ("明天下午3点半", "下周一上午10点", "今晚8点"),
    /// and English phrases ("tomorrow 9am").
    static func parseDate(
        _ raw: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Explicit ISO-8601 / standard numeric date-time formats (what LLM emits most reliably).
        let isoFormats = [
            "yyyy-MM-dd'T'HH:mm:ssZZZZZ",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy/MM/dd HH:mm",
            "yyyy-MM-dd",
            "yyyy/MM/dd",
        ]
        for fmtStr in isoFormats {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = calendar.timeZone
            fmt.dateFormat = fmtStr
            if let parsed = fmt.date(from: trimmed) {
                if fmtStr == "yyyy-MM-dd" || fmtStr == "yyyy/MM/dd" {
                    // Date-only defaults to 09:00 local time instead of midnight.
                    return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: parsed) ?? parsed
                }
                return parsed
            }
        }

        let normalized = normalizeChineseNumerals(trimmed)
        let lower = normalized.lowercased()

        // 2. Relative offsets: "半小时后", "15分钟后", "2小时后", "in 20 minutes", "in 1 hour".
        if normalized.contains("半小时后") || normalized.contains("半个小时后") {
            return now.addingTimeInterval(30 * 60)
        }
        let relativePatterns: [(String, TimeInterval)] = [
            (#"(\d+)\s*(?:秒钟?|seconds?|secs?)\s*(?:后|以后|之后)"#, 1),
            (#"(\d+)\s*(?:分钟?|mins?|minutes?)\s*(?:后|以后|之后)"#, 60),
            (#"(\d+)\s*(?:个小时|小时|钟头|hours?|hrs?)\s*(?:后|以后|之后)"#, 3600),
            (#"(\d+)\s*(?:天|日|days?)\s*(?:后|以后|之后)"#, 86_400),
            (#"in\s+(\d+)\s*seconds?"#, 1),
            (#"in\s+(\d+)\s*minutes?"#, 60),
            (#"in\s+(\d+)\s*hours?"#, 3600),
            (#"in\s+(\d+)\s*days?"#, 86_400),
            (#"in\s+(\d+)\s*weeks?"#, 604_800),
        ]
        for (pattern, unit) in relativePatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
               let m = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
               let r = Range(m.range(at: 1), in: lower),
               let n = Double(lower[r]) {
                return now.addingTimeInterval(n * unit)
            }
        }

        // 3. Chinese calendar day + optional clock time ("明天下午3点半", "下周一上午10点", "今晚8点").
        if let zhDate = parseChineseDateTime(normalized, now: now, calendar: calendar) {
            return zhDate
        }

        // 4. NSDataDetector fallback for English natural phrases ("tomorrow 9am", "next Friday 3pm").
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
           let match = detector.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let date = match.date {
            return date
        }

        return nil
    }

    private static func parseChineseDateTime(_ text: String, now: Date, calendar: Calendar) -> Date? {
        var baseDate = now
        var matchedDay = false

        if text.contains("大后天") {
            baseDate = calendar.date(byAdding: .day, value: 3, to: now) ?? now
            matchedDay = true
        } else if text.contains("后天") {
            baseDate = calendar.date(byAdding: .day, value: 2, to: now) ?? now
            matchedDay = true
        } else if text.contains("明天") || text.contains("明早") || text.contains("明晚") {
            baseDate = calendar.date(byAdding: .day, value: 1, to: now) ?? now
            matchedDay = true
        } else if text.contains("今天") || text.contains("今晚") || text.contains("今早") {
            baseDate = now
            matchedDay = true
        } else if let weekdayDate = parseChineseWeekday(text, now: now, calendar: calendar) {
            baseDate = weekdayDate
            matchedDay = true
        } else if let mdRegex = try? NSRegularExpression(pattern: #"(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]?"#),
                  let m = mdRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let mr = Range(m.range(at: 1), in: text),
                  let dr = Range(m.range(at: 2), in: text),
                  let month = Int(text[mr]),
                  let day = Int(text[dr]),
                  (1...12).contains(month),
                  (1...31).contains(day) {
            var comps = calendar.dateComponents([.year], from: now)
            comps.month = month
            comps.day = day
            comps.hour = 9
            comps.minute = 0
            if var candidate = calendar.date(from: comps) {
                if candidate < calendar.startOfDay(for: now) {
                    candidate = calendar.date(byAdding: .year, value: 1, to: candidate) ?? candidate
                }
                baseDate = candidate
                matchedDay = true
            }
        }

        // Parse optional hour/minute (e.g. "15:30", "下午3点半", "晚上8点15分", "9点").
        var hour: Int? = nil
        var minute = 0

        if let hmRegex = try? NSRegularExpression(pattern: #"(\d{1,2})\s*[:：]\s*(\d{2})"#),
           let m = hmRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let hr = Range(m.range(at: 1), in: text),
           let minr = Range(m.range(at: 2), in: text),
           let h = Int(text[hr]),
           let minVal = Int(text[minr]),
           (0...23).contains(h), (0...59).contains(minVal) {
            hour = h
            minute = minVal
        } else if let zhTimeRegex = try? NSRegularExpression(pattern: #"(\d{1,2})\s*[点时]\s*(半|(\d{1,2})\s*分?)?"#),
                  let m = zhTimeRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let hr = Range(m.range(at: 1), in: text),
                  let h = Int(text[hr]),
                  (0...24).contains(h) {
            hour = h
            if let halfRange = Range(m.range(at: 2), in: text) {
                let tail = String(text[halfRange])
                if tail == "半" {
                    minute = 30
                } else if let minRange = Range(m.range(at: 3), in: text),
                          let mv = Int(text[minRange]), (0...59).contains(mv) {
                    minute = mv
                }
            }
        }

        guard matchedDay || hour != nil else { return nil }

        let isPM = text.contains("下午") || text.contains("晚上") || text.contains("今晚") || text.contains("明晚") || text.contains("傍晚")
        let isNoon = text.contains("中午")
        let isMorning = text.contains("早上") || text.contains("上午") || text.contains("明早") || text.contains("今早")

        var resolvedHour: Int
        if var h = hour {
            if isPM && h >= 1 && h <= 11 {
                h += 12
            } else if isNoon && h >= 1 && h <= 3 {
                h += 12
            }
            resolvedHour = min(23, max(0, h))
        } else if isPM {
            resolvedHour = 19
        } else if isNoon {
            resolvedHour = 12
        } else if isMorning {
            resolvedHour = 9
        } else {
            resolvedHour = 9
        }

        var result = calendar.date(bySettingHour: resolvedHour, minute: minute, second: 0, of: baseDate) ?? baseDate
        // If user said only a clock time ("下午3点") with no day and it already passed today, move to tomorrow.
        if !matchedDay && result < now {
            result = calendar.date(byAdding: .day, value: 1, to: result) ?? result
        }
        return result
    }

    private static func parseChineseWeekday(_ text: String, now: Date, calendar: Calendar) -> Date? {
        let pattern = #"(下周|下星期|下礼拜|本周|这周|周|星期|礼拜)([1-7一二三四五六日天])"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let prefixRange = Range(m.range(at: 1), in: text),
              let dayRange = Range(m.range(at: 2), in: text) else {
            return nil
        }
        let prefix = String(text[prefixRange])
        let dayToken = String(text[dayRange])
        // Calendar weekday: Sunday = 1, Monday = 2, ..., Saturday = 7
        let targetWeekday: Int
        switch dayToken {
        case "1", "一": targetWeekday = 2
        case "2", "二": targetWeekday = 3
        case "3", "三": targetWeekday = 4
        case "4", "四": targetWeekday = 5
        case "5", "五": targetWeekday = 6
        case "6", "六": targetWeekday = 7
        case "7", "日", "天": targetWeekday = 1
        default: return nil
        }

        let currentWeekday = calendar.component(.weekday, from: now)
        // Convert to Monday=1 ... Sunday=7
        let curMon = currentWeekday == 1 ? 7 : currentWeekday - 1
        let tgtMon = targetWeekday == 1 ? 7 : targetWeekday - 1
        var delta = tgtMon - curMon
        if prefix.hasPrefix("下") {
            delta += 7
        } else if delta < 0 {
            delta += 7
        }
        return calendar.date(byAdding: .day, value: delta, to: now)
    }

    /// Converts common spoken Chinese clock/date numerals ("三点半", "十一点", "二十五分钟后") to ASCII digits.
    static func normalizeChineseNumerals(_ text: String) -> String {
        var s = text
            .replacingOccurrences(of: "两点", with: "2点")
            .replacingOccurrences(of: "两小时", with: "2小时")
            .replacingOccurrences(of: "两个小时", with: "2个小时")
            .replacingOccurrences(of: "两分钟", with: "2分钟")
            .replacingOccurrences(of: "两天", with: "2天")

        let compound: [(String, String)] = [
            ("二十九", "29"), ("二十八", "28"), ("二十七", "27"), ("二十六", "26"),
            ("二十五", "25"), ("二十四", "24"), ("二十三", "23"), ("二十二", "22"),
            ("二十一", "21"), ("二十", "20"),
            ("十九", "19"), ("十八", "18"), ("十七", "17"), ("十六", "16"),
            ("十五", "15"), ("十四", "14"), ("十三", "13"), ("十二", "12"), ("十一", "11"),
            ("三十一", "31"), ("三十", "30"), ("四十五", "45"),
        ]
        for (zh, num) in compound {
            s = s.replacingOccurrences(of: zh, with: num)
        }
        // Only convert single Chinese digits when adjacent to time/date units so normal words stay intact.
        let singles: [(String, String)] = [
            ("十", "10"), ("九", "9"), ("八", "8"), ("七", "7"), ("六", "6"),
            ("五", "5"), ("四", "4"), ("三", "3"), ("二", "2"), ("一", "1"), ("零", "0"),
        ]
        let unitSuffixes = ["点", "时", "分", "秒", "小时", "个小时", "天", "月", "日", "号"]
        for (zh, num) in singles {
            for unit in unitSuffixes {
                s = s.replacingOccurrences(of: "\(zh)\(unit)", with: "\(num)\(unit)")
            }
        }
        return s
    }

    static func shortFormattedDate(_ date: Date, calendar: Calendar = .current) -> String {
        let fmt = DateFormatter()
        fmt.calendar = calendar
        fmt.timeZone = calendar.timeZone
        if calendar.isDateInToday(date) {
            fmt.dateFormat = "HH:mm"
            return L("今天 \(fmt.string(from: date))", "Today \(fmt.string(from: date))")
        }
        if calendar.isDateInTomorrow(date) {
            fmt.dateFormat = "HH:mm"
            return L("明天 \(fmt.string(from: date))", "Tomorrow \(fmt.string(from: date))")
        }
        fmt.dateFormat = "M/d HH:mm"
        return fmt.string(from: date)
    }
}

/// Native macOS `EventKit` bridge for reading & writing Apple Calendar events and Reminders.
actor AppleScheduleService {
    static let shared = AppleScheduleService()

    private let store = EKEventStore()

    private init() {}

    // MARK: - Permissions

    private func ensureCalendarAccess() async throws {
        guard !AppDataLocation.isRunningTests else { return }
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .authorized:
            return
        case .notDetermined:
            let granted = try await store.requestFullAccessToEvents()
            guard granted else {
                throw NSError(
                    domain: "Type4U.Schedule",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: L("未授予日历访问权限，请在「系统设置 → 隐私与安全性 → 日历」中允许 Type4U。", "Calendar access denied. Enable Type4U in System Settings → Privacy & Security → Calendars.")]
                )
            }
        default:
            throw NSError(
                domain: "Type4U.Schedule",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L("未授予日历访问权限，请在「系统设置 → 隐私与安全性 → 日历」中允许 Type4U。", "Calendar access denied. Enable Type4U in System Settings → Privacy & Security → Calendars.")]
            )
        }
    }

    private func ensureRemindersAccess() async throws {
        guard !AppDataLocation.isRunningTests else { return }
        let status = EKEventStore.authorizationStatus(for: .reminder)
        switch status {
        case .fullAccess, .authorized:
            return
        case .notDetermined:
            let granted = try await store.requestFullAccessToReminders()
            guard granted else {
                throw NSError(
                    domain: "Type4U.Schedule",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: L("未授予提醒事项权限，请在「系统设置 → 隐私与安全性 → 提醒事项」中允许 Type4U。", "Reminders access denied. Enable Type4U in System Settings → Privacy & Security → Reminders.")]
                )
            }
        default:
            throw NSError(
                domain: "Type4U.Schedule",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: L("未授予提醒事项权限，请在「系统设置 → 隐私与安全性 → 提醒事项」中允许 Type4U。", "Reminders access denied. Enable Type4U in System Settings → Privacy & Security → Reminders.")]
            )
        }
    }

    // MARK: - Write Operations

    func createCalendarEvent(
        title: String,
        start: Date,
        durationMinutes: Int = 60,
        location: String? = nil,
        notes: String? = nil,
        calendarName: String? = nil
    ) async throws -> String {
        try await ensureCalendarAccess()
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        let clampedMinutes = max(10, min(24 * 60, durationMinutes))
        event.endDate = start.addingTimeInterval(TimeInterval(clampedMinutes * 60))
        if let location, !location.isEmpty { event.location = location }
        if let notes, !notes.isEmpty { event.notes = notes }
        event.addAlarm(EKAlarm(relativeOffset: -15 * 60))

        if let calendarName, !calendarName.isEmpty,
           let matched = store.calendars(for: .event).first(where: { $0.title.caseInsensitiveCompare(calendarName) == .orderedSame }) {
            event.calendar = matched
        } else {
            event.calendar = store.defaultCalendarForNewEvents ?? store.calendars(for: .event).first(where: { $0.allowsContentModifications })
        }

        guard event.calendar != nil else {
            throw NSError(
                domain: "Type4U.Schedule",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: L("没有可写入的日历账户，请先在 Apple 日历中添加账户。", "No writable calendar found. Check Apple Calendar.")]
            )
        }

        try store.save(event, span: .thisEvent, commit: true)
        let when = NaturalLanguageScheduleParser.shortFormattedDate(start)
        let preview = title.count > 24 ? String(title.prefix(24)) + "…" : title
        return L("已写入日历：\(when) \(preview)", "Added to Calendar: \(when) \(preview)")
    }

    func createReminder(
        title: String,
        due: Date? = nil,
        notes: String? = nil,
        listName: String? = nil,
        priority: Int = 0
    ) async throws -> String {
        try await ensureRemindersAccess()
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        if let notes, !notes.isEmpty { reminder.notes = notes }
        if priority > 0 { reminder.priority = min(9, priority) }

        if let due {
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            reminder.dueDateComponents = comps
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }

        if let listName, !listName.isEmpty,
           let matched = store.calendars(for: .reminder).first(where: { $0.title.caseInsensitiveCompare(listName) == .orderedSame }) {
            reminder.calendar = matched
        } else {
            reminder.calendar = store.defaultCalendarForNewReminders() ?? store.calendars(for: .reminder).first(where: { $0.allowsContentModifications })
        }

        guard reminder.calendar != nil else {
            throw NSError(
                domain: "Type4U.Schedule",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: L("没有可写入的提醒列表，请先打开 Apple 提醒事项。", "No writable Reminders list found.")]
            )
        }

        try store.save(reminder, commit: true)
        let preview = title.count > 24 ? String(title.prefix(24)) + "…" : title
        if let due {
            let when = NaturalLanguageScheduleParser.shortFormattedDate(due)
            return L("已添加提醒：\(when) \(preview)", "Reminder added: \(when) \(preview)")
        }
        return L("已添加待办提醒：\(preview)", "Reminder added: \(preview)")
    }

    // MARK: - Read Operations

    func listUpcoming(scope: String) async throws -> (summary: String, detailText: String) {
        let cal = Calendar.current
        let now = Date()
        let lower = scope.lowercased()
        let startOfToday = cal.startOfDay(for: now)
        let rangeStart: Date
        let rangeEnd: Date
        let scopeLabel: String

        if lower.contains("tomorrow") || lower.contains("明天") {
            rangeStart = cal.date(byAdding: .day, value: 1, to: startOfToday) ?? now
            rangeEnd = cal.date(byAdding: .day, value: 2, to: startOfToday) ?? now
            scopeLabel = L("明天", "Tomorrow")
        } else if lower.contains("week") || lower.contains("本周") || lower.contains("这周") {
            rangeStart = startOfToday
            rangeEnd = cal.date(byAdding: .day, value: 7, to: startOfToday) ?? now
            scopeLabel = L("未来 7 天", "Next 7 days")
        } else {
            rangeStart = startOfToday
            rangeEnd = cal.date(byAdding: .day, value: 1, to: startOfToday) ?? now
            scopeLabel = L("今天", "Today")
        }

        var eventLines: [String] = []
        var calendarError: Error? = nil
        do {
            try await ensureCalendarAccess()
            let predicate = store.predicateForEvents(withStart: rangeStart, end: rangeEnd, calendars: nil)
            let events = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
            for ev in events.prefix(12) {
                let t = NaturalLanguageScheduleParser.shortFormattedDate(ev.startDate)
                let loc = (ev.location?.isEmpty == false) ? " @\(ev.location!)" : ""
                eventLines.append("• \(t) \(ev.title ?? "")\(loc)")
            }
        } catch {
            calendarError = error
        }

        var reminderLines: [String] = []
        var remindersError: Error? = nil
        do {
            try await ensureRemindersAccess()
            let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: rangeEnd, calendars: nil)
            let reminders: [EKReminder] = await withCheckedContinuation { cont in
                store.fetchReminders(matching: pred) { items in
                    cont.resume(returning: items ?? [])
                }
            }
            for rem in reminders.prefix(12) {
                if let due = rem.dueDateComponents?.date {
                    let t = NaturalLanguageScheduleParser.shortFormattedDate(due)
                    reminderLines.append("• [\(t)] \(rem.title ?? "")")
                } else {
                    reminderLines.append("• \(rem.title ?? "")")
                }
            }
        } catch {
            remindersError = error
        }

        if calendarError != nil && remindersError != nil {
            throw NSError(
                domain: "Type4U.Schedule",
                code: 5,
                userInfo: [
                    NSLocalizedDescriptionKey: L(
                        "未授予日历和提醒事项权限，请在「系统设置 → 隐私与安全性」中允许 Type4U。",
                        "Calendar and Reminders access denied. Enable Type4U in System Settings → Privacy & Security."
                    ),
                ]
            )
        }

        var sections: [String] = []
        if !eventLines.isEmpty {
            sections.append(L("【\(scopeLabel)日程】\n", "[\(scopeLabel) Events]\n") + eventLines.joined(separator: "\n"))
        }
        if !reminderLines.isEmpty {
            sections.append(L("【待办提醒】\n", "[Reminders]\n") + reminderLines.joined(separator: "\n"))
        }
        let detail = sections.isEmpty
            ? L("\(scopeLabel)暂无日程与待办。", "No events or reminders for \(scopeLabel).")
            : sections.joined(separator: "\n\n")

        if !sections.isEmpty {
            await MainActor.run {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(detail, forType: .string)
            }
        }

        let summary = sections.isEmpty
            ? L("\(scopeLabel)暂无日程与待办", "Nothing scheduled for \(scopeLabel)")
            : L("\(scopeLabel)：\(eventLines.count) 条日程 · \(reminderLines.count) 条待办（已复制）", "\(scopeLabel): \(eventLines.count) events · \(reminderLines.count) todos (copied)")
        return (summary, detail)
    }
}
