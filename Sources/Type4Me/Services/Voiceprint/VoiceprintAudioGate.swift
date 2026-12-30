import Foundation

/// Outcome of a bypass voiceprint check (whole-utterance or windowed).
enum VoiceprintVerificationOutcome: Equatable, Sendable {
    case accepted(similarity: Float?, speechMs: Int)
    /// Recording contained both the enrolled owner and a non-owner voice (e.g. TV
    /// or someone else talking while the hotkey was held). `ownerPCM` holds only
    /// the verified owner speech windows for clean re-transcription.
    case mixedSpeaker(ownerPCM: Data, acceptedMs: Int, rejectedMs: Int, minSimilarity: Float)
    case rejected(similarity: Float, speechMs: Int, threshold: Float)
}

/// Zero-latency bypass collector and whole-utterance speaker verifier.
///
/// Audio chunks are forwarded immediately to ASR without buffering or blocking
/// on ONNX inference mid-stream. In parallel, PCM samples are tapped into a
/// bounded buffer and verified once at recording stop on the full trimmed
/// utterance (where speaker embeddings are stable and accurate).
final class VoiceprintAudioGate: @unchecked Sendable {
    struct Config: Sendable {
        var sampleRate: Int = 16_000
        /// Speech shorter than this is accepted without rejection to protect
        /// short interjections (e.g. "好的", "对").
        var minCheckMs: Int = 600
        /// Upper bound of captured audio kept for speaker verification (seconds).
        var maxCaptureSeconds: Int = 20
        /// Maximum speech slice fed into the speaker embedding model (seconds).
        var maxVerifySeconds: Int = 8
        var gateConfig: VoiceprintGateConfig = .init()
    }

    private let embedder: any VoiceprintEmbeddingProviding
    private let profile: VoiceprintProfile
    private let config: Config
    private let lock = NSLock()
    private var capturedSamples: [Float] = []

    init(
        profile: VoiceprintProfile,
        config: Config = Config(),
        embedder: any VoiceprintEmbeddingProviding = VoiceprintEmbedder()
    ) {
        self.profile = profile
        self.config = config
        self.embedder = embedder
    }

    /// Taps PCM audio into the bounded verification buffer without delaying ASR.
    func capture(_ data: Data) {
        let samples = Self.floatSamples(from: data)
        guard !samples.isEmpty else { return }
        let limit = config.sampleRate * config.maxCaptureSeconds
        lock.lock()
        let remaining = limit - capturedSamples.count
        if remaining > 0 {
            if samples.count <= remaining {
                capturedSamples.append(contentsOf: samples)
            } else {
                capturedSamples.append(contentsOf: samples.prefix(remaining))
            }
        }
        lock.unlock()
    }

    /// Pass-through helper kept for call sites that transform a chunk stream:
    /// taps the audio and immediately returns the original chunk untouched.
    func process(_ data: Data) async -> [Data] {
        capture(data)
        return [data]
    }

    /// No audio is ever withheld from ASR in bypass mode.
    func flush() async -> [Data] {
        []
    }

    /// Runs a single speaker-verification pass over the trimmed recorded speech.
    /// Designed to execute in parallel with ASR finalization at stop time.
    func verifyRecordedSpeech() async -> VoiceprintVerificationOutcome {
        lock.lock()
        let raw = capturedSamples
        capturedSamples.removeAll(keepingCapacity: false)
        lock.unlock()

        guard !raw.isEmpty else {
            return .accepted(similarity: nil, speechMs: 0)
        }
        let speech = Self.trimSilence(raw)
        let speechMs = speech.count * 1000 / config.sampleRate
        guard speechMs >= config.minCheckMs else {
            DebugFileLogger.log("voiceprint: bypass short speechMs=\(speechMs), accept")
            return .accepted(similarity: nil, speechMs: speechMs)
        }

        let maxSliceSamples = config.sampleRate * config.maxVerifySeconds
        let verifySlice: [Float]
        if speech.count > maxSliceSamples {
            let start = (speech.count - maxSliceSamples) / 2
            verifySlice = Array(speech[start..<(start + maxSliceSamples)])
        } else {
            verifySlice = speech
        }

        do {
            let gate = VoiceprintGate(profile: profile, config: config.gateConfig)
            let threshold = gate.effectiveThreshold

            // For utterances >= 2.6s, verify in ~2.0s windows so a mixed-speaker
            // recording (e.g. owner speaks first, then TV/colleague speaks while Fn
            // is still held) cannot slip past a blended whole-utterance embedding.
            let windowSamples = config.sampleRate * 2
            let minTailSamples = config.sampleRate
            if speech.count >= Int(Double(config.sampleRate) * 2.6) {
                var windows: [ArraySlice<Float>] = []
                var offset = 0
                while offset < speech.count {
                    let remaining = speech.count - offset
                    if remaining < windowSamples + minTailSamples {
                        windows.append(speech[offset..<speech.count])
                        break
                    }
                    windows.append(speech[offset..<(offset + windowSamples)])
                    offset += windowSamples
                }

                var ownerSlices: [ArraySlice<Float>] = []
                var acceptedMs = 0
                var rejectedMs = 0
                var minSim: Float = 1.0
                var maxSim: Float = -1.0
                var activeWindowCount = 0

                let silenceFloor: Float = WhisperBoostSettings.isEnabled() ? 0.002 : 0.004
                for slice in windows {
                    let sliceArr = Array(slice)
                    let sliceMs = sliceArr.count * 1000 / config.sampleRate
                    if Self.rms(sliceArr) < silenceFloor {
                        // Silent pause between phrases: keep with owner context only if needed
                        continue
                    }
                    activeWindowCount += 1
                    let emb = try await embedder.embedding(for: sliceArr, sampleRate: config.sampleRate)
                    let sim = max(
                        VoiceprintMath.centroidSimilarity(emb, profile: profile),
                        VoiceprintMath.bestSimilarity(emb, profile: profile)
                    )
                    minSim = min(minSim, sim)
                    maxSim = max(maxSim, sim)
                    if gate.decide(similarity: sim) == .reject {
                        rejectedMs += sliceMs
                    } else {
                        acceptedMs += sliceMs
                        ownerSlices.append(slice)
                    }
                }

                if activeWindowCount > 0 {
                    if ownerSlices.isEmpty {
                        DebugFileLogger.log(
                            String(
                                format: "voiceprint: windowed reject speechMs=%d windows=%d maxSim=%.3f threshold=%.2f",
                                speechMs, activeWindowCount, maxSim, threshold
                            )
                        )
                        return .rejected(similarity: maxSim, speechMs: speechMs, threshold: threshold)
                    }
                    if rejectedMs > 0 {
                        var ownerSamples: [Float] = []
                        ownerSamples.reserveCapacity(ownerSlices.reduce(0) { $0 + $1.count })
                        for s in ownerSlices { ownerSamples.append(contentsOf: s) }
                        let ownerPCM = Self.pcmData(from: ownerSamples)
                        DebugFileLogger.log(
                            String(
                                format: "voiceprint: mixed speaker isolated acceptedMs=%d rejectedMs=%d minSim=%.3f maxSim=%.3f threshold=%.2f",
                                acceptedMs, rejectedMs, minSim, maxSim, threshold
                            )
                        )
                        return .mixedSpeaker(
                            ownerPCM: ownerPCM,
                            acceptedMs: acceptedMs,
                            rejectedMs: rejectedMs,
                            minSimilarity: minSim
                        )
                    }
                    DebugFileLogger.log(
                        String(
                            format: "voiceprint: windowed accept speechMs=%d windows=%d minSim=%.3f threshold=%.2f",
                            speechMs, activeWindowCount, minSim, threshold
                        )
                    )
                    return .accepted(similarity: minSim, speechMs: speechMs)
                }
            }

            let embedding = try await embedder.embedding(for: verifySlice, sampleRate: config.sampleRate)
            let similarity = max(
                VoiceprintMath.centroidSimilarity(embedding, profile: profile),
                VoiceprintMath.bestSimilarity(embedding, profile: profile)
            )
            let decision = gate.decide(similarity: similarity)
            DebugFileLogger.log(
                String(
                    format: "voiceprint: bypass speechMs=%d similarity=%.3f threshold=%.2f verdict=%@",
                    speechMs,
                    similarity,
                    threshold,
                    decision == .reject ? "reject" : "accept"
                )
            )
            if decision == .reject {
                return .rejected(similarity: similarity, speechMs: speechMs, threshold: threshold)
            }
            return .accepted(similarity: similarity, speechMs: speechMs)
        } catch {
            DebugFileLogger.log("voiceprint: embedding unavailable (\(error)), accepting utterance")
            return .accepted(similarity: nil, speechMs: speechMs)
        }
    }

    static func pcmData(from samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let clamped = max(-1, min(1, sample))
            var value = Int16(clamped * 32767).littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        return data
    }

    // MARK: - PCM helpers

    static func floatSamples(from data: Data) -> [Float] {
        let count = data.count / 2
        guard count > 0 else { return [] }
        return data.withUnsafeBytes { raw -> [Float] in
            let buffer = raw.bindMemory(to: Int16.self)
            return (0..<count).map { Float(Int16(littleEndian: buffer[$0])) / 32768.0 }
        }
    }

    static func pcmChunks(from samples: [Float], chunkSamples: Int) -> [Data] {
        guard chunkSamples > 0 else { return [] }
        var chunks: [Data] = []
        var index = 0
        while index < samples.count {
            let end = min(index + chunkSamples, samples.count)
            var data = Data(capacity: (end - index) * 2)
            for sample in samples[index..<end] {
                let clamped = max(-1, min(1, sample))
                var value = Int16(clamped * 32767).littleEndian
                withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
            }
            chunks.append(data)
            index = end
        }
        return chunks
    }

    /// Removes leading/trailing silence so the embedding sees speech only;
    /// uses an adaptive floor when the caller does not pass an explicit one.
    static func trimSilence(_ samples: [Float], frameSize: Int = 1600, threshold: Float? = nil) -> [Float] {
        guard samples.count > frameSize else { return samples }
        let effectiveThreshold: Float
        if let threshold {
            effectiveThreshold = threshold
        } else {
            var peakFrameRMS: Float = 0
            var probe = 0
            while probe + frameSize <= samples.count {
                peakFrameRMS = max(peakFrameRMS, rms(Array(samples[probe..<(probe + frameSize)])))
                probe += frameSize
            }
            let floorMin: Float = WhisperBoostSettings.isEnabled() ? 0.002 : 0.004
            effectiveThreshold = min(0.012, max(floorMin, peakFrameRMS * 0.15))
        }

        var firstSpeech = 0
        var index = 0
        while index + frameSize <= samples.count {
            if rms(Array(samples[index..<(index + frameSize)])) >= effectiveThreshold {
                firstSpeech = index
                break
            }
            index += frameSize
        }
        var lastSpeech = samples.count
        var tail = samples.count
        while tail - frameSize >= 0 {
            if rms(Array(samples[(tail - frameSize)..<tail])) >= effectiveThreshold {
                lastSpeech = tail
                break
            }
            tail -= frameSize
        }
        guard firstSpeech < lastSpeech else { return samples }
        return Array(samples[firstSpeech..<lastSpeech])
    }

    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        return sqrt(sum / Float(samples.count))
    }
}
