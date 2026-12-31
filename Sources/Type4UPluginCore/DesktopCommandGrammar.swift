import Foundation

/// One parsed single-line desktop command from either the zero-LLM instant matcher
/// or a streaming line-by-line planner response (inspired by Freefall's streaming DSL).
public enum DesktopCommandLine: Equatable, Sendable {
    case say(String)
    case action(InputActionRequest, summary: String)
    case point(elementRef: String?, x: Double?, y: Double?, label: String?)
    case highlight(elementRef: String?, rect: ScreenRect?, label: String?)
    case circle(elementRef: String?, x: Double?, y: Double?, radius: Double, label: String?)
    case arrow(from: ScreenPoint, to: ScreenPoint, label: String?)
    case clearOverlay
    case done(String)
    case blocked(String)
}

/// Zero-LLM millisecond-latency matcher for high-frequency spoken desktop actions
/// (scrolling, tab switching, zooming, clicks, hotkeys, and repeating the last scroll).
public enum InstantDesktopCommandMatcher {
    public struct MatchResult: Equatable, Sendable {
        public let action: InputActionRequest
        public let summary: String
        public let isRepeatableScroll: Bool

        public init(action: InputActionRequest, summary: String, isRepeatableScroll: Bool = false) {
            self.action = action
            self.summary = summary
            self.isRepeatableScroll = isRepeatableScroll
        }
    }

    public static func match(
        _ utterance: String,
        lastScrollDelta: Int? = nil
    ) -> MatchResult? {
        let trimmed = utterance
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "。，,！!？?."))
        guard !trimmed.isEmpty, trimmed.count <= 48 else { return nil }
        let lower = trimmed.lowercased()

        // 1. Repeat last scroll ("再来一点", "again", "a little more")
        let repeatScrollPhrases = ["再来一点", "再滑一点", "再滚一点", "继续滚", "继续滑", "again", "a little more", "more"]
        if let lastDelta = lastScrollDelta,
           repeatScrollPhrases.contains(where: { lower == $0 }) {
            return MatchResult(
                action: InputActionRequest(kind: .scroll, deltaY: lastDelta, targetLabel: "repeat scroll"),
                summary: lastDelta < 0 ? "继续向下滚动" : "继续向上滚动",
                isRepeatableScroll: true
            )
        }

        // 2. Scroll down / up
        let downPatterns = ["向下滚", "往下滚", "向下滑", "往下滑", "向下翻", "往下翻", "scroll down", "page down"]
        if downPatterns.contains(where: { lower.contains($0) }) {
            let amount: Int = (lower.contains("一点") || lower.contains("少") || lower.contains("little"))
                ? -3
                : ((lower.contains("多") || lower.contains("底") || lower.contains("大幅") || lower.contains("page") || lower.contains("more")) ? -12 : -6)
            return MatchResult(
                action: InputActionRequest(kind: .scroll, deltaY: amount, targetLabel: "scroll down"),
                summary: "向下滚动页面",
                isRepeatableScroll: true
            )
        }

        let upPatterns = ["向上滚", "往上滚", "向上滑", "往上滑", "向上翻", "往上翻", "scroll up", "page up"]
        if upPatterns.contains(where: { lower.contains($0) }) {
            let amount: Int = (lower.contains("一点") || lower.contains("少") || lower.contains("little"))
                ? 3
                : ((lower.contains("多") || lower.contains("顶") || lower.contains("大幅") || lower.contains("page") || lower.contains("more")) ? 12 : 6)
            return MatchResult(
                action: InputActionRequest(kind: .scroll, deltaY: amount, targetLabel: "scroll up"),
                summary: "向上滚动页面",
                isRepeatableScroll: true
            )
        }

        // 3. Browser / editor tab navigation
        if lower == "下一个标签" || lower == "下一个标签页" || lower == "切到下一个标签" || lower == "next tab" {
            return MatchResult(
                action: InputActionRequest(kind: .hotkey, key: "tab", modifiers: ["ctrl"], targetLabel: "next tab"),
                summary: "切换到下一个标签页"
            )
        }
        if lower == "上一个标签" || lower == "上一个标签页" || lower == "切到上一个标签" || lower == "previous tab" || lower == "prev tab" {
            return MatchResult(
                action: InputActionRequest(kind: .hotkey, key: "tab", modifiers: ["ctrl", "shift"], targetLabel: "previous tab"),
                summary: "切换到上一个标签页"
            )
        }
        if lower == "新建标签" || lower == "新建标签页" || lower == "new tab" {
            return MatchResult(
                action: InputActionRequest(kind: .hotkey, key: "t", modifiers: ["cmd"], targetLabel: "new tab"),
                summary: "新建标签页"
            )
        }
        if lower == "关闭标签" || lower == "关闭标签页" || lower == "close tab" {
            return MatchResult(
                action: InputActionRequest(kind: .hotkey, key: "w", modifiers: ["cmd"], targetLabel: "close tab"),
                summary: "关闭当前标签页"
            )
        }
        if lower == "刷新页面" || lower == "刷新网页" || lower == "reload" || lower == "refresh page" {
            return MatchResult(
                action: InputActionRequest(kind: .hotkey, key: "r", modifiers: ["cmd"], targetLabel: "reload"),
                summary: "刷新当前页面"
            )
        }
        if lower == "后退" || lower == "返回上一页" || lower == "go back" {
            return MatchResult(
                action: InputActionRequest(kind: .hotkey, key: "[", modifiers: ["cmd"], targetLabel: "back"),
                summary: "返回上一页"
            )
        }
        if lower == "前进" || lower == "下一页" || lower == "go forward" {
            return MatchResult(
                action: InputActionRequest(kind: .hotkey, key: "]", modifiers: ["cmd"], targetLabel: "forward"),
                summary: "前进到下一页"
            )
        }

        // 4. Zoom controls
        if lower == "放大" || lower == "放大页面" || lower == "zoom in" {
            return MatchResult(
                action: InputActionRequest(kind: .hotkey, key: "=", modifiers: ["cmd"], targetLabel: "zoom in"),
                summary: "放大视图"
            )
        }
        if lower == "缩小" || lower == "缩小页面" || lower == "zoom out" {
            return MatchResult(
                action: InputActionRequest(kind: .hotkey, key: "-", modifiers: ["cmd"], targetLabel: "zoom out"),
                summary: "缩小视图"
            )
        }
        if lower == "重置缩放" || lower == "恢复默认大小" || lower == "reset zoom" {
            return MatchResult(
                action: InputActionRequest(kind: .hotkey, key: "0", modifiers: ["cmd"], targetLabel: "reset zoom"),
                summary: "重置缩放比例"
            )
        }

        // 5. Pointer clicks at current cursor position
        if lower == "点一下" || lower == "单击" || lower == "click" {
            return MatchResult(
                action: InputActionRequest(kind: .click, targetLabel: "click"),
                summary: "在当前光标处单击"
            )
        }
        if lower == "双击" || lower == "double click" {
            return MatchResult(
                action: InputActionRequest(kind: .doubleClick, targetLabel: "double click"),
                summary: "在当前光标处双击"
            )
        }
        if lower == "右键" || lower == "点右键" || lower == "right click" {
            return MatchResult(
                action: InputActionRequest(kind: .rightClick, targetLabel: "right click"),
                summary: "在当前光标处右键"
            )
        }

        // 6. Explicit hotkey / key press ("press cmd+f", "按 cmd+s")
        for prefix in ["press ", "按一下 ", "按 "] {
            if lower.hasPrefix(prefix) {
                let spec = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsed = DesktopDSLParser.parseKeyChord(spec) {
                    return MatchResult(
                        action: InputActionRequest(
                            kind: parsed.modifiers.isEmpty ? .pressKey : .hotkey,
                            key: parsed.key,
                            modifiers: parsed.modifiers.isEmpty ? nil : parsed.modifiers,
                            targetLabel: "press \(spec)"
                        ),
                        summary: "按键 \(spec)"
                    )
                }
            }
        }

        // 7. Direct literal typing ("type hello", "输入 hello")
        for prefix in ["type ", "输入 ", "打字 "] {
            if lower.hasPrefix(prefix) {
                let payload = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !payload.isEmpty {
                    return MatchResult(
                        action: InputActionRequest(kind: .typeText, text: payload, targetLabel: "type text"),
                        summary: "输入文本「\(payload.prefix(20))」"
                    )
                }
            }
        }

        return nil
    }
}

/// Parses single-line streaming desktop DSL commands (`click e5`, `press cmd+t`,
/// `circle 640 320 40 "Export"`, `arrow 100 100 300 200 "Click here"`, `done "..."`).
public enum DesktopDSLParser {
    public static func parseLine(_ rawLine: String) -> DesktopCommandLine? {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("```"),
              !trimmed.hasPrefix("#"),
              !trimmed.hasPrefix("//") else {
            return nil
        }

        let tokens = tokenize(trimmed)
        guard let verbRaw = tokens.first else { return nil }
        let verb = verbRaw.lowercased()
        let args = Array(tokens.dropFirst())

        switch verb {
        case "say", "note":
            let text = args.joined(separator: " ")
            return text.isEmpty ? nil : .say(text)

        case "done":
            return .done(args.isEmpty ? "已完成" : args.joined(separator: " "))

        case "blocked", "fail", "error":
            return .blocked(args.isEmpty ? "无法继续执行" : args.joined(separator: " "))

        case "clear":
            return .clearOverlay

        case "click", "double", "double_click", "right", "right_click", "move":
            let kind: InputActionKind
            switch verb {
            case "double", "double_click": kind = .doubleClick
            case "right", "right_click": kind = .rightClick
            case "move": kind = .move
            default: kind = .click
            }
            if let first = args.first, let ref = normalizeElementRef(first) {
                let label = args.dropFirst().joined(separator: " ")
                return .action(
                    InputActionRequest(
                        kind: kind,
                        elementRef: ref,
                        targetLabel: label.isEmpty ? ref : label
                    ),
                    summary: label.isEmpty ? "\(verb) \(ref)" : label
                )
            }
            if args.count >= 2, let x = Double(args[0]), let y = Double(args[1]) {
                let label = args.dropFirst(2).joined(separator: " ")
                return .action(
                    InputActionRequest(
                        kind: kind,
                        x: x,
                        y: y,
                        targetLabel: label.isEmpty ? "\(verb) (\(Int(x)),\(Int(y)))" : label
                    ),
                    summary: label.isEmpty ? "\(verb) (\(Int(x)), \(Int(y)))" : label
                )
            }
            return nil

        case "scroll":
            guard !args.isEmpty else { return nil }
            let delta: Int
            if let numeric = Int(args[0]) {
                delta = numeric
            } else if args[0].lowercased() == "down" {
                delta = -(Int(args.dropFirst().first ?? "6") ?? 6)
            } else if args[0].lowercased() == "up" {
                delta = Int(args.dropFirst().first ?? "6") ?? 6
            } else {
                return nil
            }
            return .action(
                InputActionRequest(kind: .scroll, deltaY: delta, targetLabel: "scroll \(delta)"),
                summary: delta < 0 ? "向下滚动" : "向上滚动"
            )

        case "type", "type_text":
            let payload = args.joined(separator: " ")
            guard !payload.isEmpty else { return nil }
            return .action(
                InputActionRequest(kind: .typeText, text: payload, targetLabel: "type"),
                summary: "输入「\(payload.prefix(24))」"
            )

        case "press", "hotkey", "key":
            guard let spec = args.first, let chord = parseKeyChord(spec) else { return nil }
            return .action(
                InputActionRequest(
                    kind: chord.modifiers.isEmpty ? .pressKey : .hotkey,
                    key: chord.key,
                    modifiers: chord.modifiers.isEmpty ? nil : chord.modifiers,
                    targetLabel: spec
                ),
                summary: "按键 \(spec)"
            )

        case "point":
            guard let first = args.first else { return nil }
            if let ref = normalizeElementRef(first) {
                let label = args.dropFirst().joined(separator: " ")
                return .point(elementRef: ref, x: nil, y: nil, label: label.isEmpty ? nil : label)
            }
            if args.count >= 2, let x = Double(args[0]), let y = Double(args[1]) {
                let label = args.dropFirst(2).joined(separator: " ")
                return .point(elementRef: nil, x: x, y: y, label: label.isEmpty ? nil : label)
            }
            return nil

        case "highlight", "box":
            guard let first = args.first else { return nil }
            if let ref = normalizeElementRef(first) {
                let label = args.dropFirst().joined(separator: " ")
                return .highlight(elementRef: ref, rect: nil, label: label.isEmpty ? nil : label)
            }
            if args.count >= 4,
               let x = Double(args[0]), let y = Double(args[1]),
               let w = Double(args[2]), let h = Double(args[3]),
               w > 0, h > 0 {
                let label = args.dropFirst(4).joined(separator: " ")
                return .highlight(
                    elementRef: nil,
                    rect: ScreenRect(x: x, y: y, width: w, height: h),
                    label: label.isEmpty ? nil : label
                )
            }
            return nil

        case "circle":
            guard let first = args.first else { return nil }
            if let ref = normalizeElementRef(first) {
                let label = args.dropFirst().joined(separator: " ")
                return .circle(elementRef: ref, x: nil, y: nil, radius: 26, label: label.isEmpty ? nil : label)
            }
            if args.count >= 3,
               let x = Double(args[0]), let y = Double(args[1]), let r = Double(args[2]), r > 0 {
                let label = args.dropFirst(3).joined(separator: " ")
                return .circle(elementRef: nil, x: x, y: y, radius: r, label: label.isEmpty ? nil : label)
            }
            return nil

        case "arrow":
            guard args.count >= 4,
                  let x1 = Double(args[0]), let y1 = Double(args[1]),
                  let x2 = Double(args[2]), let y2 = Double(args[3]) else {
                return nil
            }
            // Reject degenerate zero-length arrows (matching Freefall's Guide safety check).
            guard hypot(x2 - x1, y2 - y1) >= 4 else { return nil }
            let label = args.dropFirst(4).joined(separator: " ")
            return .arrow(
                from: ScreenPoint(x: x1, y: y1),
                to: ScreenPoint(x: x2, y: y2),
                label: label.isEmpty ? nil : label
            )

        default:
            return nil
        }
    }

    /// Normalizes `#5` or `e5` into canonical `e5`.
    public static func normalizeElementRef(_ token: String) -> String? {
        let lower = token.lowercased()
        if lower.hasPrefix("e"), let num = Int(lower.dropFirst()), num > 0 {
            return "e\(num)"
        }
        if lower.hasPrefix("#"), let num = Int(lower.dropFirst()), num > 0 {
            return "e\(num)"
        }
        return nil
    }

    /// Parses chords like `cmd+shift+p`, `ctrl+tab`, `enter`.
    public static func parseKeyChord(_ spec: String) -> (key: String, modifiers: [String])? {
        let parts = spec
            .split(separator: "+")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        guard let lastKey = parts.last else { return nil }
        let modSet: Set<String> = ["cmd", "command", "meta", "ctrl", "control", "alt", "opt", "option", "shift"]
        let mods = Array(parts.dropLast()).filter { modSet.contains($0) }
        guard mods.count == parts.count - 1 else { return nil }
        return (key: lastKey, modifiers: mods)
    }

    /// Shell-like tokenizer respecting double-quoted strings with `\"` escapes.
    public static func tokenize(_ line: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        var escaped = false

        for ch in line {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inQuotes {
                escaped = true
                continue
            }
            if ch == "\"" {
                inQuotes.toggle()
                continue
            }
            if ch.isWhitespace && !inQuotes {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }
            current.append(ch)
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }
}

/// Incremental streaming buffer that yields parsed `DesktopCommandLine` entries
/// the instant each newline arrives from a streaming LLM response.
public struct DesktopDSLStreamBuffer: Sendable {
    private var pending = ""

    public init() {}

    public mutating func append(_ chunk: String) -> [DesktopCommandLine] {
        pending.append(chunk)
        var emitted: [DesktopCommandLine] = []
        while let newlineIdx = pending.firstIndex(of: "\n") {
            let line = String(pending[..<newlineIdx])
            pending.removeSubrange(...newlineIdx)
            if let cmd = DesktopDSLParser.parseLine(line) {
                emitted.append(cmd)
            }
        }
        return emitted
    }

    public mutating func finish() -> [DesktopCommandLine] {
        let rest = pending
        pending = ""
        if let cmd = DesktopDSLParser.parseLine(rest) {
            return [cmd]
        }
        return []
    }
}

/// Closed-loop AX state verifier comparing pre-action and post-action snapshots
/// so the agent knows whether an action actually changed the UI (`done_proof` lite).
public struct AXSnapshotDiff: Equatable, Sendable {
    public let changed: Bool
    public let summary: String

    public init(changed: Bool, summary: String) {
        self.changed = changed
        self.summary = summary
    }

    public static func compare(before: AXTreeSnapshot, after: AXTreeSnapshot) -> AXSnapshotDiff {
        var changes: [String] = []
        if before.bundleIdentifier != after.bundleIdentifier {
            changes.append("frontmost app switched to \(after.appName)")
        }
        if before.windowTitle != after.windowTitle {
            changes.append("window title changed to \"\(after.windowTitle)\"")
        }
        let beforeFocus = before.elements.first(where: \.isFocused)
        let afterFocus = after.elements.first(where: \.isFocused)
        if beforeFocus?.title != afterFocus?.title || beforeFocus?.role != afterFocus?.role {
            let label = afterFocus?.title.isEmpty == false ? afterFocus!.title : (afterFocus?.role ?? "none")
            changes.append("focus moved to \(label)")
        }
        let beforeSet = Set(before.elements.map { "\($0.role)|\($0.title)|\($0.isEnabled)" })
        let afterSet = Set(after.elements.map { "\($0.role)|\($0.title)|\($0.isEnabled)" })
        let added = afterSet.subtracting(beforeSet).count
        let removed = beforeSet.subtracting(afterSet).count
        if added > 0 || removed > 0 {
            changes.append("AX elements +\(added)/-\(removed)")
        }
        if changes.isEmpty {
            return AXSnapshotDiff(changed: false, summary: "No observable AX UI change")
        }
        return AXSnapshotDiff(changed: true, summary: changes.joined(separator: "; "))
    }
}
