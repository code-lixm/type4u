import Foundation

/// Mainstream countries/languages supported natively across Type4U's prompts,
/// ASR locale defaults, voiceprint calibration passages, and plugin routing.
/// Any unmatched system locale or timezone gracefully falls back to `.en` (English).
public enum SupportedLocaleRegion: String, CaseIterable, Codable, Identifiable, Sendable {
    case en = "en"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case ja = "ja"
    case ko = "ko"
    case es = "es"
    case fr = "fr"
    case de = "de"
    case ptBR = "pt-BR"
    case it = "it"
    case ru = "ru"
    case ar = "ar"
    case hi = "hi"
    case th = "th"
    case vi = "vi"
    case id = "id"
    case tr = "tr"
    case nl = "nl"

    public var id: String { rawValue }

    /// Native endonym displayed in pickers so any user recognizes their language immediately.
    public var nativeDisplayName: String {
        switch self {
        case .en:     return "English"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .ja:     return "日本語"
        case .ko:     return "한국어"
        case .es:     return "Español"
        case .fr:     return "Français"
        case .de:     return "Deutsch"
        case .ptBR:   return "Português (BR)"
        case .it:     return "Italiano"
        case .ru:     return "Русский"
        case .ar:     return "العربية"
        case .hi:     return "हिन्दी"
        case .th:     return "ไทย"
        case .vi:     return "Tiếng Việt"
        case .id:     return "Bahasa Indonesia"
        case .tr:     return "Türkçe"
        case .nl:     return "Nederlands"
        }
    }

    public var englishName: String {
        switch self {
        case .en:     return "English"
        case .zhHans: return "Chinese (Simplified)"
        case .zhHant: return "Chinese (Traditional)"
        case .ja:     return "Japanese"
        case .ko:     return "Korean"
        case .es:     return "Spanish"
        case .fr:     return "French"
        case .de:     return "German"
        case .ptBR:   return "Portuguese (Brazil)"
        case .it:     return "Italian"
        case .ru:     return "Russian"
        case .ar:     return "Arabic"
        case .hi:     return "Hindi"
        case .th:     return "Thai"
        case .vi:     return "Vietnamese"
        case .id:     return "Indonesian"
        case .tr:     return "Turkish"
        case .nl:     return "Dutch"
        }
    }

    /// Standard BCP-47 locale identifier used by Apple Speech, Whisper, Deepgram, and formatters.
    public var bcp47Locale: String {
        switch self {
        case .en:     return "en-US"
        case .zhHans: return "zh-CN"
        case .zhHant: return "zh-TW"
        case .ja:     return "ja-JP"
        case .ko:     return "ko-KR"
        case .es:     return "es-ES"
        case .fr:     return "fr-FR"
        case .de:     return "de-DE"
        case .ptBR:   return "pt-BR"
        case .it:     return "it-IT"
        case .ru:     return "ru-RU"
        case .ar:     return "ar-SA"
        case .hi:     return "hi-IN"
        case .th:     return "th-TH"
        case .vi:     return "vi-VN"
        case .id:     return "id-ID"
        case .tr:     return "tr-TR"
        case .nl:     return "nl-NL"
        }
    }

    /// Two-letter ISO 639-1 language code.
    public var iso639Code: String {
        switch self {
        case .zhHans, .zhHant: return "zh"
        case .ptBR: return "pt"
        default: return rawValue
        }
    }

    /// Whether Chinese-optimized prompt prefixes and CJK pinyin matching apply.
    public var usesChinesePrompting: Bool {
        self == .zhHans || self == .zhHant
    }

    /// Whether CJK-oriented ASR engines (Volcano, Bailian, Baidu, Tencent, SenseVoice)
    /// are considered primary tier-1 matches for this locale.
    public var isCJKOrEnglish: Bool {
        self == .en || self == .zhHans || self == .zhHant || self == .ja || self == .ko
    }

    /// Concise locale-specific writing & script preservation instruction injected into
    /// international LLM prompts without mutating the cached static system prefix.
    public var promptLanguageDirective: String? {
        switch self {
        case .zhHans:
            return nil
        case .zhHant:
            return "Active locale is Traditional Chinese (繁體中文): preserve Traditional Chinese characters, natural Taiwanese/HK phrasing, and full-width punctuation."
        case .en:
            return "Active locale is English: use clean natural English punctuation, capitalization, and concise phrasing; keep code/paths verbatim."
        case .ja:
            return "Active locale is Japanese (日本語): preserve natural kanji/kana, Japanese punctuation (。、), and the speaker's polite or casual register (敬語/タメ口) without translating to English."
        case .ko:
            return "Active locale is Korean (한국어): preserve accurate Hangul spacing (띄어쓰기) and the speaker's honorific level (존댓말/반말) without translating to English."
        case .es:
            return "Active locale is Spanish (Español): preserve accurate accents, ñ, and inverted punctuation (¿¡) naturally."
        case .fr:
            return "Active locale is French (Français): preserve French diacritics, apostrophes, and natural punctuation spacing."
        case .de:
            return "Active locale is German (Deutsch): preserve noun capitalization, umlauts (ä/ö/ü/ß), and compound words accurately."
        case .ptBR:
            return "Active locale is Brazilian Portuguese (Português): preserve diacritics (ç, ã, õ, é) and natural Brazilian phrasing."
        case .it:
            return "Active locale is Italian (Italiano): preserve accents, apostrophes, and natural Italian phrasing."
        case .ru:
            return "Active locale is Russian (Русский): preserve Cyrillic orthography, punctuation, and technical Latin terms verbatim."
        case .ar:
            return "Active locale is Arabic (العربية): preserve natural Modern Standard or spoken Arabic script (RTL) and keep Latin technical identifiers verbatim."
        case .hi:
            return "Active locale is Hindi (हिन्दी): preserve Devanagari script or Hinglish exactly as spoken without forcing translation."
        case .th:
            return "Active locale is Thai (ไทย): preserve natural Thai spacing and tone marks without inserting artificial Western punctuation."
        case .vi:
            return "Active locale is Vietnamese (Tiếng Việt): preserve all Vietnamese diacritics and tone marks accurately."
        case .id:
            return "Active locale is Indonesian (Bahasa Indonesia): keep natural Indonesian phrasing and preserve English technical terms."
        case .tr:
            return "Active locale is Turkish (Türkçe): preserve Turkish dotted/dotless i (İ/ı), ş, ğ, ç, ö, ü accurately."
        case .nl:
            return "Active locale is Dutch (Nederlands): preserve natural Dutch compound nouns and punctuation."
        }
    }

    /// Guided reading passage (~15-20s of balanced phonemes) for local CAM++ voiceprint
    /// auto-calibration so non-Chinese users calibrate naturally in their own language.
    public var voiceprintCalibrationPassage: String {
        switch self {
        case .zhHans:
            return "今天天气很好，我准备用语音输入记录一段话。请保持正常语速，把这段文字完整地读一遍：上午我们讨论了下周的发布计划、测试范围以及客户反馈的跟进安排，下午三点再一起确认最终的时间表；如果中间有需要补充的内容，可以随时记下来。读完以后请停下来，不要说话。"
        case .zhHant:
            return "今天天氣很好，我準備用語音輸入記錄一段話。請保持正常語速，把這段文字完整地讀一遍：上午我們討論了下週的發布計畫、測試範圍以及客戶回饋的跟進安排，下午三點再一起確認最終的時間表；如果中間有需要補充的內容，可以隨時記下來。讀完以後請停下來，不要說話。"
        case .ja:
            return "今日はいい天気ですね。これから音声入力のテストのために、普段どおりの速さでこの文章を最後まで読み上げます。午前中は来週のリリース計画とテスト範囲、お客様からのフィードバック対応について確認しました。午後三時に最終スケジュールを確定する予定です。読み終わったら静かにお待ちください。"
        case .ko:
            return "오늘 날씨가 참 좋습니다. 지금부터 음성 인식 보정을 위해 평소 말투와 속도로 이 문장을 끝까지 읽어 보겠습니다. 오전에는 다음 주 출시 일정과 테스트 범위, 그리고 사용자 피드백 반영 계획을 논의했습니다. 오후 세 시에 최종 일정을 확정할 예정입니다. 다 읽으신 뒤에는 잠시 멈춰 주세요."
        case .es:
            return "Hoy hace un día excelente para calibrar mi voz con total naturalidad. Por la mañana revisamos el plan de lanzamiento de la próxima semana, las pruebas pendientes y los comentarios de los usuarios. A las tres de la tarde confirmaremos el calendario final y añadiremos cualquier nota adicional antes de terminar."
        case .fr:
            return "Il fait très beau aujourd'hui et je vais lire ce court passage à mon rythme habituel pour calibrer ma voix. Ce matin, nous avons revu le planning de la prochaine version, les tests essentiels et les retours des utilisateurs. À quinze heures, nous confirmerons le calendrier définitif avant de conclure."
        case .de:
            return "Heute ist ein klarer Tag und ich lese diesen kurzen Text in meiner normalen Sprechgeschwindigkeit zur Stimmkalibrierung vor. Am Vormittag haben wir den Zeitplan für die nächste Version, die wichtigsten Tests und das Feedback der Nutzer besprochen. Um fünfzehn Uhr bestätigen wir den finalen Ablauf."
        case .ptBR:
            return "Hoje o dia está ótimo e vou ler este breve texto no meu ritmo natural para calibrar minha voz. Pela manhã revisamos o plano de lançamento da próxima semana, os testes principais e o retorno dos usuários. Às três da tarde vamos confirmar o cronograma final e registrar qualquer detalhe extra."
        default:
            return "Today is a clear day, and I am reading this short passage at my normal speaking pace to calibrate my voiceprint. This morning we reviewed next week's release plan, core test coverage, and customer feedback follow-ups. At three o'clock this afternoon we will confirm the final schedule and note any remaining details."
        }
    }

    // MARK: - Automatic Detection (System Language + Region + TimeZone, Fallback -> English)

    /// Detects the best matching supported locale from system preferences and timezone.
    /// Priority:
    /// 1. Explicit match against `preferredLanguages` (respects user's macOS language list).
    /// 2. If preferred language is English or unmatched, checks `timeZoneIdentifier` & `regionCode`
    ///    only when `preferTimeZoneOverGenericEnglish` is enabled, or when preferred languages
    ///    contained no recognized code.
    /// 3. Falls back cleanly to `.en` (English) for any unsupported locale/region.
    public static func detect(
        preferredLanguages: [String] = Locale.preferredLanguages,
        regionCode: String? = Locale.current.region?.identifier,
        timeZoneIdentifier: String = TimeZone.current.identifier,
        preferTimeZoneWhenEnglish: Bool = false
    ) -> SupportedLocaleRegion {
        var matchedFromLanguage: SupportedLocaleRegion?
        for lang in preferredLanguages {
            if let parsed = fromLanguageTag(lang) {
                matchedFromLanguage = parsed
                break
            }
        }

        if let lang = matchedFromLanguage {
            if lang == .en && preferTimeZoneWhenEnglish {
                if let tzMatch = fromTimeZone(timeZoneIdentifier) {
                    return tzMatch
                }
            }
            return lang
        }

        if let tzMatch = fromTimeZone(timeZoneIdentifier) {
            return tzMatch
        }
        if let reg = regionCode, let regMatch = fromRegionCode(reg) {
            return regMatch
        }
        return .en
    }

    /// Parses a BCP-47 / Apple preferred language tag (e.g. `"zh-Hans-CN"`, `"ja-JP"`, `"pt-BR"`).
    public static func fromLanguageTag(_ tag: String) -> SupportedLocaleRegion? {
        let lower = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        guard !lower.isEmpty else { return nil }

        if lower.hasPrefix("zh") {
            if lower.contains("hant") || lower.contains("-tw") || lower.contains("-hk") || lower.contains("-mo") {
                return .zhHant
            }
            return .zhHans
        }
        if lower.hasPrefix("en") { return .en }
        if lower.hasPrefix("ja") { return .ja }
        if lower.hasPrefix("ko") { return .ko }
        if lower.hasPrefix("es") { return .es }
        if lower.hasPrefix("fr") { return .fr }
        if lower.hasPrefix("de") { return .de }
        if lower.hasPrefix("pt") { return .ptBR }
        if lower.hasPrefix("it") { return .it }
        if lower.hasPrefix("ru") { return .ru }
        if lower.hasPrefix("ar") { return .ar }
        if lower.hasPrefix("hi") { return .hi }
        if lower.hasPrefix("th") { return .th }
        if lower.hasPrefix("vi") { return .vi }
        if lower.hasPrefix("id") || lower.hasPrefix("in-") { return .id }
        if lower.hasPrefix("tr") { return .tr }
        if lower.hasPrefix("nl") { return .nl }
        return nil
    }

    /// Infers mainstream locale from IANA TimeZone identifier (e.g. `"Asia/Tokyo"` -> `.ja`).
    public static func fromTimeZone(_ identifier: String) -> SupportedLocaleRegion? {
        let tz = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        switch tz {
        case "Asia/Shanghai", "Asia/Chongqing", "Asia/Harbin", "Asia/Urumqi", "Asia/Beijing":
            return .zhHans
        case "Asia/Taipei", "Asia/Hong_Kong", "Asia/Macau":
            return .zhHant
        case "Asia/Tokyo":
            return .ja
        case "Asia/Seoul":
            return .ko
        case "Europe/Madrid", "America/Mexico_City", "America/Bogota", "America/Lima",
             "America/Santiago", "America/Argentina/Buenos_Aires":
            return .es
        case "Europe/Paris", "Europe/Brussels":
            return .fr
        case "Europe/Berlin", "Europe/Vienna", "Europe/Zurich":
            return .de
        case "America/Sao_Paulo", "Europe/Lisbon":
            return .ptBR
        case "Europe/Rome":
            return .it
        case "Europe/Moscow", "Asia/Yekaterinburg", "Asia/Novosibirsk", "Asia/Vladivostok":
            return .ru
        case "Asia/Riyadh", "Asia/Dubai", "Asia/Qatar", "Africa/Cairo":
            return .ar
        case "Asia/Kolkata", "Asia/Calcutta":
            return .hi
        case "Asia/Bangkok":
            return .th
        case "Asia/Ho_Chi_Minh", "Asia/Saigon":
            return .vi
        case "Asia/Jakarta", "Asia/Makassar", "Asia/Jayapura":
            return .id
        case "Europe/Istanbul", "Asia/Istanbul":
            return .tr
        case "Europe/Amsterdam":
            return .nl
        case "America/New_York", "America/Los_Angeles", "America/Chicago", "America/Denver",
             "Europe/London", "Australia/Sydney", "Australia/Melbourne", "Pacific/Auckland",
             "America/Toronto", "America/Vancouver", "Asia/Singapore":
            return .en
        default:
            return nil
        }
    }

    /// Infers mainstream locale from ISO-3166-1 alpha-2 country/region code.
    public static func fromRegionCode(_ code: String) -> SupportedLocaleRegion? {
        switch code.uppercased() {
        case "CN": return .zhHans
        case "TW", "HK", "MO": return .zhHant
        case "JP": return .ja
        case "KR": return .ko
        case "ES", "MX", "AR", "CO", "CL", "PE": return .es
        case "FR", "BE": return .fr
        case "DE", "AT": return .de
        case "BR", "PT": return .ptBR
        case "IT": return .it
        case "RU": return .ru
        case "SA", "AE", "EG", "QA", "KW": return .ar
        case "IN": return .hi
        case "TH": return .th
        case "VN": return .vi
        case "ID": return .id
        case "TR": return .tr
        case "NL": return .nl
        case "US", "GB", "CA", "AU", "NZ", "IE", "SG": return .en
        default: return nil
        }
    }
}
