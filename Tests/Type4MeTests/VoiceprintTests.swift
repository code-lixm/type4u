import XCTest
@testable import Type4Me

final class VoiceprintTests: XCTestCase {
    func testNormalizationAndCosine() {
        let a = VoiceprintMath.normalized([3, 4])
        XCTAssertEqual(a[0], 0.6, accuracy: 0.0001)
        XCTAssertEqual(a[1], 0.8, accuracy: 0.0001)
        XCTAssertEqual(VoiceprintMath.cosine([1, 0], [1, 0]), 1, accuracy: 0.0001)
        XCTAssertEqual(VoiceprintMath.cosine([1, 0], [0, 1]), 0, accuracy: 0.0001)
        XCTAssertEqual(VoiceprintMath.cosine([1, 0], [-1, 0]), -1, accuracy: 0.0001)
    }

    func testCentroidAndBestSimilarity() {
        let profile = VoiceprintProfile(embeddings: [[1, 0], [0.9, 0.1]])
        let centroid = VoiceprintMath.centroid(profile.embeddings)
        XCTAssertGreaterThan(VoiceprintMath.cosine(centroid, [1, 0]), 0.99)
        XCTAssertEqual(VoiceprintMath.bestSimilarity([1, 0], profile: profile), 1, accuracy: 0.0001)
        XCTAssertGreaterThan(VoiceprintMath.centroidSimilarity([1, 0], profile: profile), 0.99)
    }

    func testGateAcceptsEnrolledVoiceAndRejectsOthers() {
        let profile = VoiceprintProfile(embeddings: [[1, 0, 0], [0.98, 0.2, 0]])
        let gate = VoiceprintGate(profile: profile, config: VoiceprintGateConfig(threshold: 0.62, rejectMargin: 0.12))
        XCTAssertEqual(gate.decide(similarity: 0.9), .accept)
        XCTAssertEqual(gate.decide(similarity: 0.45), .reject)
        XCTAssertEqual(gate.decide(similarity: 0.6), .uncertain)
        let mine = gate.similarity(for: [1, 0, 0], speechDurationMs: 800)
        XCTAssertNotNil(mine)
        XCTAssertTrue(gate.decide(similarity: mine!) == .accept)
        let other = gate.similarity(for: [0, 1, 0], speechDurationMs: 800)
        XCTAssertNotNil(other)
        XCTAssertTrue(gate.decide(similarity: other!) == .reject)
    }

    func testShortSegmentsAreKept() {
        let profile = VoiceprintProfile(embeddings: [[1, 0, 0]])
        let filter = VoiceprintSegmentFilter(profile: profile)
        XCTAssertTrue(filter.shouldKeep(embedding: [0, 1, 0], speechDurationMs: 200),
                      "segments shorter than minSpeechDurationMs must not be dropped")
        XCTAssertFalse(filter.shouldKeep(embedding: [0, 1, 0], speechDurationMs: 900))
        XCTAssertTrue(filter.shouldKeep(embedding: [1, 0, 0], speechDurationMs: 900))
    }

    func testProfileStoreRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceprintTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("voiceprint.json")
        let store = VoiceprintStore(fileURL: file)
        XCTAssertFalse(store.hasProfile)
        store.save(VoiceprintProfile(embeddings: [[1, 0, 0], [0, 1, 0]]))
        XCTAssertTrue(store.hasProfile)
        let reloaded = VoiceprintStore(fileURL: file)
        XCTAssertEqual(reloaded.currentProfile?.embeddings.count, 2)
        reloaded.clear()
        XCTAssertFalse(reloaded.hasProfile)
    }
}

final class VoiceprintEmbedderSmokeTests: XCTestCase {
    func testLocalEmbedderProducesEmbeddingWithModel() async throws {
        let path = LocalVoiceprintEmbedder.modelPath
        guard FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("voiceprint model not installed at \(path)")
        }
        var samples = [Float](repeating: 0, count: 16_000 * 4)
        for i in samples.indices {
            samples[i] = 0.2 * Float(sin(Double(i) * 2 * Double.pi * 220 / 16_000))
        }
        do {
            let embedding = try await LocalVoiceprintEmbedder.shared.embedding(for: samples, sampleRate: 16_000)
            print("VOICEPRINT_DIM=\(embedding.count)")
            XCTAssertFalse(embedding.isEmpty)
        } catch {
            XCTFail("embedding failed: \(error) path=\(path)")
        }
    }
}

final class VoiceprintCalibrationTests: XCTestCase {
    func testCalibratedThresholdFromSelfSimilarity() {
        let same = VoiceprintMath.calibratedThreshold(for: [[1, 0], [0.99, 0.1], [0.98, 0.2]])
        XCTAssertGreaterThanOrEqual(same, 0.38)
        XCTAssertLessThanOrEqual(same, 0.48)
        // Identical samples calibrate to the cross-session ceiling (0.48); unrelated ones clamp at 0.38.
        XCTAssertEqual(VoiceprintMath.calibratedThreshold(for: [[1, 0], [1, 0]]), 0.48)
        XCTAssertEqual(VoiceprintMath.calibratedThreshold(for: [[1, 0], [0, 1]]), 0.38)
        XCTAssertEqual(VoiceprintMath.calibratedThreshold(for: [[1, 0]]), 0.42)
    }

    func testProfileThresholdOverridesGateConfig() {
        let profile = VoiceprintProfile(embeddings: [[1, 0, 0]], threshold: 0.5)
        let gate = VoiceprintGate(profile: profile, config: VoiceprintGateConfig(threshold: 0.8, rejectMargin: 0.08))
        XCTAssertEqual(gate.effectiveThreshold, 0.5)
        XCTAssertEqual(gate.decide(similarity: 0.55), .accept)
        XCTAssertEqual(gate.decide(similarity: 0.3), .reject)
    }

    func testTrimSilenceKeepsSpeechOnly() {
        let silence = [Float](repeating: 0.0001, count: 16_000)
        let speech = (0..<16_000).map { 0.2 * Float(sin(Double($0) * 0.05)) }
        let trimmed = VoiceprintAudioGate.trimSilence(silence + speech + silence)
        XCTAssertLessThan(trimmed.count, 48_000)
        XCTAssertGreaterThan(trimmed.count, 14_000)
    }

    func testBypassGateStreamsImmediatelyAndVerifiesWholeUtterance() async {
        struct StubEmbedder: VoiceprintEmbeddingProviding {
            let vector: [Float]
            func embedding(for samples: [Float], sampleRate: Int) async throws -> [Float] { vector }
        }
        let profile = VoiceprintProfile(embeddings: [[1, 0, 0]], threshold: 0.5)
        let speech = (0..<16_000).map { 0.25 * Float(sin(Double($0) * 0.05)) }
        let chunks = VoiceprintAudioGate.pcmChunks(from: speech, chunkSamples: 3200)

        let acceptGate = VoiceprintAudioGate(profile: profile, embedder: StubEmbedder(vector: [0.95, 0.1, 0]))
        for chunk in chunks {
            let forwarded = await acceptGate.process(chunk)
            XCTAssertEqual(forwarded, [chunk], "Bypass gate must forward audio immediately without holding")
        }
        let accepted = await acceptGate.verifyRecordedSpeech()
        if case .accepted(let sim, let ms) = accepted {
            XCTAssertGreaterThan(sim ?? 0, 0.9)
            XCTAssertGreaterThanOrEqual(ms, 600)
        } else {
            XCTFail("Expected enrolled speaker to be accepted, got \(accepted)")
        }

        let rejectGate = VoiceprintAudioGate(profile: profile, embedder: StubEmbedder(vector: [0, 1, 0]))
        for chunk in chunks {
            rejectGate.capture(chunk)
        }
        let rejected = await rejectGate.verifyRecordedSpeech()
        if case .rejected(let sim, _, _) = rejected {
            XCTAssertLessThan(sim, 0.2)
        } else {
            XCTFail("Expected impostor to be rejected, got \(rejected)")
        }
    }

    func testStartSoundHasZeroFadeInAndPromptDuckDelay() {
        XCTAssertEqual(SoundFeedback.startSoundFadeIn, 0)
        XCTAssertEqual(SoundFeedback.startSoundDuckDelayMs(style: .off), 0)
        XCTAssertEqual(SoundFeedback.startSoundDuckDelayMs(style: .pluck), 120)
        XCTAssertLessThan(SoundFeedback.startSoundDuckDelayMs(style: .pluck), 200)
    }

    func testTrivialShortAcknowledgementBypassSafety() {
        XCTAssertTrue(RecognitionSession.isTrivialShortAcknowledgement("好的。"))
        XCTAssertTrue(RecognitionSession.isTrivialShortAcknowledgement("收到！"))
        XCTAssertTrue(RecognitionSession.isTrivialShortAcknowledgement("OK"))
        XCTAssertTrue(RecognitionSession.isTrivialShortAcknowledgement("没问题。"))
        // Corrections, questions, and substantive phrases must never skip LLM.
        XCTAssertFalse(RecognitionSession.isTrivialShortAcknowledgement("不对"))
        XCTAssertFalse(RecognitionSession.isTrivialShortAcknowledgement("撤销"))
        XCTAssertFalse(RecognitionSession.isTrivialShortAcknowledgement("帮我改一下"))
        XCTAssertFalse(RecognitionSession.isTrivialShortAcknowledgement("请把这段话发给对方"))
    }

    func testWindowedBypassGateIsolatesMixedOwnerAndImpostorSpeech() async {
        // Simulates owner speaking for the first 2 seconds, followed by a TV/impostor
        // speaking for the next 4 seconds inside the same held hotkey recording.
        final class SequenceEmbedder: VoiceprintEmbeddingProviding, @unchecked Sendable {
            private let lock = NSLock()
            private var callCount = 0
            func embedding(for samples: [Float], sampleRate: Int) async throws -> [Float] {
                lock.lock()
                let idx = callCount
                callCount += 1
                lock.unlock()
                // Window 0 matches enrolled owner; windows 1 & 2 are non-owner voices.
                return idx == 0 ? [0.95, 0.1, 0] : [0.05, 0.99, 0]
            }
        }

        let profile = VoiceprintProfile(embeddings: [[1, 0, 0]], threshold: 0.44)
        let eightSeconds = (0..<(16_000 * 8)).map { 0.25 * Float(sin(Double($0) * 0.05)) }
        let gate = VoiceprintAudioGate(profile: profile, embedder: SequenceEmbedder())
        for chunk in VoiceprintAudioGate.pcmChunks(from: eightSeconds, chunkSamples: 3200) {
            gate.capture(chunk)
        }
        let outcome = await gate.verifyRecordedSpeech()
        if case .mixedSpeaker(let ownerPCM, let acceptedMs, let rejectedMs, let minSim) = outcome {
            XCTAssertGreaterThan(ownerPCM.count, 0)
            XCTAssertGreaterThanOrEqual(acceptedMs, 2000)
            XCTAssertGreaterThanOrEqual(rejectedMs, 4000)
            XCTAssertLessThan(minSim, 0.2)
        } else {
            XCTFail("Expected mixedSpeaker isolation, got \(outcome)")
        }
    }

    func testOwnerCasualSpeechAndSoftWindowDipsAreNeverFalselyChopped() async {
        // Reproduces real-world cross-session speech where one 2.5s window dips to
        // ~0.46 while the rest is ~0.64: must return `.accepted` with zero truncation.
        final class OwnerDipEmbedder: VoiceprintEmbeddingProviding, @unchecked Sendable {
            private let lock = NSLock()
            private var callCount = 0
            func embedding(for samples: [Float], sampleRate: Int) async throws -> [Float] {
                lock.lock()
                let idx = callCount
                callCount += 1
                lock.unlock()
                // cos([1,0,0], [0.465, 0.885, 0]) ≈ 0.465; cos([1,0,0], [0.64, 0.768, 0]) ≈ 0.64
                return idx == 2 ? [0.465, 0.885, 0] : [0.64, 0.768, 0]
            }
        }

        let profile = VoiceprintProfile(embeddings: [[1, 0, 0]], threshold: 0.44)
        let eightSeconds = (0..<(16_000 * 8)).map { 0.25 * Float(sin(Double($0) * 0.05)) }
        let gate = VoiceprintAudioGate(profile: profile, embedder: OwnerDipEmbedder())
        for chunk in VoiceprintAudioGate.pcmChunks(from: eightSeconds, chunkSamples: 3200) {
            gate.capture(chunk)
        }
        let outcome = await gate.verifyRecordedSpeech()
        if case .accepted(let sim, _) = outcome {
            XCTAssertGreaterThan(sim ?? 0, 0.45)
        } else {
            XCTFail("Owner casual speech window dip (0.465) must NOT be chopped or rejected, got \(outcome)")
        }

        // Also verify short 1.4s owner phrase at ~0.42 similarity is accepted.
        struct ShortOwnerEmbedder: VoiceprintEmbeddingProviding {
            func embedding(for samples: [Float], sampleRate: Int) async throws -> [Float] {
                [0.42, 0.9075, 0]
            }
        }
        let shortSpeech = (0..<Int(16_000 * 1.4)).map { 0.25 * Float(sin(Double($0) * 0.05)) }
        let shortGate = VoiceprintAudioGate(profile: profile, embedder: ShortOwnerEmbedder())
        for chunk in VoiceprintAudioGate.pcmChunks(from: shortSpeech, chunkSamples: 3200) {
            shortGate.capture(chunk)
        }
        let shortOutcome = await shortGate.verifyRecordedSpeech()
        if case .accepted = shortOutcome {
            // expected
        } else {
            XCTFail("Short owner phrase at 0.42 must be accepted, got \(shortOutcome)")
        }
    }

    func testVoiceprintStoreAutoRecalibratesLegacyThresholdsOnLoad() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceprintLegacy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("voiceprint.json")

        let legacyLow = VoiceprintProfile(
            embeddings: [[1, 0, 0], [0.96, 0.28, 0], [0.94, 0.34, 0]],
            threshold: 0.3258
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(legacyLow).write(to: file)

        let store = VoiceprintStore(fileURL: file)
        let loadedThreshold = store.currentProfile?.threshold ?? 0
        XCTAssertGreaterThanOrEqual(loadedThreshold, 0.38)
        XCTAssertLessThanOrEqual(loadedThreshold, 0.48)
    }
}
