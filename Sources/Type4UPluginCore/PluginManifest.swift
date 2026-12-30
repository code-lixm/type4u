import Foundation

/// The five strictly bounded extension slots supported by the Type4U microkernel.
public enum PluginSlot: String, Codable, CaseIterable, Hashable, Sendable {
    /// Speech-to-text recognition engine (e.g. Volcano, TinyASR, blood-stt).
    case asr
    /// Bypass or pre-output acoustic filter (e.g. CAM++ Voiceprint).
    case audioGate = "audio_gate"
    /// Text pre/post-processing hook (e.g. Hotword Memory, Semantic Revise, Auto-Mode, Privacy Mask).
    case pipeline
    /// Output sink for recognized text (e.g. Text Injector, Voice Scratchpad, external notes).
    case destination
    /// Multi-step interactive desktop or tool agent (e.g. Mac Actions, Skydive Desktop, MCP bridge).
    case agent
}

/// Least-privilege capability grants enforced by the Type4U Host Kernel.
/// Plugins must declare every permission they intend to invoke in `manifest.json`.
public enum PluginPermission: String, Codable, CaseIterable, Hashable, Sendable {
    case audioRead = "audio.read"
    case voiceEvents = "voice.events"
    case screenCapture = "screen.capture"
    case accessibilityRead = "ax.read"
    case inputActuate = "input.actuate"
    case overlayDraw = "overlay.draw"
    case llmProxy = "llm.proxy"
    case storage = "store.rw"

    /// High-impact desktop permissions highlighted clearly in the Plugin Center UI.
    public var isHighImpact: Bool {
        switch self {
        case .screenCapture, .inputActuate:
            return true
        default:
            return false
        }
    }
}

/// Execution transport for a plugin. Both builtin and external plugins share the
/// exact same manifest, permission checks, and extension slots.
public enum PluginRuntimeKind: Codable, Equatable, Hashable, Sendable {
    /// Compiled directly into Type4U for zero-overhead hot-path execution.
    case builtin
    /// Out-of-process executable speaking JSON-RPC 2.0 NDJSON over stdin/stdout
    /// (Swift, Rust, Go, Python, Blood, etc.).
    case stdioProcess(executable: String, args: [String])
    /// Local or remote HTTP JSON-RPC endpoint (e.g. 127.0.0.1 daemon).
    case httpEndpoint(baseURL: String)

    private enum CodingKeys: String, CodingKey {
        case type, executable, args, baseURL
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "builtin":
            self = .builtin
        case "stdio":
            let exec = try c.decode(String.self, forKey: .executable)
            let args = try c.decodeIfPresent([String].self, forKey: .args) ?? []
            self = .stdioProcess(executable: exec, args: args)
        case "http":
            let url = try c.decode(String.self, forKey: .baseURL)
            self = .httpEndpoint(baseURL: url)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: c,
                debugDescription: "Unknown plugin runtime type: \(type)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .builtin:
            try c.encode("builtin", forKey: .type)
        case .stdioProcess(let executable, let args):
            try c.encode("stdio", forKey: .type)
            try c.encode(executable, forKey: .executable)
            try c.encode(args, forKey: .args)
        case .httpEndpoint(let baseURL):
            try c.encode("http", forKey: .type)
            try c.encode(baseURL, forKey: .baseURL)
        }
    }

    public var isExternal: Bool {
        if case .builtin = self { return false }
        return true
    }
}

/// Declarative descriptor loaded from `manifest.json` (external) or declared by
/// a builtin module. Serves as the single source of truth for permissions,
/// slot bindings, and installation provenance.
public struct PluginManifest: Codable, Identifiable, Equatable, Hashable, Sendable {
    public static let currentAPIVersion = 1

    public let apiVersion: Int
    public let id: String
    public let name: String
    public let localizedNameZH: String?
    public let version: String
    public let summary: String
    public let localizedSummaryZH: String?
    public let author: String
    public let iconSymbol: String
    public let slots: [PluginSlot]
    public let permissions: [PluginPermission]
    public let runtime: PluginRuntimeKind
    public let downloadURL: String?
    public let sha256: String?
    public let homepageURL: String?

    public init(
        apiVersion: Int = PluginManifest.currentAPIVersion,
        id: String,
        name: String,
        localizedNameZH: String? = nil,
        version: String,
        summary: String,
        localizedSummaryZH: String? = nil,
        author: String = "Type4U",
        iconSymbol: String = "puzzlepiece.extension",
        slots: [PluginSlot],
        permissions: [PluginPermission],
        runtime: PluginRuntimeKind,
        downloadURL: String? = nil,
        sha256: String? = nil,
        homepageURL: String? = nil
    ) {
        self.apiVersion = apiVersion
        self.id = id
        self.name = name
        self.localizedNameZH = localizedNameZH
        self.version = version
        self.summary = summary
        self.localizedSummaryZH = localizedSummaryZH
        self.author = author
        self.iconSymbol = iconSymbol
        self.slots = slots
        self.permissions = permissions
        self.runtime = runtime
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.homepageURL = homepageURL
    }

    public var isCompatible: Bool {
        apiVersion == Self.currentAPIVersion && !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !slots.isEmpty
    }

    public func hasPermission(_ permission: PluginPermission) -> Bool {
        permissions.contains(permission)
    }
}

/// Runtime lifecycle state of a registered plugin inside `PluginHost`.
public enum PluginHealthState: Equatable, Sendable {
    case idle
    case ready
    case running
    case disabled
    case error(String)

    public var isOperational: Bool {
        switch self {
        case .idle, .ready, .running:
            return true
        case .disabled, .error:
            return false
        }
    }
}

/// Error returned when a plugin attempts to invoke a host capability it did not
/// declare or is not authorized to use.
public enum PluginAuthorizationError: Error, Equatable, Sendable {
    case pluginDisabled(pluginID: String)
    case missingPermission(pluginID: String, permission: PluginPermission)
    case incompatibleAPIVersion(pluginID: String, version: Int)
}

/// Pure, stateless capability gate called at every Host Kernel boundary.
public enum PluginCapabilityAuthorizer {
    public static func authorize(
        manifest: PluginManifest,
        isEnabled: Bool,
        required: PluginPermission
    ) -> Result<Void, PluginAuthorizationError> {
        guard manifest.apiVersion == PluginManifest.currentAPIVersion else {
            return .failure(.incompatibleAPIVersion(pluginID: manifest.id, version: manifest.apiVersion))
        }
        guard isEnabled else {
            return .failure(.pluginDisabled(pluginID: manifest.id))
        }
        guard manifest.hasPermission(required) else {
            return .failure(.missingPermission(pluginID: manifest.id, permission: required))
        }
        return .success(())
    }
}
