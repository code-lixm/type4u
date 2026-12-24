import XCTest
@testable import Type4Me

/// #466. Tencent's table ID is sent with recognition instead of the inline
/// temporary list, and the batch task uses the same ID.
final class TencentHotwordTableTests: XCTestCase {
    private func makeConfig() -> TencentASRConfig {
        TencentASRConfig(credentials: [
            "secretId": "AKIDtest",
            "secretKey": "secret",
            "appId": "1250000000",
        ])!
    }
    func testBatchTaskUsesHotwordIdWhenTableIsSet() throws {
        let transcriber = TencentRecTaskTranscriber()
        var options = ASRRequestOptions()
        options.hotwords = ["Claude", "Type4Me"]
        options.boostingTableID = "vocab-123"
        let request = try transcriber.makeRequest(pcmData: Data([0, 1, 2]), config: makeConfig(), options: options)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        XCTAssertEqual(body["HotwordId"] as? String, "vocab-123")
        XCTAssertNil(body["HotwordList"], "a table replaces the inline list")
    }
    func testBatchTaskFallsBackToInlineListWithoutTable() throws {
        let transcriber = TencentRecTaskTranscriber()
        var options = ASRRequestOptions()
        options.hotwords = ["Claude"]
        let request = try transcriber.makeRequest(pcmData: Data([0, 1, 2]), config: makeConfig(), options: options)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        XCTAssertNil(body["HotwordId"])
        XCTAssertNotNil(body["HotwordList"])
    }
    func testProviderReportsMissingCredentialsWithAHint() {
        let provider = TencentHotwordTableProvider()
        XCTAssertFalse(provider.credentialsHint.isEmpty)
        XCTAssertFalse(provider.consoleHint.isEmpty)
    }
}
