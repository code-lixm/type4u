import XCTest
@testable import Type4Me

/// #466. With a table ID set, a request names the table and carries no words.
final class HotwordTableIDOnlyTests: XCTestCase {
    private func body(_ options: ASRRequestOptions) -> String {
        String(decoding: VolcProtocol.buildClientRequest(uid: "test-uid", options: options), as: UTF8.self)
    }
    func testWordsAreSentOnlyWithoutATable() {
        var options = ASRRequestOptions()
        options.hotwords = ["一休", "Type4Me"]
        let inline = body(options)
        XCTAssertTrue(inline.contains("\"context\""), "no table: the words themselves go with the request")
        XCTAssertFalse(inline.contains("boosting_table_id"))
    }
    func testTableIDReplacesTheWords() {
        var options = ASRRequestOptions()
        options.hotwords = ["一休", "Type4Me"]
        options.boostingTableID = "ctx-abc123"
        let withTable = body(options)
        XCTAssertTrue(withTable.contains("boosting_table_id"))
        XCTAssertFalse(withTable.contains("\"context\""), "the table already holds the words")
        for word in options.hotwords {
            XCTAssertFalse(withTable.contains(word), "\(word) must not be uploaded again")
        }
        XCTAssertEqual(VolcProtocol.hotwordLogSummary(options: options, twoPass: true),
                       "field=corpus.boosting_table_id inline=0 configured=2")
    }
}

final class VolcTableWeightTests: XCTestCase {
    /// A Latin word goes up with the maximum weight; a Chinese one keeps the
    /// server's default. Tested on the string the upload actually sends.
    func testLatinWordsAreWeightedForUpload() {
        let content = VolcBoostingTableManager.fileContent(for: ["issue", "Type4Me", "一宿", "贝斯URL"])
        XCTAssertEqual(content, "issue|10\nType4Me|10\n一宿\n贝斯URL|10")
    }
    /// Longer Chinese terms get a mid weight; short everyday words keep the
    /// server default so the table is not diluted.
    func testLongChineseTermsGetMidWeight() {
        XCTAssertEqual(VolcBoostingTableManager.weight(for: "智能感知输入法"), 6)
        XCTAssertEqual(VolcBoostingTableManager.weight(for: "一宿"), nil)
        XCTAssertEqual(VolcBoostingTableManager.weight(for: "v2版本"), 10)
        XCTAssertNil(VolcBoostingTableManager.weight(for: "  "))
    }
}
