import Foundation

/// Recognizes a spoken dictation that is really an instruction to fix the text
/// that was just injected ("把张三改成李四", "不是明天，是后天", "change foo to bar").
///
/// Routing has to be deterministic and free of an extra LLM call, so this is a
/// pure string classifier. It only decides *whether* the utterance is a
/// correction command; the actual rewrite is left to the revise pipeline, which
/// receives the whole instruction verbatim.
public enum DictationCorrectionIntent {
    public enum Category: String, Sendable {
        case replace
        case negate
        case assert
        case delete
        case insert
        case format
        case rewrite
        case revert
    }

    public struct Match: Equatable, Sendable {
        public let category: Category
        public let patternID: String

        public init(category: Category, patternID: String) {
            self.category = category
            self.patternID = patternID
        }
    }

    /// A correction command is short. Longer dictation stays normal dictation
    /// even when it happens to contain a phrase like "改成".
    public static let maxInstructionCharacters = 160

    private struct Rule {
        let id: String
        let category: Category
        let pattern: String
        /// When set, the capture group must appear in the text being corrected;
        /// this keeps bare forms such as "X 改成 Y" from swallowing ordinary
        /// sentences that merely mention a change.
        let oldLiteralGroup: Int?
        /// A capture group that must appear in the text being corrected before
        /// the rule may fire (used by "不要 X" / "删掉 X" / "remove X").
        let targetLiteralGroup: Int?
    }

    private static let rules: [Rule] = [
        // MARK: format
        Rule(
            id: "cn.case",
            category: .format,
            pattern: #"^(?:把|将)?[，,\s]*(.+?)[，,\s]*(?:改成|换成|变成|改为|换成)?[，,\s]*(?:大写|小写|首字母大写|全大写|全小写)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.punct",
            category: .format,
            pattern: #"^(?:把|将)?[，,\s]*(.+?)[，,\s]*(?:加上|加个|加一个|补个|补上|改成|换成)[，,\s]*(?:句号|逗号|问号|感叹号|冒号|分号|括号|引号|空格|换行|回车|标点)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.punct.verb",
            category: .format,
            pattern: #"^(?:加上|加个|加一个|补个|补上)[，,\s]*(?:句号|逗号|问号|感叹号|冒号|分号|括号|引号|空格|换行|回车|标点)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.newline",
            category: .format,
            pattern: #"^(?:换行|另起一行|分段|加个换行)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        // MARK: replace
        Rule(
            id: "cn.ba.replace.scoped",
            category: .replace,
            pattern: #"^(?:把|将)[，,\s]*(.+?)[，,\s]*(?:里面的|里的|中的|当中的)[，,\s]*(.+?)[，,\s]*(?:改成|改为|换成|换为|替换成|替换为)[，,\s]*(.+)$"#,
            oldLiteralGroup: 2,
            targetLiteralGroup: 1
        ),
        Rule(
            id: "cn.ba.replace",
            category: .replace,
            pattern: #"^(?:把|将)[，,\s]*(.+?)[，,\s]*(?:改成|改为|换成|换为|改作|写作|写成|变成|替换成|替换为|转成|更正为|纠正为)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.bare.replace",
            category: .replace,
            pattern: #"^(.+?)[，,\s]*(?:改成|改为|换成|换为|改作|写成|替换成|替换为|转成)[，,\s]*(.+)$"#,
            oldLiteralGroup: 1,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.just.replace",
            category: .replace,
            pattern: #"^(?:改成|改为|换成|换为|写成|替换成|替换为)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        // MARK: negate
        Rule(
            id: "cn.not.is",
            category: .negate,
            pattern: #"^(?:不|不是|不是说|并不是|并非|不是那个|不是这样|不是这个)[，,\s]*(.+?)[，,\s]*(?:而是|是|应该是|应为|改成|换成|而是那个|是那个)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.is.not",
            category: .negate,
            pattern: #"^(?:是|应该是|应为|其实是|实际上是|正确的是|我要的是|用的是)[，,\s]*(.+?)[，,\s]*(?:不是|而不是|并非|不要|别用|不能用)[，,\s]*(?:那个)?[，,\s]*(.+)$"#,
            oldLiteralGroup: 2,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.x.not.y",
            category: .negate,
            pattern: #"^(.{1,12}?)[，,\s]*(?:不是|而不是|并非)[，,\s]*(?:那个)?[，,\s]*(.{1,12})$"#,
            oldLiteralGroup: 2,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.xwrong.is",
            category: .negate,
            pattern: #"^(.+?)[，,\s]*(?:不对|错了|写错了|打错了|识别错了|说错了|听错了|搞错了|弄错了)[，,\s]*[，,]?[，,\s]*(?:是|应该是|应为|改成|换成|而是)[，,\s]*(.+)$"#,
            oldLiteralGroup: 1,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.wrong.is",
            category: .assert,
            pattern: #"^(?:不对|错了|说错了|听错了|识别错了|打错了|写错了|搞错了|弄错了|我说错了|我打错了|应该是|其实应该是|其实是|实际上应该是)[，,\s]*[，,]?[，,\s]*(?:是|应该是|应为|而是|改成|换成)?[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.should.be",
            category: .assert,
            pattern: #"^(?:这里|这儿|这个|那个|它|这|那|这个地方|这一句|这个词|这个字|这一段|这段)?[，,\s]*(?:应该|应当|应)[，,\s]*(?:是|为|改成|换成|写成)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.correct.is",
            category: .assert,
            pattern: #"^(?:这里|这儿|这个|那个|它|这|那|这个地方)?[，,\s]*(?:正确(?:的)?|对(?:的)?)[，,\s]*(?:应该)?(?:是|为)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.is.actually",
            category: .assert,
            pattern: #"^(?:其实|实际上|事实上)[，,\s]*(?:是|应该是)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.i.said",
            category: .assert,
            pattern: #"^(?:我是说|我说的是|我说的其实是|我的意思是|我意思是|我讲的是|我指的是)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.sorry.is",
            category: .assert,
            pattern: #"^(?:不好意思|抱歉|对不起)[，,\s]*[，,]?[，,\s]*(?:是|应该是|我说的是)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.should.not",
            category: .assert,
            pattern: #"^(?:应该是|应当是|应为|应作)[，,\s]*(.+?)[，,\s]*(?:不是|而不是|并非)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        // MARK: delete
        Rule(
            id: "cn.ba.delete",
            category: .delete,
            pattern: #"^(?:把|将)[，,\s]*(.+?)[，,\s]*(?:删掉|删了|删除|去掉|去除|删了它|去掉它|删掉它|不要了|去掉吧|删了吧)$"#,
            oldLiteralGroup: 1,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.delete.verb",
            category: .delete,
            pattern: #"^(?:删掉|删除|去掉|去除|删了|别要|不要)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: 1
        ),
        Rule(
            id: "cn.this.delete",
            category: .delete,
            pattern: #"^(?:这(?:一)?(?:句|段|个词|个字|行|段话)?|那(?:一)?(?:句|段|个词|个字|行|段话)?)[，,\s]*(?:删掉|删了|删除|去掉|不要了)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.delete.all",
            category: .delete,
            pattern: #"^(?:全都删掉|全部删掉|整段删掉|整段删除|全部删除|全都删除|全部清除|都删了|全删掉|全部删了|全都去掉|全部去掉|全删除)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        // MARK: insert
        Rule(
            id: "cn.add",
            category: .insert,
            pattern: #"^(?:再|请|麻烦|帮我)?[，,\s]*(?:加上|加个|加一个|加一句|添加|补上|补一个|补个|插入|增加)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.add.around",
            category: .insert,
            pattern: #"^(?:在)?[，,\s]*(.+?)[，,\s]*(?:前面|后面|之前|之后|开头|结尾|末尾)[，,\s]*(?:加上|加个|加一个|加|补上|补一个|插入)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.add.position",
            category: .insert,
            pattern: #"^(?:开头|结尾|末尾|前面|后面)[，,\s]*(?:加上|加个|加一个|加|补上|补个)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        // MARK: rewrite / style
        Rule(
            id: "cn.style",
            category: .rewrite,
            pattern: #"^(?:把|将)?[，,\s]*(?:它|这段|这一句|这句|这段文字|这段话|上面|刚才那段|刚才那句)?[，,\s]*(?:改得|写得|变得|弄成)?[，,\s]*(?:(?:更)?(?:简洁|精简|简短|短|自然|口语化|正式|温和|礼貌|客气|详细|具体|清楚|通顺|顺)(?:一点|一些|些)?|改成列表|列成列表|编号列表|项目符号|分段|合并成一段|翻译成英文|翻译成中文|翻成英文|翻成中文|译成英文|译成中文|润色一下|润色|重新组织一下|换个说法|换种说法)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "cn.rewrite",
            category: .rewrite,
            pattern: #"^(?:重写|重写一下|重新写|重新写一下|重新生成|重新说一遍|再来一遍|再写一遍|改写|改写一下|修改一下|改一下|纠正一下|纠正|修正一下|修正|更正一下|更正)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        // MARK: revert
        Rule(
            id: "cn.revert",
            category: .revert,
            pattern: #"^(?:改回|改回成|换回|恢复成|恢复为|变回)[，,\s]*(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        // MARK: English
        Rule(
            id: "en.change",
            category: .replace,
            pattern: #"(?i)^(?:please\s+)?(?:change|replace|turn|convert)\s+(.+?)\s+(?:to|with|into)\s+(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "en.not",
            category: .negate,
            pattern: #"(?i)^(?:no,?[，,\s]*)?(?:it'?s|it is|that'?s)\s+(.+?)[，,\s]*,?[，,\s]*(?:not|instead of)\s+(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "en.should",
            category: .assert,
            pattern: #"(?i)^(?:it\s+)?(?:should|must)\s+be\s+(.+?)(?:[，,\s]*,?[，,\s]*not\s+(.+))?$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "en.actually",
            category: .assert,
            pattern: #"(?i)^(?:actually|sorry|no),?[，,\s]*(?:it'?s|i mean|i said|i meant)\s+(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "en.isay",
            category: .assert,
            pattern: #"(?i)^(?:i said|i meant|i mean)\s+(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "en.make",
            category: .rewrite,
            pattern: #"(?i)^make\s+(?:it|that)\s+(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "en.remove",
            category: .delete,
            pattern: #"(?i)^(?:please\s+)?(?:remove|delete|drop|cut)\s+(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: 1
        ),
        Rule(
            id: "en.add",
            category: .insert,
            pattern: #"(?i)^(?:please\s+)?(?:add|insert|append|put)\s+(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "en.case",
            category: .format,
            pattern: #"(?i)^(?:make\s+it\s+|use\s+)?(?:capitalize|uppercase|lowercase)\s+(.+)$"#,
            oldLiteralGroup: nil,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "en.xshould",
            category: .replace,
            pattern: #"(?i)^(.+?)\s+should\s+be\s+(.+)$"#,
            oldLiteralGroup: 1,
            targetLiteralGroup: nil
        ),
        Rule(
            id: "en.xwrong",
            category: .replace,
            pattern: #"(?i)^(.+?)\s+(?:is\s+wrong|is\s+incorrect|was\s+wrong)[，,\s]*,?[，,\s]*(?:it'?s|it should be|should be|use)\s+(.+)$"#,
            oldLiteralGroup: 1,
            targetLiteralGroup: nil
        ),
    ]

    private static let compiledRules: [(rule: Rule, regex: NSRegularExpression)] = {
        rules.compactMap { rule in
            guard let regex = try? NSRegularExpression(pattern: rule.pattern) else { return nil }
            return (rule, regex)
        }
    }()

    /// Returns the first matching rule, or nil when the utterance is ordinary
    /// dictation. `targetText` is the text the correction would apply to; when
    /// provided, ambiguous rules additionally require their literal to be present
    /// in it.
    public static func match(_ text: String, targetText: String? = nil) -> Match? {
        let normalized = normalize(text)
        guard !normalized.isEmpty,
              normalized.count <= maxInstructionCharacters
        else { return nil }

        let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        let targetProjection = targetText.map { $0.filter { !$0.isWhitespace } }

        for (rule, regex) in compiledRules {
            guard let match = regex.firstMatch(in: normalized, range: range) else { continue }
            if let group = rule.targetLiteralGroup,
               let targetProjection {
                let literal = capture(group, in: match, of: normalized)
                guard let literal, !literal.isEmpty,
                      containsLiteral(literal, in: targetProjection)
                else { continue }
            }
            if let group = rule.oldLiteralGroup,
               let targetProjection {
                let literal = capture(group, in: match, of: normalized)
                guard let literal, !literal.isEmpty,
                      containsLiteral(literal, in: targetProjection)
                else { continue }
            }
            return Match(category: rule.category, patternID: rule.id)
        }
        return nil
    }

    public static func isCorrectionInstruction(_ text: String, targetText: String? = nil) -> Bool {
        match(text, targetText: targetText) != nil
    }

    // MARK: - Normalization

    private static let leadingFillers: [String] = [
        "嗯", "啊", "呃", "请", "麻烦", "帮我", "帮忙", "please",
    ]

    private static func normalize(_ text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Drop a single trailing punctuation mark or particle chain.
        let punctuation = CharacterSet(charactersIn: "。，,.!！?？~～…；;：:")
        trimmed = trimmed.trimmingCharacters(in: punctuation)
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)

        var changed = true
        var safety = 0
        while changed && safety < 4 {
            changed = false
            safety += 1
            for filler in leadingFillers {
                if trimmed.lowercased().hasPrefix(filler), trimmed.count > filler.count {
                    let candidate = String(trimmed.dropFirst(filler.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !candidate.isEmpty {
                        trimmed = candidate
                        changed = true
                        break
                    }
                }
            }
        }

        for politeness in ["谢谢", "谢谢你", "谢谢啊", "麻烦了", "辛苦了"] where trimmed.hasSuffix(politeness) {
            let remainder = String(trimmed.dropLast(politeness.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: punctuation)
            guard remainder.count >= 4 else { continue }
            trimmed = remainder
            break
        }
        trimmed = trimmed.trimmingCharacters(in: punctuation)
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func capture(_ group: Int, in match: NSTextCheckingResult, of text: String) -> String? {
        guard group < match.numberOfRanges, let range = Range(match.range(at: group), in: text) else {
            return nil
        }
        return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containsLiteral(_ literal: String, in target: String) -> Bool {
        let cleaned = literal.filter { !$0.isWhitespace }
        guard !cleaned.isEmpty else { return false }
        if target.contains(cleaned) { return true }
        // Case-insensitive fallback for Latin literals.
        if cleaned.unicodeScalars.allSatisfy({ $0.value < 0x80 }) {
            if target.range(of: cleaned, options: .caseInsensitive) != nil { return true }
        }
        // Number spelling differences: the ASR writes "8 个" while the user says
        // "八个" (or the reverse), so compare both sides in canonical digits.
        let canonicalLiteral = canonicalDigits(cleaned)
        let canonicalTarget = canonicalDigits(target)
        if canonicalTarget.contains(canonicalLiteral) { return true }
        return false
    }

    /// Maps CJK numerals to ASCII digits so "八个" and "8个" compare equal.
    private static func canonicalDigits(_ text: String) -> String {
        let map: [Character: Character] = [
            "零": "0", "一": "1", "二": "2", "两": "2", "三": "3", "四": "4",
            "五": "5", "六": "6", "七": "7", "八": "8", "九": "9",
        ]
        return String(text.map { map[$0] ?? $0 })
    }
}
