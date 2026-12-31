import Foundation
import Type4MeIntelliSenseCore

/// Configuration for the out-of-process Telegram TinyASR (`org.telegram.tinyasr`)
/// local speech recognition plugin. Zero API keys required; binary & 35 MB model
/// live outside Type4U's app bundle under `Application Support/Type4Me/plugins/`.
struct TinyASRConfig: ASRProviderConfig, Sendable {
    static let provider = ASRProvider.tinyasr
    static let defaultPluginID = "org.telegram.tinyasr"
    static var defaultLanguage: String {
        let locale = LocaleRegionService.resolvedLocale()
        switch locale {
        case .zhHans: return "zh-Hans"
        case .zhHant: return "zh-Hant"
        case .ru:     return "ru"
        default:      return "en"
        }
    }

    static var displayName: String {
        L("TinyASR（外部本地插件）", "TinyASR (External Local Plugin)")
    }

    static var defaultPluginDirectory: URL {
        PluginInstallManager.pluginsDirectory.appendingPathComponent(defaultPluginID, isDirectory: true)
    }

    static var isPluginInstalled: Bool {
        let dir = defaultPluginDirectory
        let manifest = dir.appendingPathComponent("manifest.json")
        let binary = dir.appendingPathComponent("tinyasr-plugin")
        return FileManager.default.fileExists(atPath: manifest.path)
            && FileManager.default.isExecutableFile(atPath: binary.path)
    }

    static var supportedLanguages: [FieldOption] {
        [
            FieldOption(value: "en", label: "English (en)"),
            FieldOption(value: "zh-Hans", label: L("简体中文 (zh-Hans)", "Simplified Chinese (zh-Hans)")),
            FieldOption(value: "zh-Hant", label: L("繁體中文 (zh-Hant)", "Traditional Chinese (zh-Hant)")),
            FieldOption(value: "ru", label: "Русский (ru)"),
        ]
    }

    static var credentialFields: [CredentialField] {
        [
            CredentialField(
                key: "language",
                label: L("识别语言", "Language"),
                placeholder: defaultLanguage,
                isSecure: false,
                isOptional: true,
                defaultValue: defaultLanguage,
                options: supportedLanguages,
                hint: L(
                    "TinyASR 每次识别需指定单一语种；自动注入热词记忆 Top 32 活跃专有名词偏置。",
                    "TinyASR recognizes one language per session and automatically biases Top 32 active hotwords."
                )
            ),
            CredentialField(
                key: "pluginDirectory",
                label: L("插件目录（可选）", "Plugin Directory (Optional)"),
                placeholder: defaultPluginDirectory.path,
                isSecure: false,
                isOptional: true,
                defaultValue: "",
                hint: L(
                    "留空默认读取外部插件目录中的 org.telegram.tinyasr。",
                    "Leave empty to use the installed org.telegram.tinyasr external plugin."
                )
            ),
        ]
    }

    let language: String
    let pluginDirectory: String

    init?(credentials: [String: String]) {
        let lang = credentials["language"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.language = lang.isEmpty ? Self.defaultLanguage : lang
        self.pluginDirectory = credentials["pluginDirectory"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func resolvedDirectory() -> URL {
        if !pluginDirectory.isEmpty {
            return URL(fileURLWithPath: (pluginDirectory as NSString).expandingTildeInPath, isDirectory: true)
        }
        return Self.defaultPluginDirectory
    }

    func toCredentials() -> [String: String] {
        var out = ["language": language]
        if !pluginDirectory.isEmpty {
            out["pluginDirectory"] = pluginDirectory
        }
        return out
    }

    var isValid: Bool {
        let dir = resolvedDirectory()
        return FileManager.default.fileExists(atPath: dir.appendingPathComponent("manifest.json").path)
    }
}
