import Foundation
import Type4UPluginCore

/// Errors raised when communicating with an out-of-process stdio plugin.
enum ExternalPluginError: Error, LocalizedError {
    case invalidRuntime
    case executableNotFound(String)
    case processNotRunning
    case timeout(method: String)
    case remoteError(PluginRPCError)
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .invalidRuntime: return "Plugin is not configured with a stdio process runtime"
        case .executableNotFound(let p): return "Plugin executable not found: \(p)"
        case .processNotRunning: return "Plugin process is not running"
        case .timeout(let m): return "Plugin request timed out: \(m)"
        case .remoteError(let e): return "Plugin error (\(e.code)): \(e.message)"
        case .malformedResponse: return "Plugin returned malformed JSON-RPC payload"
        }
    }
}

/// Out-of-process JSON-RPC 2.0 NDJSON plugin host.
///
/// Supports bidirectional RPC over `stdin`/`stdout` so any language (Swift, Rust,
/// Go, Python, Blood) can run outside Type4U's main process while calling
/// permission-checked Host Kernel capabilities (`host.ax.snapshot`,
/// `host.screen.capture`, `host.overlay.show`, `host.input.actuate`, `host.llm.complete`).
actor ExternalPluginProcess {
    let manifest: PluginManifest
    let pluginDirectory: URL

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var readTask: Task<Void, Never>?
    private var stderrTask: Task<Void, Never>?
    private var pending: [String: CheckedContinuation<PluginRPCResponse, Error>] = [:]
    private let capabilityHandler: (@Sendable (PluginManifest, PluginRPCRequest) async -> PluginRPCResponse)?
    let extraEnvironment: [String: String]

    init(
        manifest: PluginManifest,
        pluginDirectory: URL,
        extraEnvironment: [String: String] = [:],
        capabilityHandler: (@Sendable (PluginManifest, PluginRPCRequest) async -> PluginRPCResponse)? = nil
    ) {
        self.manifest = manifest
        self.pluginDirectory = pluginDirectory
        self.extraEnvironment = extraEnvironment
        self.capabilityHandler = capabilityHandler
    }

    var isRunning: Bool {
        process?.isRunning == true
    }

    func start() async throws {
        guard case .stdioProcess(let executable, let args) = manifest.runtime else {
            throw ExternalPluginError.invalidRuntime
        }
        if isRunning { return }

        let resolvedExec: URL
        if executable.hasPrefix("/") {
            resolvedExec = URL(fileURLWithPath: executable)
        } else {
            resolvedExec = pluginDirectory.appendingPathComponent(executable)
        }
        guard FileManager.default.isExecutableFile(atPath: resolvedExec.path) else {
            throw ExternalPluginError.executableNotFound(resolvedExec.path)
        }

        let proc = Process()
        proc.executableURL = resolvedExec
        proc.arguments = args
        proc.currentDirectoryURL = pluginDirectory
        if !extraEnvironment.isEmpty {
            var env = ProcessInfo.processInfo.environment
            for (k, v) in extraEnvironment {
                env[k] = v
            }
            proc.environment = env
        }

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        proc.terminationHandler = { [weak self] _ in
            Task { await self?.handleTermination() }
        }

        try proc.run()
        self.process = proc
        self.stdinHandle = inPipe.fileHandleForWriting
        self.stdoutHandle = outPipe.fileHandleForReading
        self.stderrHandle = errPipe.fileHandleForReading

        // Continuously drain stderr so a verbose external plugin can never block on the 64 KB pipe buffer.
        let errReader = errPipe.fileHandleForReading
        let pluginIDForLog = manifest.id
        self.stderrTask = Task.detached(priority: .utility) {
            while !Task.isCancelled {
                let chunk = errReader.availableData
                if chunk.isEmpty { break }
                if let text = String(data: chunk, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !text.isEmpty {
                    let preview = String(text.prefix(240))
                    DebugFileLogger.log("plugin[\(pluginIDForLog)] stderr: \(preview)")
                }
            }
        }

        let readerHandle = outPipe.fileHandleForReading
        self.readTask = Task.detached(priority: .utility) { [weak self] in
            var buffer = Data()
            while !Task.isCancelled {
                let chunk = readerHandle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let newlineIdx = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<newlineIdx])
                    buffer.removeSubrange(...newlineIdx)
                    guard !line.isEmpty else { continue }
                    await self?.handleIncomingLine(line)
                }
            }
            await self?.handleTermination()
        }
    }

    func call(method: String, params: JSONValue? = nil, timeoutSeconds: Double = 10) async throws -> JSONValue? {
        guard isRunning, let stdin = stdinHandle else {
            throw ExternalPluginError.processNotRunning
        }
        let id = UUID().uuidString
        let req = PluginRPCRequest(id: id, method: method, params: params)
        let lineData = try PluginNDJSONCodec.encodeLine(req)

        let response: PluginRPCResponse = try await withCheckedThrowingContinuation { cont in
            pending[id] = cont
            do {
                try stdin.write(contentsOf: lineData)
            } catch {
                pending.removeValue(forKey: id)
                cont.resume(throwing: error)
                return
            }

            Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                await self?.expireRequest(id: id, method: method)
            }
        }

        if let err = response.error {
            throw ExternalPluginError.remoteError(err)
        }
        return response.result
    }

    func stop() {
        readTask?.cancel()
        readTask = nil
        stderrTask?.cancel()
        stderrTask = nil
        try? stdinHandle?.close()
        stdinHandle = nil
        stdoutHandle = nil
        stderrHandle = nil
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        failAllPending(with: ExternalPluginError.processNotRunning)
    }

    private func handleIncomingLine(_ line: Data) async {
        // Distinguish JSON-RPC response (has result/error and no method) vs host callback request (has method).
        if let req = try? PluginNDJSONCodec.decodeLine(PluginRPCRequest.self, from: line),
           !req.method.isEmpty {
            await handleHostCallback(req)
            return
        }
        if let resp = try? PluginNDJSONCodec.decodeLine(PluginRPCResponse.self, from: line),
           let cont = pending.removeValue(forKey: resp.id) {
            cont.resume(returning: resp)
        }
    }

    private func handleHostCallback(_ request: PluginRPCRequest) async {
        guard let id = request.id, let stdin = stdinHandle else { return }
        let response: PluginRPCResponse
        if let handler = capabilityHandler {
            response = await handler(manifest, request)
        } else {
            response = PluginRPCResponse(id: id, error: .methodNotFound)
        }
        if let encoded = try? PluginNDJSONCodec.encodeLine(response) {
            try? stdin.write(contentsOf: encoded)
        }
    }

    private func expireRequest(id: String, method: String) {
        if let cont = pending.removeValue(forKey: id) {
            cont.resume(throwing: ExternalPluginError.timeout(method: method))
        }
    }

    private func handleTermination() {
        stderrTask?.cancel()
        stderrTask = nil
        process = nil
        stdinHandle = nil
        stdoutHandle = nil
        stderrHandle = nil
        failAllPending(with: ExternalPluginError.processNotRunning)
    }

    private func failAllPending(with error: Error) {
        let waiting = pending
        pending.removeAll()
        for (_, cont) in waiting {
            cont.resume(throwing: error)
        }
    }
}
