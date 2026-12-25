import XCTest
@testable import Type4Me

final class MagpieASRConfigTests: XCTestCase {
    func testConfigDefaultsToWorkBuddyTranscribeAndResolvesGateway() throws {
        let config = try XCTUnwrap(MagpieASRConfig(credentials: [:]))
        XCTAssertEqual(config.model, MagpieASRConfig.defaultModel)
        XCTAssertTrue(config.baseURL.hasSuffix("/v1"), "gateway base URL must end in /v1: \(config.baseURL)")
        let url = try XCTUnwrap(URL(string: config.baseURL))
        XCTAssertTrue(MagpieGateway.isLoopback(url))
        XCTAssertTrue(config.isValid)
    }

    func testConfigKeepsCustomTranscriptionModel() throws {
        let config = try XCTUnwrap(MagpieASRConfig(credentials: ["model": "  workbuddy-ai/workbuddy-transcribe "]))
        XCTAssertEqual(config.model, "workbuddy-ai/workbuddy-transcribe")
    }

    func testRequestPostsMultipartToAudioTranscriptions() throws {
        let config = try XCTUnwrap(MagpieASRConfig(credentials: ["model": "workbuddy/workbuddy-transcribe"]))
        let transcriber = MagpieASRBatchTranscriber()
        let pcm = Data(count: 32_000)
        let request = try transcriber.makeRequest(
            pcmData: pcm,
            config: config,
            options: ASRRequestOptions()
        )
        XCTAssertEqual(request.url?.absoluteString, config.baseURL + "/audio/transcriptions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(config.apiKey)")
        let contentType = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
        XCTAssertTrue(contentType.hasPrefix("multipart/form-data; boundary="))
        let body = try XCTUnwrap(request.httpBody)
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"file\"; filename=\"audio.wav\""))
        XCTAssertTrue(text.contains("name=\"model\""))
        XCTAssertTrue(text.contains("workbuddy/workbuddy-transcribe"))
        XCTAssertTrue(text.contains("name=\"response_format\""))
        XCTAssertGreaterThan(body.count, 44)
    }

    func testTranscriberParsesTextAndRejectsErrors() throws {
        let transcriber = MagpieASRBatchTranscriber()
        let data = Data(#"{"text":" 你好 "}"#.utf8)
        XCTAssertEqual(try transcriber.parseTranscript(from: data, options: ASRRequestOptions()), "你好")
        XCTAssertThrowsError(
            try transcriber.parseTranscript(
                from: Data(#"{"error":{"message":"bad"}}"#.utf8),
                options: ASRRequestOptions()
            )
        )
    }

    func testModelCatalogParsesTranscriptionModels() {
        let json = #"""
        {"data":[{"id":"workbuddy/workbuddy-transcribe","kind":"transcription"},{"id":"workbuddy-ai/workbuddy-transcribe","kind":"transcription"},{"id":"other/chat","kind":"chat"}]}
        """#
        XCTAssertEqual(
            MagpieASRModelCatalog.parse(Data(json.utf8)),
            ["workbuddy/workbuddy-transcribe", "workbuddy-ai/workbuddy-transcribe"]
        )
    }

    func testProviderIsRegisteredAsBatch() throws {
        let entry = try XCTUnwrap(ASRProviderRegistry.entry(for: .magpie))
        XCTAssertTrue(entry.isAvailable)
        XCTAssertTrue(MagpieASRConfig.provider == .magpie)
        XCTAssertEqual(entry.capabilities.isStreaming, false)
        XCTAssertEqual(entry.capabilities.supportsRealtimeRecognition, false)
        XCTAssertNotNil(entry.validator(mode: .default))
    }
}
