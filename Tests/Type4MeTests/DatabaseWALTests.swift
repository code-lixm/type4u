import XCTest
@testable import Type4Me

final class DatabaseWALTests: XCTestCase {
    func testHistoryStoreEnablesWAL() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("type4me-wal-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(path: dir.appendingPathComponent("history.db").path)
        let mode = await store.currentJournalMode()
        XCTAssertEqual(mode.lowercased(), "wal")
    }
}
