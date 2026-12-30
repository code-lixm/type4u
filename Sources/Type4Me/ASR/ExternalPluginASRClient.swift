import Foundation
import Type4UPluginCore

/// Shared warm process pool so the out-of-process TinyASR (or any `asr`-slot
/// stdio plugin) stays loaded in RAM (~120 MB) between dictations for <10ms
/// start latency instead of reloading models on every key press.
actor ExternalASRPluginRuntimePool {
    static let shared = ExternalASRPluginRuntimePool()

    private var activeProcess: ExternalPluginProcess?
    private var activeDirectoryPath: String?

    func acquireProcess(in directory: URL) async throws -> ExternalPluginProcess {
        let path = directory.standardizedFileURL.path
        if let existing = activeProcess,
           activeDirectoryPath == path,
           await existing.isRunning {
            return existing
        }

        if let old = activeProcess {
            await old.stop()
            activeProcess = nil
            activeDirectoryPath = nil
        }

        let manifestURL = directory.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw NSError(
                domain: "Type4U.ExternalASR",
                code: -1,
                userInfo: [
                    NSLocalizedDescriptionKey: L(
                        "尚未安装 TinyASR 外部插件，请先运行 scripts/build-tinyasr-plugin.sh 或在插件中心导入。",
                        "TinyASR external plugin is not installed yet. Run scripts/build-tinyasr-plugin.sh or install it in Plugins."
                    ),
                ]
            )
        }
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        guard manifest.isCompatible, manifest.slots.contains(.asr) else {
            throw PluginInstallError.incompatibleManifest(manifest.id)
        }

        let proc = ExternalPluginProcess(manifest: manifest, pluginDirectory: directory)
        try await proc.start()
        _ = try await proc.call(method: "ping", timeoutSeconds: 15)
        activeProcess = proc
        activeDirectoryPath = path
        DebugFileLogger.log("external-asr: started warm plugin id=\(manifest.id)")
        return proc
    }

    func stopAll() async {
        if let proc = activeProcess {
            await proc.stop()
        }
        activeProcess = nil
        activeDirectoryPath = nil
    }
}

/// Real-time streaming `SpeechRecognizer` backed by an out-of-process Type4U
/// `asr`-slot stdio JSON-RPC 2.0 plugin (e.g. Telegram TinyASR).
///
/// Streams 16kHz PCM16-LE chunks via `asr.audio`, receives live `confirmed` +
/// `partial` transcripts, and injects Top 32 active hotwords (combining
/// forgetting-curve `HotwordMemoryStore` + `HotwordStorage`) for native
/// Aho-Corasick context biasing.
actor ExternalPluginASRClient: SpeechRecognizer {
    private var process: ExternalPluginProcess?
    private var eventStream: AsyncStream<RecognitionEvent>?
    private var eventContinuation: AsyncStream<RecognitionEvent>.Continuation?
    private var isConnected = false
    private var lastText = ""

    var events: AsyncStream<RecognitionEvent> {
        if let existing = eventStream { return existing }
        let (stream, cont) = AsyncStream<RecognitionEvent>.makeStream()
        eventStream = stream
        eventContinuation = cont
        return stream
    }

    func connect(config: any ASRProviderConfig, options: ASRRequestOptions) async throws {
        let tinyConfig = config as? TinyASRConfig ?? TinyASRConfig(credentials: [:])!
        let directory = tinyConfig.resolvedDirectory()

        let (stream, cont) = AsyncStream<RecognitionEvent>.makeStream()
        eventStream = stream
        eventContinuation = cont

        let proc = try await ExternalASRPluginRuntimePool.shared.acquireProcess(in: directory)
        self.process = proc

        // Prioritize forgetting-curve active hotword memory, then fill up to 32 from user hotwords.
        let topHotwords = Self.prioritizedHotwords(from: options.hotwords, limit: 32)
        let params: JSONValue = .object([
            "language": .string(tinyConfig.language),
            "hotwords": .array(topHotwords.map { .string($0) }),
        ])
        _ = try await proc.call(method: "asr.start", params: params, timeoutSeconds: 10)

        isConnected = true
        lastText = ""
        cont.yield(.ready)
        DebugFileLogger.log("external-asr: session started lang=\(tinyConfig.language) hotwords=\(topHotwords.count)")
    }

    func sendAudio(_ data: Data) async throws {
        guard isConnected, let proc = process, !data.isEmpty else { return }
        let params: JSONValue = .object([
            "pcm16_base64": .string(data.base64EncodedString()),
        ])
        let res = try await proc.call(method: "asr.audio", params: params, timeoutSeconds: 8)
        emitTranscript(from: res, isFinal: false)
    }

    func endAudio() async throws {
        guard isConnected, let proc = process else {
            eventContinuation?.yield(.completed)
            return
        }
        isConnected = false
        let res = try await proc.call(method: "asr.finish", timeoutSeconds: 15)
        emitTranscript(from: res, isFinal: true)
        eventContinuation?.yield(.completed)
    }

    func disconnect() async {
        if isConnected, let proc = process {
            isConnected = false
            _ = try? await proc.call(method: "asr.cancel", timeoutSeconds: 2)
        }
        eventContinuation?.finish()
        eventContinuation = nil
        eventStream = nil
    }

    private func emitTranscript(from value: JSONValue?, isFinal: Bool) {
        let obj = value?.objectValue
        let confirmed = obj?["confirmed"]?.stringValue ?? ""
        let partial = obj?["partial"]?.stringValue ?? ""
        let combined = confirmed + partial
        if !isFinal && combined == lastText { return }
        lastText = combined

        let transcript = RecognitionTranscript(
            confirmedSegments: confirmed.isEmpty ? [] : [confirmed],
            partialText: isFinal ? "" : partial,
            authoritativeText: isFinal ? combined : "",
            isFinal: isFinal
        )
        eventContinuation?.yield(.transcript(transcript))
    }

    /// Selects up to `limit` clean, high-value phrases for TinyASR's 32-phrase
    /// Aho-Corasick context graph (skipping single chars & dictionary noise).
    static func prioritizedHotwords(from requestHotwords: [String], limit: Int = 32) -> [String] {
        var result: [String] = []
        var seen = Set<String>()

        func appendIfValid(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2, !HotwordHealthAnalyzer.isAnomaly(trimmed) else { return }
            let key = trimmed.lowercased()
            guard seen.insert(key).inserted else { return }
            result.append(trimmed)
        }

        // 1. Highest-weight recent entries from HotwordMemoryStore first
        let memoryEntries = HotwordMemoryStore.shared.allEntries()
            .sorted { $0.weight > $1.weight }
        for entry in memoryEntries {
            appendIfValid(entry.word)
            if result.count >= limit { return result }
        }

        // 2. Remaining request hotwords
        for word in requestHotwords {
            appendIfValid(word)
            if result.count >= limit { return result }
        }
        return result
    }
}
