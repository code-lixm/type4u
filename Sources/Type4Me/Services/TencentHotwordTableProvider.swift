import Foundation
import CryptoKit
import Type4MeTransferCore

/// Tencent Cloud ASR hotword tables (热词表) managed with the same SecretId /
/// SecretKey the recognition provider already uses:
/// `CreateAsrVocab` / `UpdateAsrVocab` / `DescribeAsrVocabList` /
/// `GetAsrVocab` on asr.tencentcloudapi.com, API version 2019-06-14.
struct TencentHotwordTableProvider: HotwordTableProvider {
    let provider: ASRProvider = .tencent
    var tableKindName: String { L("腾讯云热词表", "Tencent Cloud hotword table") }
    var limits: HotwordTableLimits {
        HotwordTableLimits(maxWordsPerTable: 1000, maxWordLength: 10, supportsWeights: true)
    }
    var consoleHint: String {
        L("腾讯云控制台 → 语音识别 → 热词管理", "Tencent Cloud console → ASR → Hotword management")
    }
    var credentialsHint: String {
        L("在识别设置里填写腾讯云的 SecretId / SecretKey 后即可使用", "Fill in the Tencent Cloud SecretId / SecretKey in the speech settings first")
    }
    private var credentials: (secretId: String, secretKey: String)? {
        guard let values = KeychainService.loadASRCredentials(for: .tencent),
              let sid = values["secretId"], !sid.isEmpty,
              let key = values["secretKey"], !key.isEmpty
        else { return nil }
        return (sid, key)
    }
    var hasCredentials: Bool { credentials != nil }

    // MARK: - HotwordTableProvider
    func listTables() async throws -> [HotwordTableSummary] {
        guard let credentials else { throw HotwordTableError.noCredentials(provider: provider.displayName, hint: credentialsHint) }
        let tables = try await request(action: "DescribeAsrVocabList", body: [:], credentials: credentials)
        let list = tables["VocabList"] as? [[String: Any]] ?? []
        return list.compactMap { dict in
            guard let id = dict["VocabId"] as? String else { return nil }
            return HotwordTableSummary(
                id: id,
                name: dict["Name"] as? String ?? id,
                wordCount: (dict["WordWeights"] as? [[String: Any]])?.count
            )
        }
    }
    func createTable(name: String, words: [String]) async throws -> String {
        guard let credentials else { throw HotwordTableError.noCredentials(provider: provider.displayName, hint: credentialsHint) }
        let result = try await request(action: "CreateAsrVocab", body: [
            "Name": name,
            "WordWeights": weights(for: words),
        ], credentials: credentials)
        guard let id = result["VocabId"] as? String, !id.isEmpty else {
            throw HotwordTableError.invalidResponse
        }
        return id
    }
    func updateTable(tableID: String, words: [String]) async throws {
        guard let credentials else { throw HotwordTableError.noCredentials(provider: provider.displayName, hint: credentialsHint) }
        _ = try await request(action: "UpdateAsrVocab", body: [
            "VocabId": tableID,
            "WordWeights": weights(for: words),
        ], credentials: credentials)
    }
    /// Words with the provider's default weight, the form `WordWeights` expects.
    private func weights(for words: [String]) -> [[String: Any]] {
        words.map { ["Word": $0, "Weight": 10] }
    }
    /// Sends one Tencent Cloud API 3.0 request and returns the `Response` object.
    private func request(
        action: String,
        body: [String: Any],
        credentials: (secretId: String, secretKey: String)
    ) async throws -> [String: Any] {
        let payload = try JSONSerialization.data(withJSONObject: body)
        let timestamp = Int(Date().timeIntervalSince1970)
        let signed = TencentCloudSigner.signedAPIRequest(
            action: action,
            payload: payload,
            secretId: credentials.secretId,
            secretKey: credentials.secretKey,
            timestamp: timestamp
        )
        let (data, response) = try await URLSession.shared.data(for: signed)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw HotwordTableError.apiError(action: action, message: "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["Response"] as? [String: Any] else {
            throw HotwordTableError.invalidResponse
        }
        if let error = result["Error"] as? [String: Any] {
            throw HotwordTableError.apiError(
                action: action,
                message: "\(error["Code"] as? String ?? "Unknown"): \(error["Message"] as? String ?? "")"
            )
        }
        return result
    }
}
