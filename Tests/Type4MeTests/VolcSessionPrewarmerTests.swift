import XCTest
@testable import Type4Me

final class VolcSessionPrewarmerTests: XCTestCase {
    override func tearDown() {
        VolcSessionPrewarmer.invalidateAll()
        super.tearDown()
    }

    func testCustomConfigurationIsNeverReplacedByPrewarmedSession() {
        var options = ASRRequestOptions()
        options.customURLSessionConfiguration = URLSessionConfiguration.ephemeral
        let (first, firstPrewarmed) = VolcSessionPrewarmer.acquireSession(options: options)
        let (second, secondPrewarmed) = VolcSessionPrewarmer.acquireSession(options: options)
        XCTAssertFalse(firstPrewarmed)
        XCTAssertFalse(secondPrewarmed)
        XCTAssertFalse(first === second)
        first.invalidateAndCancel()
        second.invalidateAndCancel()
    }

    func testFailedWarmUpLeavesNoSessionToHandOff() async {
        // Nothing listens on port 1; the HEAD probe fails and the session is dropped.
        let endpoint = URL(string: "http://127.0.0.1:1/")!
        await VolcSessionPrewarmer.warmUp(bypassProxy: false, endpoint: endpoint)
        let (session, prewarmed) = VolcSessionPrewarmer.acquireSession(options: ASRRequestOptions())
        XCTAssertFalse(prewarmed)
        session.invalidateAndCancel()
    }

    func testAcquireWithoutWarmUpCreatesFreshSession() {
        let (first, firstPrewarmed) = VolcSessionPrewarmer.acquireSession(options: ASRRequestOptions())
        let (second, secondPrewarmed) = VolcSessionPrewarmer.acquireSession(options: ASRRequestOptions())
        XCTAssertFalse(firstPrewarmed)
        XCTAssertFalse(secondPrewarmed)
        XCTAssertFalse(first === second)
        first.invalidateAndCancel()
        second.invalidateAndCancel()
    }
}
