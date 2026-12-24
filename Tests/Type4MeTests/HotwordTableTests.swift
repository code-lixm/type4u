import XCTest
@testable import Type4Me
import Type4MeTransferCore

/// #466. Cloud hotword tables work the same way for every provider that offers
/// one, and the words that cannot go up are reported rather than silently dropped.
final class HotwordTableTests: XCTestCase {
    func testRegistryCoversProvidersWithPublicTableAPIs() {
        XCTAssertNotNil(HotwordTableRegistry.current(for: .volcano))
        XCTAssertNotNil(HotwordTableRegistry.current(for: .tencent))
        XCTAssertNotNil(HotwordTableRegistry.current(for: .bailian))
        XCTAssertNil(HotwordTableRegistry.current(for: .apple), "a provider with no table API has no entry")
    }
    func testEveryProviderHasALabelHintAndLimits() {
        for provider in [ASRProvider.volcano, .tencent, .bailian] {
            let table = HotwordTableRegistry.current(for: provider)
            XCTAssertNotNil(table)
            XCTAssertFalse(table?.tableKindName.isEmpty ?? true)
            XCTAssertFalse(table?.credentialsHint.isEmpty ?? true)
            XCTAssertFalse(table?.consoleHint.isEmpty ?? true)
        }
    }
    func testVolcanoLimitsMatchTheConsole() {
        let limits = HotwordTableRegistry.current(for: .volcano)?.limits
        XCTAssertEqual(limits?.maxWordsPerTable, 5000)
        XCTAssertEqual(limits?.maxWordLength, 10)
    }
    func testTencentLimitsMatchItsAPI() {
        let limits = HotwordTableRegistry.current(for: .tencent)?.limits
        XCTAssertEqual(limits?.maxWordsPerTable, 1000)
        XCTAssertEqual(limits?.maxWordLength, 10)
        XCTAssertEqual(limits?.supportsWeights, true)
    }
    func testFilterReportsWhyWordsAreLeftOut() {
        let words = ["Claude", "一个非常非常非常长的热词条目", "Type4Me；测试", "Claude", ""]
        let (accepted, rejected) = HotwordTableFilter.partition(words, maxLength: 10) { word in
            word.allSatisfy { $0.isLetter || $0.isNumber || $0.isWhitespace || $0.isCJKUnifiedIdeograph }
        }
        XCTAssertEqual(accepted, ["Claude"])
        XCTAssertEqual(rejected.count, 2)
        XCTAssertTrue(rejected.contains { $0.word == "Type4Me；测试" && $0.rejection != nil })
        XCTAssertTrue(rejected.allSatisfy { !$0.isAccepted })
    }
    func testCloudCompatibleReportMatchesAcceptedWords() {
        let accepted = HotwordStorage.loadCloudCompatible()
        XCTAssertEqual(HotwordStorage.cloudCompatibleReport().accepted, accepted)
    }
    func testErrorDescriptionNamesTheProviderAndTheHint() {
        let error = HotwordTableError.noCredentials(provider: "腾讯云", hint: "fill in keys")
        XCTAssertTrue(error.localizedDescription.contains("腾讯云"))
        XCTAssertTrue(error.localizedDescription.contains("fill in keys"))
    }
    func testTableIDStoreRoundTripsPerProvider() {
        defer { HotwordTableStore.setTableID("", for: .tencent) }
        HotwordTableStore.setTableID("  vocab-123  ", for: .tencent)
        XCTAssertEqual(HotwordTableStore.tableID(for: .tencent), "vocab-123")
        HotwordTableStore.setTableID("   ", for: .tencent)
        XCTAssertEqual(HotwordTableStore.tableID(for: .tencent), "")
    }
}

final class HotwordTableAutoSyncTests: XCTestCase {
    /// A local edit has to reach Volcengine's own manager as a pending change,
    /// otherwise it would see nothing to upload and keep the old table.
    @MainActor
    func testVolcanoEditIsMarkedDirtyForItsManager() async {
        let defaults = UserDefaults.standard
        let previousProvider = defaults.object(forKey: KeychainService.selectedASRProviderKey)
        let previousDirty = defaults.object(forKey: "tf_volcHotwordsDirty")
        defer {
            defaults.set(previousProvider, forKey: KeychainService.selectedASRProviderKey)
            defaults.set(previousDirty, forKey: "tf_volcHotwordsDirty")
        }
        defaults.set(ASRProvider.volcano.rawValue, forKey: KeychainService.selectedASRProviderKey)
        defaults.set(false, forKey: "tf_volcHotwordsDirty")
        await HotwordTableAutoSync.syncCurrentProvider()
        XCTAssertEqual(defaults.bool(forKey: "tf_volcHotwordsDirty"), true)
    }
    /// A provider without credentials, or without a selected table, uploads
    /// nothing and leaves no state behind.
    @MainActor
    func testNothingIsUploadedWithoutASelectedTable() async {
        let defaults = UserDefaults.standard
        let previousProvider = defaults.object(forKey: KeychainService.selectedASRProviderKey)
        defer { defaults.set(previousProvider, forKey: KeychainService.selectedASRProviderKey) }
        defaults.set(ASRProvider.apple.rawValue, forKey: KeychainService.selectedASRProviderKey)
        let state = await HotwordTableAutoSync.syncCurrentProvider()
        XCTAssertNil(state)
        XCTAssertNil(HotwordTableAutoSync.state(for: .apple).error)
    }
}
