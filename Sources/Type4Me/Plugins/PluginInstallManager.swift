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
    /// Curated external ecosystem / workflow plugins (pure ASR and voiceprint models
    /// live under Models → Speech Recognition and Voiceprint settings, not here).
    static let externalCatalog: [PluginCatalogEntry] = [
        PluginCatalogEntry(
            id: FreefallBridgeManager.pluginID,
            name: "Freefall Brain Bridge",
            localizedNameZH: "Freefall Brain 桌面大脑桥接",
            summary: "Connects Type4U's voice & kernel safety guardrails to upstream walidboulanouar/freefall Brain over Protocol v1 (auto-attaches to 127.0.0.1:8765 or installs in an isolated .venv).",
            localizedSummaryZH: "将 Type4U 语音输入与安全护栏接入开源 Freefall Brain（优先自动复用 127.0.0.1:8765，也可一键隔离安装，不污染系统 Python、不搬运桌面壳）。",
            iconSymbol: "brain.filled.head.profile",
            slots: [.agent],
            permissions: [.voiceEvents, .accessibilityRead, .screenCapture, .overlayDraw, .inputActuate, .llmProxy, .storage],
            homepageURL: "https://github.com/walidboulanouar/freefall",
            downloadNoteZH: "一键隔离安装 · 自动复用已有 Brain",
            downloadNoteEN: "One-click isolated install · auto-attaches"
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
        PluginCatalogEntry(
            id: "com.type4u.community.obsidian-sink",
            name: "Obsidian / Markdown Knowledge Sink",
            localizedNameZH: "Obsidian / Markdown 语音知识库输出",
            summary: "Appends voice notes, meeting summaries, and daily thoughts straight into your local Obsidian vault or Markdown folder via stdio.",
            localizedSummaryZH: "将语音速记、会议纪要与灵感自动按日期写入本地 Obsidian 库或 Markdown 目录。",
            iconSymbol: "doc.richtext",
            slots: [.destination],
            permissions: [.voiceEvents, .storage],
            homepageURL: "https://github.com/code-lixm/type4u/blob/main/docs/PLUGIN_SDK.md",
            downloadNoteZH: "基于 Destination 槽位 · 本地文件直写",
            downloadNoteEN: "Destination slot · local vault writer"
        ),
        PluginCatalogEntry(
            id: "com.type4u.community.webhook-relay",
            name: "Webhook & Workflow Relay",
            localizedNameZH: "Webhook / 自动化工作流桥接",
            summary: "Forwards voice transcripts or spoken commands to n8n, Zapier, Slack, or your own local HTTP automation server.",
            localizedSummaryZH: "将口述内容或语音指令推送到 n8n、飞书机器人、Slack 或自建本地自动化服务。",
            iconSymbol: "arrow.triangle.branch",
            slots: [.destination, .agent],
            permissions: [.voiceEvents, .storage],
            homepageURL: "https://github.com/code-lixm/type4u/blob/main/docs/PLUGIN_SDK.md",
            downloadNoteZH: "自定义自动化触发 · 零耦合进程",
            downloadNoteEN: "Custom automation bridge · out-of-process"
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
