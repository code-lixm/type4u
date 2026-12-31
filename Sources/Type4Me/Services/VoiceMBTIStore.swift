import Foundation
import Type4MeIntelliSenseCore

/// UserDefaults settings for the built-in Voice MBTI Habit & Dynamic Prompt plugin.
enum VoiceMBTISettings {
    static let enabledKey = "tf_voiceMBTIEnabled"
    static let injectPromptKey = "tf_voiceMBTIPromptInjectEnabled"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            enabledKey: true,
            injectPromptKey: true,
        ])
    }

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: enabledKey) == nil { return true }
        return defaults.bool(forKey: enabledKey)
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledKey)
    }

    static func isPromptInjectionEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: injectPromptKey) == nil { return true }
        return defaults.bool(forKey: injectPromptKey)
    }
}

/// Persistent, multi-Mac-syncable store for the user's Voice MBTI habit profile.
///
/// Observes dictated texts, active hours, zero-permission inferred locations
/// (from Scene Presets & keyboard/display topology), and config switches to build
/// a continuously improving dynamic prompt persona.
final class VoiceMBTIStore: @unchecked Sendable {
    static let shared = VoiceMBTIStore()
    static let didChangeNotification = Notification.Name("Type4Me.voiceMBTIDidChange")
    static let fileName = "voice-mbti-profile.json"

    private let lock = NSLock()
    private let fileURL: URL
    private let defaults: UserDefaults
    private var profile: VoiceMBTIProfile

    init(fileURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fileURL = fileURL ?? AppDataLocation.profileDirectory.appendingPathComponent(Self.fileName)
        self.profile = Self.readProfile(from: self.fileURL) ?? .empty
    }

    var currentProfile: VoiceMBTIProfile {
        lock.lock(); defer { lock.unlock() }
        return profile
    }

    func recordDictation(
        text: String,
        appCategory: ApplicationCategory,
        modeName: String,
        locationTag: String,
        at date: Date = Date()
    ) {
        guard VoiceMBTISettings.isEnabled(defaults) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        let signal = VoiceMBTISignal(
            kind: .dictation,
            text: trimmed,
            timestamp: date,
            locationTag: locationTag,
            appCategory: appCategory,
            modeName: modeName,
            isLateNight: WhisperBoostSettings.isLateNightHour(date: date)
        )
        applySignal(signal)
    }

    func recordConfigAction(
        _ kind: VoiceMBTIEventKind,
        locationTag: String = "",
        modeName: String = "",
        at date: Date = Date()
    ) {
        guard VoiceMBTISettings.isEnabled(defaults) else { return }
        let signal = VoiceMBTISignal(
            kind: kind,
            timestamp: date,
            locationTag: locationTag,
            modeName: modeName,
            isLateNight: WhisperBoostSettings.isLateNightHour(date: date)
        )
        applySignal(signal)
    }

    /// Returns the dynamic user-side prompt section to inject into LLM prompts,
    /// or `nil` when the plugin or prompt injection is disabled and no scene tone is active.
    func promptSection(
        toneOverride: ScenePresetToneOverride = .followMBTI,
        locationTag: String? = nil,
        useChinese: Bool = true
    ) -> String? {
        let mbtiActive = VoiceMBTISettings.isEnabled(defaults)
            && VoiceMBTISettings.isPromptInjectionEnabled(defaults)
        if !mbtiActive {
            // Even if MBTI learning is off, still honor explicit Scene Preset tone overrides.
            guard toneOverride != .followMBTI else { return nil }
            return VoiceMBTIEngine.promptSection(
                for: .empty,
                toneOverride: toneOverride,
                locationTag: locationTag,
                useChinese: useChinese
            )
        }
        return VoiceMBTIEngine.promptSection(
            for: currentProfile,
            toneOverride: toneOverride,
            locationTag: locationTag,
            useChinese: useChinese
        )
    }

    func reset() {
        lock.lock()
        profile = .empty
        let snapshot = profile
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func reloadFromDisk() {
        guard let loaded = Self.readProfile(from: fileURL) else { return }
        lock.lock()
        profile = loaded
        lock.unlock()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    private func applySignal(_ signal: VoiceMBTISignal) {
        lock.lock()
        VoiceMBTIEngine.observe(signal, into: &profile)
        let snapshot = profile
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    private func persist(_ snapshot: VoiceMBTIProfile) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            DebugFileLogger.log("voice-mbti: persist failed: \(error.localizedDescription)")
        }
    }

    private static func readProfile(from url: URL) -> VoiceMBTIProfile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(VoiceMBTIProfile.self, from: data)
    }
}
