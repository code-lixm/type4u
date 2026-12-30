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
    public static func promptSection(previousText: String) -> String {
        """
        # 这次口述可能是在修改上一段已输入的内容
        下面 <previous_text> 是你在当前输入框刚插入的上一段内容。如果本次口述是在指出它哪里识别错了、应该换成什么、删掉某句或调整某个词，只输出一行 JSON，不要任何其它文字：
        {"action":"revise","text":"修改后的完整前文"}
        如果本次口述是在要求撤销上一次修改，只输出：
        {"action":"undo","text":"undo"}
        如果本次口述是新内容，或者你不能确定它是在修改前文，按上面的规则正常整理本次口述，只输出一行 JSON：
        {"action":"dictate","text":"整理后的本次内容"}
        <previous_text>\(previousText)</previous_text>
        """
    }
}
