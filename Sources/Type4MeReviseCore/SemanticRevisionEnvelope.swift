import Foundation

/// Envelope the single LLM call returns when revision context is available:
/// either the ordinary dictation text (`dictate`) or the rewritten previous
/// text (`revise`). Plain-text model output parses to nil and is treated as
/// ordinary dictation, so the old behaviour stays intact.
public struct SemanticRevisionEnvelope: Equatable, Sendable {
    public enum Action: String, Equatable, Sendable {
        case dictate
        case revise
        case undo
    }

    public let action: Action
    public let text: String

    public init(action: Action, text: String) {
        self.action = action
        self.text = text
    }

    /// Parses a model response. Accepts optional code fences and extra prose
    /// around the JSON object, and tolerates common key aliases.
    public static func parse(_ raw: String) -> SemanticRevisionEnvelope? {
        guard let start = raw.firstIndex(of: "{"),
              let end = raw.lastIndex(of: "}"),
              start < end else { return nil }
        let slice = String(raw[start...end])
        guard let data = slice.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        guard let rawAction = (object["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let action = Action(rawValue: rawAction) else { return nil }
        let textKeys = ["text", "result", "revised_text", "content"]
        var text = ""
        for key in textKeys {
            if let value = object[key] as? String {
                text = value
                break
            }
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return SemanticRevisionEnvelope(action: action, text: text)
    }

    /// Prompt section appended when a recently injected text may be revised.
    public static func promptSection(previousText: String, useChinesePrompt: Bool = true) -> String {
        if !useChinesePrompt {
            return """
            # Inline Revision Check (Trigger ONLY on Explicit Correction)
            <previous_text>\(previousText)</previous_text>
            Rules: ONLY when this utterance explicitly corrects, replaces, edits, or deletes part of `<previous_text>`, return:
            {"action":"revise","text":"the complete revised previous text"}
            When explicitly asking to undo the previous revision, return: {"action":"undo","text":"undo"}
            If this utterance is a new topic, follow-up question, or uncertain, polish it normally as new dictation and return:
            {"action":"dictate","text":"polished new utterance"}
            Output ONE valid JSON line only with no extra text.
            """
        }
        return """
        # 改口判定（仅在明确修改前文时触发）
        <previous_text>\(previousText)</previous_text>
        规则：只有本次口述**明确**在纠正、替换、删改上一段 `<previous_text>` 中的错字或内容时，才输出：
        {"action":"revise","text":"修改后的完整前文"}
        明确要求撤销上次修改时输出：{"action":"undo","text":"undo"}
        若本次口述是新话题、顺着前文继续提问/补充需求，或无法确定，一律按新内容正常整理并输出：
        {"action":"dictate","text":"整理后的本次内容"}
        仅输出一行合法 JSON，不要任何其它文字。
        """
    }
}
