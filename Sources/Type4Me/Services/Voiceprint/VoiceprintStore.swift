import Foundation
import AVFoundation

/// UserDefaults keys for the voiceprint filter.
enum VoiceprintSettings {
    static let enabledKey = "tf_voiceprintEnabled"
    static let modeKey = "tf_voiceprintMode"
    static let thresholdKey = "tf_voiceprintThreshold"
    static let cloudEndpointKey = "tf_voiceprintCloudEndpoint"
    static let cloudAPIKeyKey = "tf_voiceprintCloudAPIKey"
    static let cloudModelKey = "tf_voiceprintCloudModel"

    static let defaultThreshold: Float = 0.45
    static let defaultMode = "local"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            enabledKey: false,
            modeKey: defaultMode,
            thresholdKey: Double(defaultThreshold),
            cloudEndpointKey: "",
            cloudAPIKeyKey: "",
            cloudModelKey: "",
        ])
    }

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey)
    }

    static func mode(_ defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: modeKey) ?? defaultMode
    }

    static func threshold(_ defaults: UserDefaults = .standard) -> Float {
        let value = defaults.object(forKey: thresholdKey) as? NSNumber
        let float = value?.floatValue ?? defaultThreshold
        return float > 0 ? float : defaultThreshold
    }
}

/// Persists the enrolled voiceprint profile.
final class VoiceprintStore: @unchecked Sendable {
    static let shared = VoiceprintStore()
    static let didChangeNotification = Notification.Name("VoiceprintDidChange")

    private let lock = NSLock()
    private let fileURL: URL
    private var profile: VoiceprintProfile?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.profile = Self.readProfile(from: self.fileURL)
    }

    private static func defaultFileURL() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent(AppDataLocation.profileDirectoryName)
        return dir.appendingPathComponent("voiceprint.json")
    }

    var currentProfile: VoiceprintProfile? {
        lock.lock(); defer { lock.unlock() }
        return profile
    }

    var hasProfile: Bool {
        guard let profile = currentProfile else { return false }
        return !profile.isEmpty
    }

    func save(_ profile: VoiceprintProfile) {
        lock.lock()
        self.profile = profile
        lock.unlock()
        persist(profile)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func clear() {
        lock.lock()
        self.profile = nil
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func reloadFromDisk() {
        lock.lock()
        self.profile = Self.readProfile(from: fileURL)
        lock.unlock()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    private func persist(_ profile: VoiceprintProfile) {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(profile)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            DebugFileLogger.log("voiceprint persist failed: \(error.localizedDescription)")
        }
    }

    private static func readProfile(from url: URL) -> VoiceprintProfile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var profile = try? decoder.decode(VoiceprintProfile.self, from: data) else {
            return nil
        }
        // Re-normalize legacy profiles whose stored threshold was calibrated
        // outside the cross-session `[0.38, 0.48]` band (either the old overly
        // loose <0.38 min-pair value or the overly tight >0.48 value).
        if profile.embeddings.count >= 2,
           let stored = profile.threshold,
           stored < 0.38 || stored > 0.48 {
            profile.threshold = VoiceprintMath.calibratedThreshold(for: profile.embeddings)
        }
        return profile
    }
}

enum VoiceprintEmbeddingError: Error {
    case modelMissing
    case unsupportedBuild
    case emptyAudio
    case cloudNotConfigured
    case cloudFailed(String)
    case invalidResponse
}

/// Produces a speaker embedding for 16 kHz mono float samples.
protocol VoiceprintEmbeddingProviding: Sendable {
    func embedding(for samples: [Float], sampleRate: Int) async throws -> [Float]
}

/// Local embedding via sherpa-onnx speaker embedding models (CAM++ / WeSpeaker).
final class LocalVoiceprintEmbedder: VoiceprintEmbeddingProviding, @unchecked Sendable {
    static let shared = LocalVoiceprintEmbedder()

    private let lock = NSLock()
    private var cachedPath: String?
    #if HAS_SHERPA_ONNX
    private var cachedExtractor: AnyObject?
    #endif

    /// Default model location: `Models/voiceprint/<model>.onnx`.
    static var modelPath: String {
        let dir = (ModelManager.defaultModelsDir as NSString).appendingPathComponent("voiceprint")
        let preferred = (dir as NSString).appendingPathComponent("voiceprint-campplus.onnx")
        if FileManager.default.fileExists(atPath: preferred) { return preferred }
        if let files = try? FileManager.default.contentsOfDirectory(atPath: dir),
           let onnx = files.first(where: { $0.hasSuffix(".onnx") }) {
            return (dir as NSString).appendingPathComponent(onnx)
        }
        return preferred
    }

    /// Pre-loads the local ONNX speaker model in the background at app launch
    /// when voiceprint filtering is enabled, eliminating first-utterance cold load.
    func warmUpIfEnabled() {
        #if HAS_SHERPA_ONNX
        guard !AppDataLocation.isRunningTests,
              VoiceprintSettings.isEnabled(),
              VoiceprintStore.shared.hasProfile else { return }
        let path = Self.modelPath
        guard FileManager.default.fileExists(atPath: path) else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let needsLoad = self.cachedPath != path || self.cachedExtractor == nil
            if needsLoad {
                var config = sherpaOnnxSpeakerEmbeddingExtractorConfig(
                    model: path,
                    numThreads: 2,
                    debug: 0,
                    provider: "cpu"
                )
                let extractor = withUnsafePointer(to: &config) {
                    SherpaOnnxSpeakerEmbeddingExtractorWrapper(config: $0)
                }
                self.cachedExtractor = extractor
                self.cachedPath = path
            }
            self.lock.unlock()
            if needsLoad {
                DebugFileLogger.log("voiceprint: local ONNX model prewarmed")
            }
        }
        #endif
    }

    func embedding(for samples: [Float], sampleRate: Int) async throws -> [Float] {
        guard sampleRate == 16_000 else { throw VoiceprintEmbeddingError.emptyAudio }
        guard !samples.isEmpty else { throw VoiceprintEmbeddingError.emptyAudio }
        #if HAS_SHERPA_ONNX
        let path = Self.modelPath
        guard FileManager.default.fileExists(atPath: path) else {
            throw VoiceprintEmbeddingError.modelMissing
        }
        return try computeLocal(samples: samples, modelPath: path)
        #else
        throw VoiceprintEmbeddingError.unsupportedBuild
        #endif
    }

    #if HAS_SHERPA_ONNX
    private func computeLocal(samples: [Float], modelPath: String) throws -> [Float] {
        lock.lock(); defer { lock.unlock() }
        if cachedPath != modelPath || cachedExtractor == nil {
            var config = sherpaOnnxSpeakerEmbeddingExtractorConfig(
                model: modelPath,
                numThreads: 2,
                debug: 0,
                provider: "cpu"
            )
            let extractor = withUnsafePointer(to: &config) {
                SherpaOnnxSpeakerEmbeddingExtractorWrapper(config: $0)
            }
            cachedExtractor = extractor
            cachedPath = modelPath
        }
        guard let extractor = cachedExtractor as? SherpaOnnxSpeakerEmbeddingExtractorWrapper else {
            throw VoiceprintEmbeddingError.modelMissing
        }
        let stream = extractor.createStream()
        stream.acceptWaveform(samples: samples, sampleRate: 16_000)
        stream.inputFinished()
        let embedding = extractor.compute(stream: stream)
        guard !embedding.isEmpty else { throw VoiceprintEmbeddingError.emptyAudio }
        return VoiceprintMath.normalized(embedding)
    }
    #endif
}

/// Cloud embedding through a user-configured HTTP endpoint:
/// POST JSON `{"audio": <base64 float32 little-endian>, "sample_rate": 16000, "model": "..."}`
/// expecting `{"embedding": [..]}`. Endpoint and key live in Settings.
final class CloudVoiceprintEmbedder: VoiceprintEmbeddingProviding, @unchecked Sendable {
    static let shared = CloudVoiceprintEmbedder()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func embedding(for samples: [Float], sampleRate: Int) async throws -> [Float] {
        let endpoint = (defaults.string(forKey: VoiceprintSettings.cloudEndpointKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endpoint.isEmpty, let url = URL(string: endpoint) else {
            throw VoiceprintEmbeddingError.cloudNotConfigured
        }
        guard !samples.isEmpty else { throw VoiceprintEmbeddingError.emptyAudio }
        let apiKey = (defaults.string(forKey: VoiceprintSettings.cloudAPIKeyKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let model = defaults.string(forKey: VoiceprintSettings.cloudModelKey) ?? ""

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        var data = Data(capacity: samples.count * 4)
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
        let payload: [String: Any] = [
            "audio": data.base64EncodedString(),
            "sample_rate": sampleRate,
            "model": model,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (responseData, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw VoiceprintEmbeddingError.cloudFailed("HTTP \(code)")
        }
        guard let object = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any],
              let raw = object["embedding"] as? [NSNumber] else {
            throw VoiceprintEmbeddingError.invalidResponse
        }
        return VoiceprintMath.normalized(raw.map { $0.floatValue })
    }
}

/// Routes embedding requests to the selected provider.
struct VoiceprintEmbedder: VoiceprintEmbeddingProviding {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func embedding(for samples: [Float], sampleRate: Int) async throws -> [Float] {
        let mode = VoiceprintSettings.mode(defaults)
        if mode == "cloud" {
            do {
                return try await CloudVoiceprintEmbedder.shared.embedding(for: samples, sampleRate: sampleRate)
            } catch VoiceprintEmbeddingError.cloudNotConfigured {
                return try await LocalVoiceprintEmbedder.shared.embedding(for: samples, sampleRate: sampleRate)
            }
        }
        do {
            return try await LocalVoiceprintEmbedder.shared.embedding(for: samples, sampleRate: sampleRate)
        } catch VoiceprintEmbeddingError.modelMissing {
            return try await CloudVoiceprintEmbedder.shared.embedding(for: samples, sampleRate: sampleRate)
        }
    }
}
