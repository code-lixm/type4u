import Foundation

/// Builds the multipart `/v1/audio/transcriptions` request for the local Magpie
/// gateway and reads the `text` field from its OpenAI-compatible reply.
struct MagpieASRBatchTranscriber: BatchASRTranscriber {
    let providerName = "Magpie"
    let maxDuration: TimeInterval? = nil
    let suggestsRealtimeFallback = false

    func makeRequest(
        pcmData: Data,
        config: any ASRProviderConfig,
        options: ASRRequestOptions
    ) throws -> URLRequest {
        guard let config = config as? MagpieASRConfig else {
            throw BatchASRError.invalidConfig(provider: providerName)
        }
        var base = config.baseURL
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: "\(base)/audio/transcriptions") else {
            throw BatchASRError.invalidConfig(provider: providerName)
        }
        let boundary = "Type4Me-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = BatchASRHTTP.requestTimeout
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !config.apiKey.isEmpty {
            request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let wav = WAVEncoder.encode(pcmData: pcmData)
        var body = Data()
        body.appendMagpieField(
            boundary: boundary,
            name: "file",
            filename: "audio.wav",
            mimeType: "audio/wav",
            data: wav
        )
        body.appendMagpieField(boundary: boundary, name: "model", value: config.model)
        body.appendMagpieField(boundary: boundary, name: "response_format", value: "json")
        body.append(Data("--\(boundary)--\r\n".utf8))
        request.httpBody = body
        return request
    }

    func parseTranscript(from data: Data, options: ASRRequestOptions) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["text"] as? String
        else {
            throw BatchASRError.invalidResponse(provider: providerName)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension Data {
    mutating func appendMagpieField(
        boundary: String,
        name: String,
        value: String
    ) {
        append(Data("--\(boundary)\r\n".utf8))
        append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
        append(Data("\(value)\r\n".utf8))
    }

    mutating func appendMagpieField(
        boundary: String,
        name: String,
        filename: String,
        mimeType: String,
        data: Data
    ) {
        append(Data("--\(boundary)\r\n".utf8))
        append(Data("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n".utf8))
        append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        append(data)
        append(Data("\r\n".utf8))
    }
}
