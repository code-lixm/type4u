import CryptoKit
import Foundation
import Type4UPluginCore

/// One installed external plugin discovered under `.../Type4Me/plugins/<id>/`.
struct InstalledExternalPlugin: Equatable, Sendable {
    let manifest: PluginManifest
    let directoryURL: URL
}

/// Curated third-party plugin blueprint shown in the Plugin Center so users
/// understand what external engines/bridges can be dropped in or downloaded
/// without bloating Type4U's ~18 MB core app bundle.
struct PluginCatalogEntry: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let localizedNameZH: String
    let summary: String
    let localizedSummaryZH: String
    let iconSymbol: String
    let slots: [PluginSlot]
    let permissions: [PluginPermission]
    let homepageURL: String
    let downloadNoteZH: String
    let downloadNoteEN: String
}

enum PluginInstallError: Error, LocalizedError {
    case manifestMissing
    case incompatibleManifest(String)
    case checksumMismatch(expected: String, actual: String)
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .manifestMissing:
            return L("插件目录中缺少 manifest.json", "Missing manifest.json in plugin folder")
        case .incompatibleManifest(let id):
            return L("插件 \(id) 的协议版本或字段无效", "Plugin \(id) has an incompatible manifest")
        case .checksumMismatch(let expected, let actual):
            return L("SHA-256 校验失败（期望 \(expected.prefix(12))…，实际 \(actual.prefix(12))…）", "SHA-256 mismatch (expected \(expected.prefix(12))…, got \(actual.prefix(12))…)")
        case .downloadFailed(let msg):
            return L("下载插件失败：\(msg)", "Failed to download plugin: \(msg)")
        }
    }
}

/// Manages the on-disk external plugin directory (`Application Support/Type4Me/plugins/`),
/// manifest discovery, local folder installation, and SHA-256 verified downloads.
enum PluginInstallManager {
    static var pluginsDirectory: URL {
        AppDataLocation.profileDirectory.appendingPathComponent("plugins", isDirectory: true)
    }

    /// Public Plugin SDK documentation URL on GitHub (localized for ZH/EN).
    static var sdkDocumentationURL: URL {
        let filename = AppLanguage.current == .zh ? "PLUGIN_SDK.md" : "PLUGIN_SDK.en.md"
        return URL(string: "https://github.com/code-lixm/type4u/blob/main/docs/\(filename)")!
    }

    /// Reference production implementation (Telegram TinyASR stdio JSON-RPC 2.0 plugin).
    static let tinyASRReferenceURL = URL(
        string: "https://github.com/code-lixm/type4u/blob/main/scripts/build-tinyasr-plugin.sh"
    )!
    static let externalCatalog: [PluginCatalogEntry] = [
        PluginCatalogEntry(
            id: "org.telegram.tinyasr",
            name: "TinyASR Local Engine",
            localizedNameZH: "Telegram TinyASR 本地极速识别",
            summary: "35 MB Apache-2.0 quantized Zipformer with native NEON on Apple M1+ and 32-phrase context biasing.",
            localizedSummaryZH: "35 MB 极轻量离线语音识别，原生 Apple Silicon NEON（支持 M1）与热词偏置，无需 Python。",
            iconSymbol: "waveform.circle",
            slots: [.asr],
            permissions: [.audioRead, .storage],
            homepageURL: "https://github.com/dkaraush/tinyasr",
            downloadNoteZH: "外部可下载引擎 · 按需拉取模型",
            downloadNoteEN: "External downloadable engine · on-demand models"
        ),
        PluginCatalogEntry(
            id: "org.forktheseguys.blood-stt",
            name: "blood-stt 5-in-1 Local STT",
            localizedNameZH: "blood-stt 五合一本地语音进程",
            summary: "1.5 MB zero-Python binary running TinyASR, Cohere Transcribe, Parakeet, Whisper & Canary over stdio.",
            localizedSummaryZH: "1.5 MB 单二进制进程，通过标准管道同时运行 TinyASR / Cohere / Parakeet / Whisper / Canary。",
            iconSymbol: "cpu.fill",
            slots: [.asr],
            permissions: [.audioRead, .storage],
            homepageURL: "https://github.com/forktheseguys/blood-stt",
            downloadNoteZH: "外部 stdio 进程插件 · 零耦合接入",
            downloadNoteEN: "External stdio plugin · decoupled runtime"
        ),
        PluginCatalogEntry(
            id: "org.k2fsa.campplus-voiceprint",
            name: "CAM++ Voiceprint (External)",
            localizedNameZH: "CAM++ 声纹模型外置包",
            summary: "Downloads the 27 MB 3D-Speaker CAM++ ONNX voiceprint model on demand instead of bundling it into Type4U.",
            localizedSummaryZH: "按需从第三方源下载 27 MB CAM++ 声纹模型，不打包进 Type4U 主程序。",
            iconSymbol: "person.wave.2",
            slots: [.audioGate],
            permissions: [.audioRead, .storage],
            homepageURL: "https://github.com/k2-fsa/sherpa-onnx",
            downloadNoteZH: "27 MB 模型按需下载",
            downloadNoteEN: "27 MB on-demand model download"
        ),
        PluginCatalogEntry(
            id: "io.modelcontextprotocol.bridge",
            name: "MCP Tool Bridge",
            localizedNameZH: "MCP 社区工具桥接插件",
            summary: "Connects local Model Context Protocol servers (Notes, GitHub, Jira, Browser) as voice-triggered Type4U actions.",
            localizedSummaryZH: "将社区现成 MCP Server（笔记、GitHub、工单、浏览器）直接变成语音指令。",
            iconSymbol: "point.3.connected.trianglepath.dotted",
            slots: [.agent],
            permissions: [.voiceEvents, .llmProxy, .storage],
            homepageURL: "https://modelcontextprotocol.io",
            downloadNoteZH: "兼容标准 stdio MCP Server",
            downloadNoteEN: "Compatible with stdio MCP servers"
        ),
    ]

    static func scanInstalled(in root: URL = pluginsDirectory) -> [InstalledExternalPlugin] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [InstalledExternalPlugin] = []
        let decoder = JSONDecoder()
        for dir in children {
            let manifestURL = dir.appendingPathComponent("manifest.json")
            guard fm.fileExists(atPath: manifestURL.path),
                  let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(PluginManifest.self, from: data),
                  manifest.isCompatible else {
                continue
            }
            results.append(InstalledExternalPlugin(manifest: manifest, directoryURL: dir))
        }
        return results.sorted { $0.manifest.id < $1.manifest.id }
    }

    /// Installs a plugin folder containing a valid `manifest.json` into the plugins directory.
    @discardableResult
    static func installFromDirectory(
        _ sourceDirectory: URL,
        into root: URL = pluginsDirectory
    ) throws -> InstalledExternalPlugin {
        let manifestURL = sourceDirectory.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw PluginInstallError.manifestMissing
        }
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        guard manifest.isCompatible else {
            throw PluginInstallError.incompatibleManifest(manifest.id)
        }

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let sanitizedID = manifest.id.replacingOccurrences(of: "/", with: "_")
        let dest = root.appendingPathComponent(sanitizedID, isDirectory: true)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: sourceDirectory, to: dest)
        return InstalledExternalPlugin(manifest: manifest, directoryURL: dest)
    }

    static func uninstall(pluginID: String, from root: URL = pluginsDirectory) throws {
        let sanitizedID = pluginID.replacingOccurrences(of: "/", with: "_")
        let dest = root.appendingPathComponent(sanitizedID, isDirectory: true)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
    }

    static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func verifyChecksum(of data: Data, expectedHex: String?) throws {
        guard let expected = expectedHex?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !expected.isEmpty else {
            return
        }
        let actual = sha256Hex(of: data)
        guard actual == expected else {
            throw PluginInstallError.checksumMismatch(expected: expected, actual: actual)
        }
    }
}
