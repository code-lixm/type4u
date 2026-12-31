import Foundation

/// Stored voiceprint: one or more embeddings (normalized) captured during
/// enrollment. Multiple enrollment takes make the profile more robust.
struct VoiceprintProfile: Codable, Equatable, Sendable {
    var embeddings: [[Float]]
    var sampleRate: Int
    var createdAt: Date
    /// Threshold calibrated from the enrollment samples themselves, so the
    /// user never has to tune a number by hand.
    var threshold: Float?

    init(embeddings: [[Float]], sampleRate: Int = 16_000, createdAt: Date = Date(), threshold: Float? = nil) {
        self.embeddings = embeddings.map(VoiceprintMath.normalized)
        self.sampleRate = sampleRate
        self.createdAt = createdAt
        self.threshold = threshold
    }

    var isEmpty: Bool { embeddings.isEmpty }
}

/// Pure math for speaker embeddings: cosine similarity and centering.
enum VoiceprintMath {
    static func normalized(_ vector: [Float]) -> [Float] {
        var norm: Float = 0
        for value in vector { norm += value * value }
        norm = sqrt(norm)
        guard norm > 1e-6 else { return vector }
        return vector.map { $0 / norm }
    }

    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        let count = min(a.count, b.count)
        guard count > 0 else { return 0 }
        var dot: Float = 0
        var na: Float = 0
        var nb: Float = 0
        for index in 0..<count {
            dot += a[index] * b[index]
            na += a[index] * a[index]
            nb += b[index] * b[index]
        }
        let denom = sqrt(na) * sqrt(nb)
        guard denom > 1e-6 else { return 0 }
        return dot / denom
    }

    static func centroid(_ vectors: [[Float]]) -> [Float] {
        guard let first = vectors.first else { return [] }
        var sum = [Float](repeating: 0, count: first.count)
        for vector in vectors {
            for index in 0..<min(sum.count, vector.count) {
                sum[index] += vector[index]
            }
        }
        let scale = Float(vectors.count)
        return normalized(sum.map { $0 / scale })
    }

    /// Highest similarity between `embedding` and any enrolled sample.
    static func bestSimilarity(_ embedding: [Float], profile: VoiceprintProfile) -> Float {
        profile.embeddings.map { cosine(embedding, $0) }.max() ?? 0
    }

    /// Calibrates the accept threshold from how similar the enrollment chunks
    /// are to each other. Enrollment samples come from one continuous reading
    /// (artificially high within-session similarity ~0.70–0.85), whereas real
    /// cross-session casual speech naturally drops by ~0.25–0.32 while true
    /// impostors stay below ~0.30. Applying a `-0.30` cross-session margin
    /// clamped to `[0.38, 0.48]` prevents false rejections of the owner's own
    /// voice while keeping impostors out.
    static func calibratedThreshold(for embeddings: [[Float]]) -> Float {
        guard embeddings.count >= 2 else { return 0.42 }
        var pairs: [Float] = []
        pairs.reserveCapacity(embeddings.count * (embeddings.count - 1) / 2)
        for i in 0..<embeddings.count {
            for j in (i + 1)..<embeddings.count {
                pairs.append(cosine(embeddings[i], embeddings[j]))
            }
        }
        guard !pairs.isEmpty else { return 0.42 }
        pairs.sort()
        let mid = pairs.count / 2
        let median: Float = pairs.count.isMultiple(of: 2)
            ? (pairs[mid - 1] + pairs[mid]) * 0.5
            : pairs[mid]
        guard median.isFinite else { return 0.42 }
        return max(0.38, min(0.48, median - 0.30))
    }

    /// Similarity against the centroid of the enrolled samples.
    static func centroidSimilarity(_ embedding: [Float], profile: VoiceprintProfile) -> Float {
        let centroid = centroid(profile.embeddings)
        guard !centroid.isEmpty else { return 0 }
        return cosine(embedding, centroid)
    }
}

/// Thresholds controlling whether a speech segment belongs to the enrolled
/// speaker. Values are cosine similarities in [-1, 1].
struct VoiceprintGateConfig: Equatable, Sendable {
    var threshold: Float
    var rejectMargin: Float
    var minSpeechDurationMs: Int

    init(threshold: Float = 0.42, rejectMargin: Float = 0.08, minSpeechDurationMs: Int = 500) {
        self.threshold = threshold
        self.rejectMargin = rejectMargin
        self.minSpeechDurationMs = minSpeechDurationMs
    }
}

enum VoiceprintGateDecision: Equatable, Sendable {
    case accept
    case reject
    case uncertain
}

/// Decides whether a segment's embedding matches the enrolled voiceprint.
struct VoiceprintGate: Sendable {
    let profile: VoiceprintProfile
    let config: VoiceprintGateConfig

    init(profile: VoiceprintProfile, config: VoiceprintGateConfig = .init()) {
        self.profile = profile
        self.config = config
    }

    var effectiveThreshold: Float {
        max(profile.threshold ?? config.threshold, 0.2)
    }

    func decide(similarity: Float) -> VoiceprintGateDecision {
        if similarity >= effectiveThreshold { return .accept }
        if similarity < effectiveThreshold - config.rejectMargin { return .reject }
        return .uncertain
    }

    /// Similarity for a segment embedding, or nil when the segment is too short
    /// to judge (too little speech to be confident).
    func similarity(for embedding: [Float], speechDurationMs: Int) -> Float? {
        guard speechDurationMs >= config.minSpeechDurationMs,
              !embedding.isEmpty,
              !profile.isEmpty else { return nil }
        return max(
            VoiceprintMath.centroidSimilarity(embedding, profile: profile),
            VoiceprintMath.bestSimilarity(embedding, profile: profile)
        )
    }
}

/// Decides which audio segments to keep when filtering non-enrolled speakers.
/// Segments that are too short are always kept so short interjections by the
/// enrolled speaker are not lost.
struct VoiceprintSegmentFilter: Sendable {
    let gate: VoiceprintGate

    init(profile: VoiceprintProfile, config: VoiceprintGateConfig = .init()) {
        self.gate = VoiceprintGate(profile: profile, config: config)
    }

    func shouldKeep(embedding: [Float], speechDurationMs: Int) -> Bool {
        guard let similarity = gate.similarity(for: embedding, speechDurationMs: speechDurationMs) else {
            return true
        }
        switch gate.decide(similarity: similarity) {
        case .accept, .uncertain:
            return true
        case .reject:
            return false
        }
    }
}
