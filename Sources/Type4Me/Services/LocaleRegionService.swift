import Foundation
import Type4MeIntelliSenseCore

/// How well an ASR engine or built-in plugin supports a given dictation locale.
enum ProviderLocaleSupportLevel: Equatable, Sendable {
    /// Full native multilingual accuracy for this locale.
    case full
    /// Optimized primarily for Chinese/English (or specific installed model weights);
    /// works best for ZH/EN and may have reduced accuracy on other languages.
    case cjkEnglishPrimary
    /// Depends on which external model file is installed (e.g. TinyASR `.tzf` weights).
    case modelDependent

    var badgeText: String {
        switch self {
        case .full:
            return L("原生支持当前语种", "Native support")
        case .cjkEnglishPrimary:
            return L("以中英识别为主，外语建议换多语种引擎", "ZH/EN primary — consider multilingual ASR")
        case .modelDependent:
            return L("取决于所装离线模型语言包", "Depends on installed model pack")
        }
    }
}

/// Manages Type4U's global dictation & prompt locale/timezone auto-detection
/// and exposes ASR/plugin language compatibility advisories.
enum LocaleRegionService {
    /// `"auto"` (follow system language + timezone, fallback to English) or a
    /// `SupportedLocaleRegion.rawValue` override.
    static let localeModeKey = "tf_dictationLocaleMode"
    static let autoModeValue = "auto"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [localeModeKey: autoModeValue])
    }

    static func storedMode(_ defaults: UserDefaults = .standard) -> String {
        let raw = defaults.string(forKey: localeModeKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? autoModeValue : raw
    }

    static func setMode(_ mode: String, defaults: UserDefaults = .standard) {
        defaults.set(mode, forKey: localeModeKey)
    }

    /// Resolves the active dictation/prompt/plugin locale.
    /// In `"auto"` mode, combines macOS preferred languages, region, and IANA timezone,
    /// falling back to `.en` (English) whenever unmatched.
    static func resolvedLocale(
        defaults: UserDefaults = .standard,
        preferredLanguages: [String] = Locale.preferredLanguages,
        regionCode: String? = Locale.current.region?.identifier,
        timeZoneIdentifier: String = TimeZone.current.identifier
    ) -> SupportedLocaleRegion {
        let raw = storedMode(defaults)
        if raw != autoModeValue, let explicit = SupportedLocaleRegion(rawValue: raw) {
            return explicit
        }
        return SupportedLocaleRegion.detect(
            preferredLanguages: preferredLanguages,
            regionCode: regionCode,
            timeZoneIdentifier: timeZoneIdentifier
        )
    }

    /// Evaluates how well `provider` supports `locale` so Settings can warn users
    /// when a CN/EN-centric engine is paired with a European/Middle-Eastern/SEA locale.
    static func supportLevel(
        for provider: ASRProvider,
        locale: SupportedLocaleRegion
    ) -> ProviderLocaleSupportLevel {
        switch provider {
        case .openai, .deepgram, .groq, .gemini, .elevenlabs, .assemblyai,
             .cartesia, .soniox, .mistral, .azure, .google, .grok, .aws, .apple, .magpie, .custom, .metaMuse:
            return .full
        case .tinyasr:
            return .modelDependent
        case .volcano, .bailian, .aliyun, .tencent, .iflytek, .baidu, .stepfun, .mimo, .deepseek, .sherpa:
            return locale.isCJKOrEnglish ? .full : .cjkEnglishPrimary
        #if HAS_CLOUD_SUBSCRIPTION
        case .cloud:
            return .full
        #endif
        }
    }

    /// Recommended ASR providers prioritized for the user's detected locale.
    static func recommendedASRProviders(for locale: SupportedLocaleRegion) -> [ASRProvider] {
        if locale.usesChinesePrompting {
            return [.volcano, .bailian, .deepgram, .openai, .apple]
        }
        return [.deepgram, .openai, .groq, .gemini, .elevenlabs, .apple]
    }

    /// Summarizes built-in plugin compatibility for `locale`:
    /// - Voiceprint (CAM++): acoustic embedding is language-agnostic (universal).
    /// - Pinyin Snippets: CJK-only (automatically bypassed for non-Chinese locales).
    /// - Voice MBTI & Semantic Revision & Skydive: full multilingual EN/ZH prompting.
    static func usesPinyinSnippets(for locale: SupportedLocaleRegion = resolvedLocale()) -> Bool {
        locale.usesChinesePrompting
    }
}
