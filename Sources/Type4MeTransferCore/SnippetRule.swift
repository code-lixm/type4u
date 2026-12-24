import Foundation

/// One snippet rule as stored on disk and synced between Mac and iPhone: speech
/// matching `trigger` becomes `replacement`. `match` picks how the trigger
/// matches; nil keeps the literal, case- and space-insensitive match.
public struct SnippetRule: Codable, Equatable, Hashable, Sendable {
    public var trigger: String
    public var replacement: String
    /// nil for a literal rule; a `Pinyin.Options.spec` such as `pinyin` for a pinyin rule.
    public var match: String?

    public init(trigger: String, replacement: String, match: String? = nil) {
        self.trigger = trigger
        self.replacement = replacement
        self.match = match
    }

    enum CodingKeys: String, CodingKey {
        case trigger
        case replacement
        case match
    }
    /// The replacement text under the name the older tuple-based call sites use.
    public var value: String {
        get { replacement }
        set { replacement = newValue }
    }
    /// Pinyin options this rule matches with, or nil for a literal rule.
    public var pinyinOptions: Pinyin.Options? {
        guard let match else { return nil }
        return Pinyin.Options(spec: match)
    }
    /// True when the rule matches by pinyin rather than literally.
    public var isPinyin: Bool { pinyinOptions != nil }
    /// True when the trigger parses as something a pinyin rule can match.
    public var hasUsablePinyinTrigger: Bool {
        Pinyin.triggerSyllables(trigger) != nil
    }
}
