import Foundation

/// How a snippet trigger matches dictated text, shared by the Mac and the
/// iPhone so a synced rule behaves the same on both.
public enum SnippetPattern {
    /// Legacy shorthand for a default pinyin rule (`Pinyin.Options().spec`).
    public static let pinyinMatch = "pinyin"

    /// Builds a regex that matches the trigger case-insensitively and space-insensitively.
    /// Strips all whitespace from trigger, then inserts `\s*` between each character.
    /// Uses ASCII-only word boundaries (not `\b`) so CJK/Latin boundaries work correctly.
    public static func flexPattern(for trigger: String) -> String {
        let chars = trigger.filter { !$0.isWhitespace }
        guard !chars.isEmpty else { return NSRegularExpression.escapedPattern(for: trigger) }
        let core = chars.map { NSRegularExpression.escapedPattern(for: String($0)) }
            .joined(separator: "\\s*")
        return "(?<![a-zA-Z0-9])" + core + "(?![a-zA-Z0-9])"
    }

    /// Runs the rules in order, each over the previous one's output, the way
    /// the Mac applies its global snippets.
    public static func apply(_ snippets: [Type4MeTransferPayload.Snippet], to text: String) -> String {
        snippets.reduce(text) { result, snippet in
            apply(snippet, to: result) ?? result
        }
    }

    /// Applies one rule to `text`; nil when the rule does not match.
    static func apply(_ snippet: Type4MeTransferPayload.Snippet, to text: String) -> String? {
        if let spec = snippet.match, let options = Pinyin.Options(spec: spec) {
            guard let rule = Pinyin.triggerSyllables(snippet.trigger) else { return nil }
            return Pinyin.Transcription.of(text).replacing(matching: rule, options: options, with: snippet.replacement)
        }
        guard let regex = try? NSRegularExpression(pattern: flexPattern(for: snippet.trigger), options: [.caseInsensitive])
        else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, range: range)
        guard !matches.isEmpty else { return nil }
        return replacingMatches(matches, in: text, with: snippet.replacement)
    }
    /// Rewrites every match, except two that touch: a trigger said twice in a
    /// row ("一宿一宿") is the same word, and "issueissue" is not.
    public static func replacingMatches(_ matches: [NSTextCheckingResult], in text: String, with replacement: String) -> String {
        var result = ""
        var cursor = text.startIndex
        var previousEnd: String.Index?
        for match in matches {
            guard let matched = Range(match.range, in: text) else { continue }
            result += text[cursor..<matched.lowerBound]
            if previousEnd != matched.lowerBound { result += replacement }
            previousEnd = matched.upperBound
            cursor = matched.upperBound
        }
        result += text[cursor...]
        return result
    }
}
