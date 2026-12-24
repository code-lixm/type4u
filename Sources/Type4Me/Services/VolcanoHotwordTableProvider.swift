import Foundation
import Type4MeTransferCore

/// Volcengine boosting tables (热词表) via `VolcBoostingTableManager`. The table
/// ID is the one recognition already sends as `boosting_table_id`.
struct VolcanoHotwordTableProvider: HotwordTableProvider {
    let provider: ASRProvider = .volcano
    var tableKindName: String { L("火山热词表", "Volcengine boosting table") }
    var limits: HotwordTableLimits {
        HotwordTableLimits(maxWordsPerTable: 5000, maxWordLength: 10, supportsWeights: true)
    }
    var consoleHint: String {
        L("火山引擎控制台 → 语音技术 → 豆包语音 → 热词表", "Volcengine console → Speech → Doubao speech → Boosting tables")
    }
    var credentialsHint: String {
        L("需要在识别设置里补填 IAM AccessKey ID / Secret 和 App ID（控制台 → 访问控制 → 密钥管理）", "Fill in the IAM AccessKey ID / Secret and App ID under the speech settings (console → Access Control → Key Management)")
    }
    private var credentials: VolcBoostingTableManager.IAMCredentials? {
        VolcBoostingTableManager.shared.loadCredentials()
    }
    var hasCredentials: Bool { credentials != nil }
    /// Volcano already stores its table ID under `tf_volcBoostingTableID` (read by
    /// `ASRBiasSettingsStorage.boostingTableID(for: .volcano)`), so the page's
    /// table ID must read and write that same spot through `VolcHotwordSyncManager`.
    static func legacyTableID() -> String {
        VolcHotwordSyncManager.boostingTableID ?? ""
    }
    static func setLegacyTableID(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(trimmed.isEmpty ? nil : trimmed, forKey: "tf_volcBoostingTableID")
        var bias = ASRBiasSettingsStorage.load()
        bias.boostingTableID = trimmed
        ASRBiasSettingsStorage.save(bias)
    }
    func listTables() async throws -> [HotwordTableSummary] {
        guard let credentials else { throw HotwordTableError.noCredentials(provider: provider.displayName, hint: credentialsHint) }
        let tables = try await VolcBoostingTableManager.shared.listTables(credentials: credentials)
        return tables.map { HotwordTableSummary(id: $0.tableID, name: $0.tableName, wordCount: $0.wordCount) }
    }
    func createTable(name: String, words: [String]) async throws -> String {
        guard let credentials else { throw HotwordTableError.noCredentials(provider: provider.displayName, hint: credentialsHint) }
        return try await VolcBoostingTableManager.shared.createTable(credentials: credentials, name: name, words: words)
    }
    func updateTable(tableID: String, words: [String]) async throws {
        guard let credentials else { throw HotwordTableError.noCredentials(provider: provider.displayName, hint: credentialsHint) }
        try await VolcBoostingTableManager.shared.updateTable(credentials: credentials, tableID: tableID, words: words)
    }
}
