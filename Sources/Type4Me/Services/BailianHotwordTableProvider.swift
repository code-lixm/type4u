import Foundation
import Type4MeTransferCore

/// Alibaba Cloud bailian (DashScope) custom vocabularies, managed through the
/// speech-biasing model's HTTP API on the workspace endpoint the region
/// dictates: create_vocabulary / update_vocabulary / list_vocabulary /
/// query_vocabulary. The vocabulary ID is then sent as `vocabulary_id` with
/// each recognition request, which BailianProtocol already does.
struct BailianHotwordTableProvider: HotwordTableProvider {
    let provider: ASRProvider = .bailian
    var tableKindName: String { L("百炼热词表", "Bailian vocabulary") }
    var limits: HotwordTableLimits {
        // Chinese terms up to 15 characters, ASCII up to 7 space-separated parts.
        HotwordTableLimits(maxWordsPerTable: 0, maxWordLength: 15, supportsWeights: true)
    }
    var consoleHint: String {
        L("阿里云百炼控制台 → 语音识别 → 热词管理", "Alibaba bailian console → Speech → Hotword management")
    }
    var credentialsHint: String {
        L("需要百炼 API Key 和业务空间 ID；API Key 在识别设置里填写，业务空间 ID 可在百炼控制台 → 业务空间查看", "Needs the bailian API Key (in the speech settings) and the workspace ID (bailian console → workspace)")
    }
    private var values: [String: String]? {
        KeychainService.loadASRCredentials(for: .bailian)
    }
    private var apiKey: String? {
        guard let values else { return nil }
        // The region picks which key the vocabulary API accepts; never send the
        // other region's key as a fallback because it is rejected there.
        let key = BailianASRRegion(rawValue: values["region"] ?? "") == .international
            ? values["intlApiKey"]
            : values["apiKey"]
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }
    var hasCredentials: Bool { apiKey != nil && workspaceID?.isEmpty == false }
    /// Workspace ID from the config, or the default workspace when absent.
    private var workspaceID: String? {
        guard let raw = values?["workspaceId"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }
    private var region: BailianASRRegion {
        BailianASRRegion(rawValue: values?["region"] ?? "") ?? .default
    }
    private var endpoint: URL? {
        let host = region == .international
            ? "\(workspaceID ?? "").ap-southeast-1.maas.aliyuncs.com"
            : "\(workspaceID ?? "").cn-beijing.maas.aliyuncs.com"
        return URL(string: "https://\(host)/api/v1/services/audio/asr/customization")
    }

    // MARK: - HotwordTableProvider
    func listTables() async throws -> [HotwordTableSummary] {
        guard let apiKey else { throw HotwordTableError.noCredentials(provider: provider.displayName, hint: credentialsHint) }
        let output = try await call(action: "list_vocabulary", input: [
            "page_index": 0,
            "page_size": 100,
        ], apiKey: apiKey)
        let items = output["vocabulary_list"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let id = item["vocabulary_id"] as? String else { return nil }
            return HotwordTableSummary(id: id, name: id, wordCount: nil)
        }
    }
    func createTable(name: String, words: [String]) async throws -> String {
        guard let apiKey else { throw HotwordTableError.noCredentials(provider: provider.displayName, hint: credentialsHint) }
        let prefix = Self.prefix(for: name)
        let output = try await call(action: "create_vocabulary", input: [
            "target_model": targetModel,
            "prefix": prefix,
            "vocabulary": vocabulary(words),
        ], apiKey: apiKey)
        guard let id = output["vocabulary_id"] as? String, !id.isEmpty else {
            throw HotwordTableError.invalidResponse
        }
        return id
    }
    func updateTable(tableID: String, words: [String]) async throws {
        guard let apiKey else { throw HotwordTableError.noCredentials(provider: provider.displayName, hint: credentialsHint) }
        _ = try await call(action: "update_vocabulary", input: [
            "vocabulary_id": tableID,
            "vocabulary": vocabulary(words),
        ], apiKey: apiKey)
    }
    /// The recognition model the vocabulary must be created for.
    private var targetModel: String {
        let raw = (values?["model"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "fun-asr" : raw
    }
    private func vocabulary(_ words: [String]) -> [[String: Any]] {
        words.map { ["text": $0, "weight": 4, "lang": "zh"] }
    }
    /// Lowcase letters and digits only, up to 10 characters.
    private static func prefix(for name: String) -> String {
        let cleaned = name.lowercased().unicodeScalars.filter { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").contains($0) }
        let prefix = String(String.UnicodeScalarView(cleaned)).prefix(10)
        return prefix.isEmpty ? "type4me" : String(prefix)
    }
    /// Sends one speech-biasing request and returns its `output` object.
    private func call(action: String, input: [String: Any], apiKey: String) async throws -> [String: Any] {
        guard let endpoint else {
            throw HotwordTableError.noCredentials(provider: provider.displayName, hint: credentialsHint)
        }
        var body = input
        body["action"] = action
        let payload: [String: Any] = [
            "model": "speech-biasing",
            "input": body,
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw HotwordTableError.apiError(action: action, message: "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HotwordTableError.invalidResponse
        }
        if let error = json["error"] as? [String: Any] {
            throw HotwordTableError.apiError(
                action: action,
                message: "\(error["code"] as? String ?? "Unknown"): \(error["message"] as? String ?? "")"
            )
        }
        return json["output"] as? [String: Any] ?? [:]
    }
}
