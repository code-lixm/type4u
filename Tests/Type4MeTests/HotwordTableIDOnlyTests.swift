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
