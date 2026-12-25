import XCTest
import Type4MeTransferCore
@testable import Type4Me

/// #467. A pinyin rule matches characters of the same sound, at the precision
/// and word scope the user chose, and leaves other words alone.
final class PinyinSnippetTests: XCTestCase {
    private func apply(_ rules: [Type4MeTransferPayload.Snippet], to text: String) -> String {
        SnippetPattern.apply(rules, to: text)
    }
    private func rule(_ trigger: String, _ match: String, _ replacement: String = "issue") -> Type4MeTransferPayload.Snippet {
        .init(trigger: trigger, replacement: replacement, match: match)
    }
    func testDefaultPinyinRuleIsToneAndWholeWord() {
        let options = Pinyin.Options(spec: SnippetPattern.pinyinMatch)
        XCTAssertEqual(options, Pinyin.Options(precision: .tone, wholeWord: true))
    }
    func testTonePrecisionMatchesSameToneHomophones() {
        // 医校 yī xiào, 一笑 yī xiào, 衣笑 yī xiào: same syllable and tone.
        let r = rule("医校", "pinyin")
        for heard in ["医校", "一笑", "衣笑"] {
            XCTAssertEqual(apply([r], to: "这个\(heard)怎么样"), "这个issue怎么样", heard)
        }
        XCTAssertEqual(apply([r], to: "这个一小怎么样"), "这个一小怎么样", "a different tone is not matched")
        XCTAssertEqual(apply([r], to: "这个医学怎么样"), "这个医学怎么样", "xue is a different final")
    }
    func testSoundPrecisionIgnoresTone() {
        let r = rule("医校", "pinyin:sound")
        // All yi-xiao characters, whatever the tone.
        for heard in ["医校", "一笑", "一小", "艺校", "贻笑", "衣笑"] {
            XCTAssertEqual(apply([r], to: "这个\(heard)怎么样"), "这个issue怎么样", heard)
        }
        XCTAssertEqual(apply([r], to: "这个医学怎么样"), "这个医学怎么样", "xue is a different final")
        XCTAssertEqual(apply([r], to: "这个银行怎么样"), "这个银行怎么样")
    }
    func testInitialPrecisionWidensToWholeInitial() {
        // 医校 is y-x; 医学, 英雄 and 音效 all begin with the same initials.
        let r = rule("医校", "pinyin:initial")
        for heard in ["医校", "医学", "英雄", "音效"] {
            XCTAssertEqual(apply([r], to: "这个\(heard)怎么样"), "这个issue怎么样", heard)
        }
        XCTAssertEqual(apply([r], to: "这个手机怎么样"), "这个手机怎么样")
    }
    func testFinalPrecisionMatchesOnlyFinal() {
        // 医校 finals i, iao; 一笑 shares them, 医学 xue does not.
        let r = rule("医校", "pinyin:final")
        XCTAssertEqual(apply([r], to: "这个一笑怎么样"), "这个issue怎么样")
        XCTAssertEqual(apply([r], to: "这个医学怎么样"), "这个医学怎么样")
    }
    func testWholeWordKeepsLongerWordsIntact() {
        let whole = rule("一笑", "pinyin")
        XCTAssertEqual(apply([whole], to: "一笑点"), "一笑点", "a match cutting a longer word in half does not fire")
        let any = rule("一笑", "pinyin:tone:any")
        XCTAssertEqual(apply([any], to: "一笑点"), "issue点", "any allows matching inside a longer word")
    }
    func testPinyinTypedTriggerIsAccepted() {
        let r = rule("yi xiao", "pinyin:sound")
        XCTAssertEqual(apply([r], to: "这个医校怎么样"), "这个issue怎么样")
        let numbered = rule("yi1 xiao4", "pinyin")
        XCTAssertEqual(apply([numbered], to: "这个一笑怎么样"), "这个issue怎么样")
    }
    func testLatinTriggerNeverMatchesUnderPinyin() {
        let r = rule("Jason", "pinyin", "JSON")
        XCTAssertEqual(apply([r], to: "用 jason 写"), "用 jason 写", "pinyin only covers Chinese")
    }
    func testLiteralRuleStillWorks() {
        let r = Type4MeTransferPayload.Snippet(trigger: "Jason", replacement: "JSON")
        XCTAssertEqual(apply([r], to: "用 Jason 写"), "用 JSON 写")
    }
    func testPinyinRuleWireFormatDecodes() throws {
        let json = #"{"t":"医校","r":"issue","m":"pinyin:sound"}"#
        let snippet = try JSONDecoder().decode(Type4MeTransferPayload.Snippet.self, from: Data(json.utf8))
        XCTAssertEqual(snippet.match, "pinyin:sound")
        let encoded = try JSONEncoder().encode(snippet)
        XCTAssertTrue(String(decoding: encoded, as: UTF8.self).contains(#""m":"pinyin:sound""#))
    }
    /// The recognizer writes the word it heard, not the word a rule was typed
    /// with: 一休 and 一宿 are read differently by the system transform, so the
    /// common reading alone left the rule silent exactly when it was needed.
    func testRuleMatchesAnotherReadingOfTheSameCharacter() {
        let rules = [rule("一休", "pinyin:sound")]
        XCTAssertEqual(apply(rules, to: "一宿一宿一宿"), "issue", "the same word said back to back is written once")
        XCTAssertEqual(apply(rules, to: "一宿和一宿"), "issue和issue", "two separate words stay two")
        XCTAssertEqual(apply(rules, to: "这个一修还没关"), "这个issue还没关")
    }
    /// A character with several readings matches either of them, and still does
    /// not match a word of another sound.
    /// Rules a user added one at a time to undo the recognizer's choice of
    /// Chinese spelling for an English word become one pinyin rule, so the next
    /// spelling the recognizer picks is covered too.
    func testHomophoneRulesCollapseIntoOnePinyinRule() {
        let rules = [
            SnippetRule(trigger: "音效", replacement: "issue"),
            SnippetRule(trigger: "一小", replacement: "issue"),
            SnippetRule(trigger: "一笑", replacement: "issue"),
            SnippetRule(trigger: "医学", replacement: "issue"),
            SnippetRule(trigger: "废弃", replacement: "feature"),
            SnippetRule(trigger: "Neural", replacement: "你有"),
        ]
        let collapsed = SnippetStorage.collapsingHomophones(rules)
        // 一小 and 一笑 are the same sound and now one rule; 音效 (yin-xiao) and
        // 医学 (yi-xue) are other sounds, so each keeps its own rule and widens.
        XCTAssertEqual(collapsed.map(\.trigger), ["音效", "一小", "医学", "废弃", "Neural"])
        XCTAssertEqual(collapsed.map(\.replacement), ["issue", "issue", "issue", "feature", "你有"])
        XCTAssertTrue(collapsed[0].isPinyin, "a Chinese spelling of an English word matches its sound")
        XCTAssertEqual(collapsed[1].match, Pinyin.Options(precision: .near, wholeWord: true).spec)
        XCTAssertFalse(collapsed[4].isPinyin, "a Chinese-to-Chinese rule is left exactly as it was")
    }
    func testCollapsedRulesStillApplyToEverySpelling() {
        let collapsed = SnippetStorage.collapsingHomophones([
            SnippetRule(trigger: "医校", replacement: "issue"),
            SnippetRule(trigger: "医学", replacement: "issue"),
        ])
        let snippets = collapsed.map { Type4MeTransferPayload.Snippet(trigger: $0.trigger, replacement: $0.replacement, match: $0.match) }
        XCTAssertEqual(SnippetPattern.apply(snippets, to: "这个贻笑怎么样"), "这个issue怎么样")
        XCTAssertEqual(SnippetPattern.apply(snippets, to: "这个医学怎么样"), "这个issue怎么样")
        XCTAssertEqual(SnippetPattern.apply(snippets, to: "还有一修"), "还有一修", "another sound is a different word")
    }
    /// A character with several readings matches either of them, and still does
    /// not match a word of another sound.
    func testAPolyphonicCharacterMatchesEitherReading() {
        let rules = [rule("银行", "pinyin:sound", "bank")]
        XCTAssertEqual(apply(rules, to: "去银行办事"), "去bank办事")
        XCTAssertEqual(apply([rule("行", "pinyin:sound:any", "row")], to: "这一行走不通"), "这一row走不通")
    }
    /// Near sound folds the pairs Mandarin speakers mix: zh/z, n/l, and the
    /// nasal endings -n/-ng. Ordinary homophones keep working, and a different
    /// head or tail still refuses.
    func testNearPrecisionCoversCommonlyConfusedSounds() {
        let r = rule("真理", "pinyin:near")
        for heard in ["真理", "整理", "证理", "真力"] {
            XCTAssertEqual(apply([r], to: "这个\(heard)怎么样"), "这个issue怎么样", heard)
        }
        XCTAssertEqual(apply([r], to: "这个地理怎么样"), "这个地理怎么样", "l- is not zh-")
        let nan = rule("南方", "pinyin:near")
        for heard in ["南方", "兰方", "蓝方", "男方"] {
            XCTAssertEqual(apply([nan], to: "去\(heard)"), "去issue", heard)
        }
    }
}
