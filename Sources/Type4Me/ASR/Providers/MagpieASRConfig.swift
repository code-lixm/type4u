import Foundation

/// Speech recognition through the local Magpie gateway's
/// `/v1/audio/transcriptions` endpoint. Magpie serves its transcription models
/// only as a batch endpoint (no realtime streaming models), so the complete
/// recording is uploaded when the hotkey is released.
struct MagpieASRConfig: ASRProviderConfig, Sendable {
    static let provider = ASRProvider.magpie
    static var displayName: String { "Magpie" }
    static let modelKey = "model"
    static let defaultModel = "workbuddy/workbuddy-transcribe"

    static var credentialFields: [CredentialField] {
        [
            CredentialField(
                key: modelKey,
                label: L("识别模型", "Transcription model"),
                placeholder: defaultModel,
                isSecure: false,
                isOptional: false,
                defaultValue: defaultModel,
                allowCustomInput: true,
                hint: L(
                    "使用本机 Magpie 网关中的语音识别模型。松手后整段录音上传，不支持边说边出字。",
                    "A transcription model on your local Magpie gateway. The recording uploads when you release the hotkey; live transcription is not supported."
                )
            ),
        ]
    }

    let model: String
    /// Always ends with `/v1`, resolved from Magpie's connection the same way
    /// the chat provider is (agent file in managed mode, local settings otherwise).
    let baseURL: String
    let apiKey: String

    init?(credentials: [String: String]) {
        let rawModel = credentials[Self.modelKey]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedModel = rawModel.isEmpty ? Self.defaultModel : rawModel
        guard !resolvedModel.isEmpty else { return nil }
        // The Magpie LLM provider writes its own model into the agent file; for
        // transcription only the gateway address and key are taken from there.
        let resolved = MagpieConnectionResolver.credentials(storedPlaintext: [Self.modelKey: ""])
        guard let rawBase = resolved["baseURL"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: rawBase),
              MagpieGateway.isLoopback(url)
        else { return nil }
        self.model = resolvedModel
        self.baseURL = rawBase
        self.apiKey = resolved["apiKey"] ?? ""
    }

    func toCredentials() -> [String: String] {
        [
            Self.modelKey: model,
            "baseURL": baseURL,
            "apiKey": apiKey,
        ]
    }

    var isValid: Bool { !model.isEmpty && !baseURL.isEmpty }
}

/// Lists the transcription models the local Magpie gateway currently serves.
enum MagpieASRModelCatalog {
    /// `GET {base}/models?kind=transcription`; returns model ids such as
    /// `workbuddy/workbuddy-transcribe`.
    static func fetchModels(
        baseURL: URL,
        timeout: TimeInterval = 2.0,
        session: URLSession? = nil
    ) async -> [String] {
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        if !base.hasSuffix("/v1") { base += "/v1" }
        guard let url = URL(string: "\(base)/models?kind=transcription") else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let activeSession = session ?? URLSession(configuration: config)
        defer { if session == nil { activeSession.finishTasksAndInvalidate() } }
        guard let (data, response) = try? await activeSession.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200
        else { return [] }
        return parse(data)
    }

    static func parse(_ data: Data) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]]
        else { return [] }
        var ids: [String] = []
        for item in list {
            guard let id = item["id"] as? String, !id.isEmpty else { continue }
            if let kind = item["kind"] as? String, kind != "transcription" { continue }
            if !ids.contains(id) { ids.append(id) }
        }
        return ids
    }
}
