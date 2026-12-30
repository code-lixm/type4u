import XCTest
@testable import Type4Me
import Type4MeTransferCore

final class VocabularyHintBuilderTests: XCTestCase {
    func testSnippetTargetsComeFirstAndDeduplicate() {
        let snippets = [
            SnippetRule(trigger: "一宿", replacement: "issue"),
            SnippetRule(trigger: "一休", replacement: "issue"),
            SnippetRule(trigger: "非球", replacement: "feature"),
        ]
        let hints = VocabularyHintBuilder.hints(for: "", snippets: snippets, hotwords: [])
        XCTAssertEqual(hints, ["issue", "feature"])
    }

    func testHotwordMatchedByNearPronunciationIsAdded() {
        // 一宿 vs 一秀: near homophones (xiu), so the hotword 一秀 is offered.
        let hotwords = ["一秀", "完全无关的词"]
        let hints = VocabularyHintBuilder.hints(for: "一宿", snippets: [], hotwords: hotwords)
        XCTAssertTrue(hints.contains("一秀"))
        XCTAssertFalse(hints.contains("完全无关的词"))
    }

    func testHintsAreBounded() {
        let snippets = (0..<40).map { SnippetRule(trigger: "t\($0)", replacement: "word\($0)") }
        let hints = VocabularyHintBuilder.hints(for: "", snippets: snippets, hotwords: [])
        XCTAssertLessThanOrEqual(hints.count, VocabularyHintBuilder.maxHints)
        XCTAssertEqual(hints.count, VocabularyHintBuilder.maxSnippetHints)
    }

    func testHotwordIndexCacheSurvivesRepeatedCallsAndInvalidates() {
        let hotwords = ["一秀", "完全无关的词"]
        XCTAssertEqual(
            VocabularyHintBuilder.hints(for: "一宿", snippets: [], hotwords: hotwords),
            ["一秀"]
        )
        XCTAssertEqual(
            VocabularyHintBuilder.hints(for: "一宿", snippets: [], hotwords: hotwords),
            ["一秀"]
        )
        VocabularyHintBuilder.invalidateCache()
        XCTAssertEqual(
            VocabularyHintBuilder.hints(for: "一宿", snippets: [], hotwords: hotwords),
            ["一秀"]
        )
        // A different hotword list must not reuse the previous index.
        XCTAssertEqual(
            VocabularyHintBuilder.hints(for: "一宿", snippets: [], hotwords: ["一修"]),
            ["一修"]
        )
    }
}
