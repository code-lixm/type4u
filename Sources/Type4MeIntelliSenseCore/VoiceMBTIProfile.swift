import Foundation

/// Optional tone steering override attached to a workspace scene preset.
public enum ScenePresetToneOverride: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Follow the learned Voice MBTI persona directives automatically.
    case followMBTI
    /// Extra crisp, conclusion-first, zero filler (ideal for office / terminal work).
    case conciseDirect
    /// Natural, warm, conversational tone (ideal for home / messaging).
    case warmNatural
    /// Emphasize clear bullet / numbered structure for long thoughts.
    case structured

    public var id: String { rawValue }
}

/// Behavioral event categories observed by the Voice MBTI Habit Engine.
public enum VoiceMBTIEventKind: String, Codable, Sendable {
    case dictation
    case semanticRevise
    case modeSwitch
    case presetSwitch
    case settingToggle
}

/// Continuous four-axis MBTI-inspired voice-input trait scores (`0.0 ... 1.0`).
///
/// Each axis maps directly to observable dictation & configuration signals so
/// the resulting profile meaningfully improves LLM prompt quality:
/// - `extraversion` (`>= 0.5` -> `E`, `< 0.5` -> `I`): expressive/conversational vs concise/restrained
/// - `intuition`    (`>= 0.5` -> `N`, `< 0.5` -> `S`): abstract/technical/conceptual vs concrete/factual/step-by-step
/// - `thinking`     (`>= 0.5` -> `T`, `< 0.5` -> `F`): direct/conclusion-first vs warm/diplomatic/empathetic
/// - `judging`      (`>= 0.5` -> `J`, `< 0.5` -> `P`): structured/planned/list-driven vs spontaneous/exploratory
public struct VoiceMBTIAxisScores: Codable, Equatable, Sendable {
    public var extraversion: Double
    public var intuition: Double
    public var thinking: Double
    public var judging: Double

    public static let neutral = VoiceMBTIAxisScores(
        extraversion: 0.5,
        intuition: 0.5,
        thinking: 0.5,
        judging: 0.5
    )

    public init(
        extraversion: Double = 0.5,
        intuition: Double = 0.5,
        thinking: Double = 0.5,
        judging: Double = 0.5
    ) {
        self.extraversion = Self.clamp(extraversion)
        self.intuition = Self.clamp(intuition)
        self.thinking = Self.clamp(thinking)
        self.judging = Self.clamp(judging)
    }

    public var mbtiCode: String {
        let e = extraversion >= 0.5 ? "E" : "I"
        let n = intuition >= 0.5 ? "N" : "S"
        let t = thinking >= 0.5 ? "T" : "F"
        let j = judging >= 0.5 ? "J" : "P"
        return e + n + t + j
    }

    /// Distance from neutral (`0.5`) across all 4 axes, `0...1`.
    public var distinctiveness: Double {
        let meanDev = (
            abs(extraversion - 0.5)
            + abs(intuition - 0.5)
            + abs(thinking - 0.5)
            + abs(judging - 0.5)
        ) / 2.0
        return Self.clamp(meanDev)
    }

    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return max(0.05, min(0.95, value))
    }
}

/// One privacy-safe behavioral observation captured from dictation or config switches.
public struct VoiceMBTISignal: Sendable {
    public let kind: VoiceMBTIEventKind
    public let text: String
    public let timestamp: Date
    /// Zero-permission inferred environment/location tag (e.g. "公司工位", "家里书房", "笔记本便携").
    public let locationTag: String
    public let appCategory: ApplicationCategory
    public let modeName: String
    public let isLateNight: Bool

    public init(
        kind: VoiceMBTIEventKind,
        text: String = "",
        timestamp: Date = Date(),
        locationTag: String = "",
        appCategory: ApplicationCategory = .other,
        modeName: String = "",
        isLateNight: Bool = false
    ) {
        self.kind = kind
        self.text = text
        self.timestamp = timestamp
        self.locationTag = locationTag
        self.appCategory = appCategory
        self.modeName = modeName
        self.isLateNight = isLateNight
    }
}

/// Persistent, multi-Mac-syncable Voice MBTI habit profile.
/// Stores ONLY aggregate counters & trait scores — never raw dictation text.
public struct VoiceMBTIProfile: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var scores: VoiceMBTIAxisScores
    public var sampleCount: Int
    public var reviseCount: Int
    public var configSwitchCount: Int
    public var hourlyHistogram: [Int]
    public var locationCounts: [String: Int]
    public var appCategoryCounts: [String: Int]
    public var updatedAt: Date

    public static var empty: VoiceMBTIProfile {
        VoiceMBTIProfile(
            version: currentVersion,
            scores: .neutral,
            sampleCount: 0,
            reviseCount: 0,
            configSwitchCount: 0,
            hourlyHistogram: Array(repeating: 0, count: 24),
            locationCounts: [:],
            appCategoryCounts: [:],
            updatedAt: Date()
        )
    }

    public init(
        version: Int = currentVersion,
        scores: VoiceMBTIAxisScores = .neutral,
        sampleCount: Int = 0,
        reviseCount: Int = 0,
        configSwitchCount: Int = 0,
        hourlyHistogram: [Int] = Array(repeating: 0, count: 24),
        locationCounts: [String: Int] = [:],
        appCategoryCounts: [String: Int] = [:],
        updatedAt: Date = Date()
    ) {
        self.version = version
        self.scores = scores
        self.sampleCount = sampleCount
        self.reviseCount = reviseCount
        self.configSwitchCount = configSwitchCount
        self.hourlyHistogram = hourlyHistogram.count == 24 ? hourlyHistogram : Array(repeating: 0, count: 24)
        self.locationCounts = locationCounts
        self.appCategoryCounts = appCategoryCounts
        self.updatedAt = updatedAt
    }

    /// Confidence grows smoothly from `0` to `1` as samples accumulate (reaches 1.0 at 20 samples).
    public var confidence: Double {
        min(1.0, Double(sampleCount) / 20.0)
    }

    public var mbtiCode: String {
        scores.mbtiCode
    }

    /// Dominant inferred location/environment tag from zero-permission context history.
    public var topLocationTag: String? {
        locationCounts
            .filter { !$0.key.isEmpty }
            .max(by: { $0.value < $1.value })?
            .key
    }

    /// Dominant active time window label (ZH / EN).
    public func peakTimeWindow(isChinese: Bool) -> String {
        let total = hourlyHistogram.reduce(0, +)
        guard total > 0 else { return isChinese ? "学习中" : "Learning" }
        let morning = (6..<12).reduce(0) { $0 + hourlyHistogram[$1] }
        let afternoon = (12..<19).reduce(0) { $0 + hourlyHistogram[$1] }
        let evening = (19..<23).reduce(0) { $0 + hourlyHistogram[$1] }
        let lateNight = hourlyHistogram[23] + (0..<6).reduce(0) { $0 + hourlyHistogram[$1] }

        let buckets: [(Int, String, String)] = [
            (morning, "上午专注型 (06–12点)", "Morning Focused (06–12h)"),
            (afternoon, "午后高产型 (12–19点)", "Afternoon Builder (12–19h)"),
            (evening, "晚间推进型 (19–23点)", "Evening Sprinters (19–23h)"),
            (lateNight, "深夜灵感型 (23–06点)", "Late-Night Owl (23–06h)"),
        ]
        guard let best = buckets.max(by: { $0.0 < $1.0 }) else {
            return isChinese ? "全天均衡" : "Balanced"
        }
        return isChinese ? best.1 : best.2
    }

    /// Human-friendly custom voice-input archetype title for each of the 16 MBTI types.
    public func archetypeTitle(isChinese: Bool) -> String {
        let table: [String: (String, String)] = [
            "INTJ": ("极简架构师", "Minimalist Architect"),
            "INTP": ("逻辑探险家", "Logic Explorer"),
            "ENTJ": ("高效指挥官", "Decisive Commander"),
            "ENTP": ("灵感火花手", "Idea Catalyst"),
            "INFJ": ("洞察叙述者", "Insightful Narrator"),
            "INFP": ("细腻创作者", "Nuanced Creator"),
            "ENFJ": ("温度协调者", "Warm Facilitator"),
            "ENFP": ("发散表达者", "Expressive Diverger"),
            "ISTJ": ("精准执行者", "Precision Executor"),
            "ISFJ": ("稳妥守护者", "Thoughtful Steward"),
            "ESTJ": ("清晰推进者", "Clear Organizer"),
            "ESFJ": ("亲和沟通者", "Friendly Communicator"),
            "ISTP": ("硬核实干家", "Pragmatic Craftsperson"),
            "ISFP": ("轻快记录者", "Effortless Chronicler"),
            "ESTP": ("闪电行动派", "Rapid Responder"),
            "ESFP": ("活力畅谈者", "Lively Conversationalist"),
        ]
        let pair = table[mbtiCode] ?? ("个性表达者", "Adaptive Speaker")
        return isChinese ? pair.0 : pair.1
    }
}

/// Pure, deterministic habit-analysis engine powering the Voice MBTI plugin.
public enum VoiceMBTIEngine {

    private static let abstractTerms = [
        "架构", "模型", "插件", "协议", "抽象", "本质", "第一性", "设计", "方案", "策略",
        "系统", "机制", "思路", "逻辑", "内核", "异步", "同步", "接口", "生态", "框架",
        "architecture", "plugin", "prompt", "agent", "api", "sdk", "pipeline", "sync", "model", "system",
    ]

    private static let directThinkingTerms = [
        "直接", "先给", "结论", "根因", "修复", "报错", "必须", "不要", "马上", "搞定",
        "检查", "验证", "测试", "提交", "部署", "优化", "重构", "fix", "debug", "test", "deploy",
    ]

    private static let warmFeelingTerms = [
        "谢谢", "麻烦", "辛苦", "不好意思", "请问", "觉得", "希望", "感觉", "开心", "抱歉",
        "打扰", "感谢", "大家", "帮忙", "thanks", "please", "sorry", "appreciate", "hope",
    ]

    private static let structuredJudgingTerms = [
        "第一", "第二", "首先", "其次", "最后", "步骤", "清单", "待办", "日程", "计划",
        "总结", "安排", "几点", "明天", "下周", "截止", "1.", "2.", "todo", "schedule",
    ]

    private static let expressiveExtravertTerms = [
        "哈哈", "太好了", "哇", "真的", "超", "大家", "一起", "聊聊", "你看", "对吧", "！", "!",
    ]

    /// Incorporates one observed dictation or configuration-switch event into `profile`.
    public static func observe(
        _ signal: VoiceMBTISignal,
        into profile: inout VoiceMBTIProfile,
        calendar: Calendar = .current
    ) {
        let hour = calendar.component(.hour, from: signal.timestamp)
        if hour >= 0 && hour < 24 {
            if profile.hourlyHistogram.count != 24 {
                profile.hourlyHistogram = Array(repeating: 0, count: 24)
            }
            profile.hourlyHistogram[hour] += 1
        }
        let loc = signal.locationTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if !loc.isEmpty {
            profile.locationCounts[loc, default: 0] += 1
        }
        if signal.appCategory != .other {
            profile.appCategoryCounts[signal.appCategory.rawValue, default: 0] += 1
        }

        // Faster learning rate during initial calibration, then steady exponential tracking.
        let baseAlpha = signal.kind == .dictation
            ? max(0.05, min(0.24, 1.0 / Double(profile.sampleCount + 4)))
            : 0.04

        var targetE = profile.scores.extraversion
        var targetN = profile.scores.intuition
        var targetT = profile.scores.thinking
        var targetJ = profile.scores.judging

        switch signal.kind {
        case .dictation:
            profile.sampleCount += 1
            let text = signal.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = text.lowercased()
            let charCount = text.count

            // 1. E vs I: messaging/long expressive speech pushes E; terse terminal/late-night pushes I.
            var eEvidence = 0.50
            if charCount >= 45 { eEvidence += 0.14 } else if charCount <= 16 { eEvidence -= 0.15 }
            if signal.appCategory == .messaging { eEvidence += 0.14 }
            if signal.appCategory == .terminal || signal.appCategory == .development { eEvidence -= 0.12 }
            if signal.isLateNight { eEvidence -= 0.10 }
            let eHits = countMatches(in: lower, terms: expressiveExtravertTerms)
            eEvidence += min(0.20, Double(eHits) * 0.08)
            targetE = clamp01(eEvidence)

            // 2. N vs S: abstract/technical/bilingual terms push N; concrete numbers/paths/dates push S.
            var nEvidence = 0.50
            let nHits = countMatches(in: lower, terms: abstractTerms)
            nEvidence += min(0.32, Double(nHits) * 0.11)
            let latinLetters = text.unicodeScalars.filter { ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122) }.count
            if charCount > 0 && Double(latinLetters) / Double(charCount) >= 0.15 {
                nEvidence += 0.12
            }
            let digitCount = text.unicodeScalars.filter { $0.value >= 48 && $0.value <= 57 }.count
            if digitCount >= 4 && nHits == 0 {
                nEvidence -= 0.18
            }
            if signal.appCategory == .development || signal.appCategory == .terminal {
                nEvidence += 0.08
            }
            targetN = clamp01(nEvidence)

            // 3. T vs F: directive/task/dev speech pushes T; polite/empathetic phrasing pushes F.
            var tEvidence = 0.50
            let tHits = countMatches(in: lower, terms: directThinkingTerms)
            let fHits = countMatches(in: lower, terms: warmFeelingTerms)
            tEvidence += min(0.32, Double(tHits) * 0.11)
            tEvidence -= min(0.32, Double(fHits) * 0.12)
            if signal.appCategory == .terminal || signal.appCategory == .development { tEvidence += 0.10 }
            if signal.appCategory == .email { tEvidence -= 0.06 }
            targetT = clamp01(tEvidence)

            // 4. J vs P: structured markers / todo / scheduled daytime work push J; late-night / short bursts push P.
            var jEvidence = 0.50
            let jHits = countMatches(in: lower, terms: structuredJudgingTerms)
            jEvidence += min(0.30, Double(jHits) * 0.12)
            if signal.modeName.contains("待办") || signal.modeName.lowercased().contains("todo") || signal.modeName.contains("润色") {
                jEvidence += 0.16
            }
            if signal.isLateNight { jEvidence -= 0.10 }
            if text.contains("顺便") || text.contains("或者") || text.contains("随便") {
                jEvidence -= 0.12
            }
            targetJ = clamp01(jEvidence)

        case .semanticRevise:
            profile.reviseCount += 1
            // Frequent in-place precision edits signal strong Thinking + Judging exactness.
            targetT = min(0.95, profile.scores.thinking + 0.18)
            targetJ = min(0.95, profile.scores.judging + 0.14)

        case .modeSwitch, .presetSwitch, .settingToggle:
            profile.configSwitchCount += 1
            // Active workflow customization indicates systematic J + exploratory N/T control.
            targetJ = min(0.95, profile.scores.judging + 0.12)
            targetN = min(0.95, profile.scores.intuition + 0.08)
        }

        profile.scores.extraversion = VoiceMBTIAxisScores.clamp(profile.scores.extraversion + (targetE - profile.scores.extraversion) * baseAlpha)
        profile.scores.intuition = VoiceMBTIAxisScores.clamp(profile.scores.intuition + (targetN - profile.scores.intuition) * baseAlpha)
        profile.scores.thinking = VoiceMBTIAxisScores.clamp(profile.scores.thinking + (targetT - profile.scores.thinking) * baseAlpha)
        profile.scores.judging = VoiceMBTIAxisScores.clamp(profile.scores.judging + (targetJ - profile.scores.judging) * baseAlpha)
        profile.updatedAt = signal.timestamp
    }

    /// Generates concise, high-signal prompt directives tailored to the learned MBTI profile
    /// and any active Scene Preset tone override. Returns empty until enough samples exist
    /// (unless the user's active scene explicitly overrides tone).
    public static func promptDirectives(
        for profile: VoiceMBTIProfile,
        toneOverride: ScenePresetToneOverride = .followMBTI,
        locationTag: String? = nil,
        useChinese: Bool = true
    ) -> [String] {
        var directives: [String] = []

        switch toneOverride {
        case .conciseDirect:
            directives.append(useChinese
                ? "当前处于高效办公场景：结论先行、措辞克制干练，删除寒暄与冗余过渡词"
                : "Active scene is high-efficiency work: lead with conclusions, keep phrasing crisp, drop filler transitions")
        case .warmNatural:
            directives.append(useChinese
                ? "当前处于日常轻松场景：保留自然亲切的口语节奏，不过度生硬书面化"
                : "Active scene is casual/home: preserve a warm, natural conversational flow without over-formalizing")
        case .structured:
            directives.append(useChinese
                ? "当前处于结构化整理场景：包含多个要点时主动整理为清晰的分点或编号列表"
                : "Active scene is structured writing: organize multi-point thoughts into crisp bulleted or numbered lists")
        case .followMBTI:
            break
        }

        // Wait for at least 3 samples before injecting learned MBTI tendencies.
        guard profile.sampleCount >= 3 else {
            return directives
        }

        let s = profile.scores
        if toneOverride == .followMBTI {
            if s.thinking >= 0.56 {
                directives.append(useChinese
                    ? "偏好直给高效表达（T）：直接陈述重点与动作，不额外补客套或缓和垫话"
                    : "Prefers direct, action-first communication (T): state conclusions and actions plainly without added fluff")
            } else if s.thinking <= 0.44 {
                directives.append(useChinese
                    ? "偏好温和友好表达（F）：保留适度礼貌与共情语气，避免把语气改得生硬命令式"
                    : "Prefers warm, polite communication (F): preserve friendly and empathetic phrasing without sounding blunt")
            }

            if s.extraversion <= 0.44 {
                directives.append(useChinese
                    ? "偏好凝练克制（I）：收紧口语冗余与重复句，句子干净紧凑"
                    : "Prefers concise phrasing (I): tighten spoken repetition into crisp, compact sentences")
            } else if s.extraversion >= 0.56 {
                directives.append(useChinese
                    ? "偏好鲜活自然表达（E）：保留说话人原有的互动感、强调语气与生动用词"
                    : "Prefers expressive, engaging tone (E): preserve natural energy, emphasis, and conversational voice")
            }
        }

        if s.intuition >= 0.56 {
            directives.append(useChinese
                ? "高频使用概念与中英技术词（N）：精准保留英文术语、缩写、命令与框架名，不机械意译"
                : "Frequently uses technical and conceptual terms (N): preserve technical identifiers, acronyms, commands, and library names verbatim")
        } else if s.intuition <= 0.44 {
            directives.append(useChinese
                ? "注重事实细节（S）：严格保留具体数字、日期、路径与操作步骤，不做抽象概括"
                : "Detail-focused speaker (S): preserve exact numbers, dates, file paths, and step-by-step details faithfully")
        }

        if toneOverride != .structured {
            if s.judging >= 0.56 {
                directives.append(useChinese
                    ? "偏好结构清晰（J）：并列事项或步骤自动整理出清爽层次与明确收口"
                    : "Prefers clear structure (J): organize parallel items or steps into clean hierarchy")
            } else if s.judging <= 0.44 {
                directives.append(useChinese
                    ? "偏好随性发散记录（P）：顺着自然语流输出，不强行套用刻板模板或多余标题"
                    : "Prefers natural free-flowing notes (P): follow the speaker's organic cadence without rigid templates")
            }
        }

        if let loc = locationTag?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty, directives.count < 4 {
            if loc.contains("深夜") || loc.contains("家") || loc.lowercased().contains("home") {
                directives.append(useChinese
                    ? "当前环境「\(loc)」：语流以顺畅自然记录为主"
                    : "Current environment '\(loc)': prioritize smooth, effortless dictation capture")
            }
        }

        return Array(directives.prefix(4))
    }

    /// Formats a dynamic user-side prompt block (kept outside `staticSystemPrefix` so
    /// upstream LLM prefix caching stays 100% intact).
    public static func promptSection(
        for profile: VoiceMBTIProfile,
        toneOverride: ScenePresetToneOverride = .followMBTI,
        locationTag: String? = nil,
        useChinese: Bool = true
    ) -> String? {
        let directives = promptDirectives(
            for: profile,
            toneOverride: toneOverride,
            locationTag: locationTag,
            useChinese: useChinese
        )
        guard !directives.isEmpty else { return nil }
        let bullets = directives.map { "- \($0)" }.joined(separator: "\n")
        if !useChinese {
            let header = profile.sampleCount >= 3
                ? "# Speaker Habit Persona (\(profile.mbtiCode) · \(profile.archetypeTitle(isChinese: false)))"
                : "# Active Scene Style"
            return """
            \(header)
            Use strictly to match communication style; never alter facts, self-corrections, or safety boundaries:
            \(bullets)
            """
        }
        let header: String
        if profile.sampleCount >= 3 {
            header = "# 用户个性习惯画像（\(profile.mbtiCode) · \(profile.archetypeTitle(isChinese: true))）"
        } else {
            header = "# 当前场景表达风格"
        }
        return """
        \(header)
        仅用于贴合用户表达风格，严禁改变口述事实、自我修正结论或输出边界：
        \(bullets)
        """
    }

    private static func countMatches(in text: String, terms: [String]) -> Int {
        var hits = 0
        for term in terms where text.contains(term) {
            hits += 1
        }
        return hits
    }

    private static func clamp01(_ v: Double) -> Double {
        max(0.05, min(0.95, v))
    }
}
