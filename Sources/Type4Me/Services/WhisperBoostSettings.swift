import Foundation
import os

/// Operating mode for late-night / quiet-speech software gain enhancement.
enum WhisperBoostMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Automatically detects quiet / whispered speech above the live noise floor
    /// and smoothly boosts it (with heightened sensitivity during late-night hours
    /// 22:00–07:00) while leaving normal speaking volume untouched at 1.0x.
    case auto
    /// Forces constant soft-clipped gain (`2.4x`) regardless of loudness.
    case alwaysOn
    /// Completely disables software gain boost.
    case off

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto:     return L("智能感知", "Auto")
        case .alwaysOn: return L("始终增强", "Always On")
        case .off:      return L("关闭", "Off")
        }
    }

    /// Next mode when cycling via a single tap on a compact control tile.
    var nextInCycle: Self {
        switch self {
        case .auto:     return .alwaysOn
        case .alwaysOn: return .off
        case .off:      return .auto
        }
    }
}

/// Thread-safe, zero-allocation adaptive gain controller for quiet / late-night speech.
///
/// Tracks the live ambient noise floor and applies smooth soft-clipped gain ONLY when
/// genuine low-volume speech is detected above ambient noise — automatically relaxing
/// back to `1.0x` on normal/loud speech and never amplifying steady room noise.
final class AdaptiveWhisperGainController: @unchecked Sendable {
    static let shared = AdaptiveWhisperGainController()

    private struct State {
        var noiseFloorRMS: Float = 0.0025
        var currentGain: Float = 1.0
        var isBoosting: Bool = false
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    init() {}

    /// Resets envelope state at the beginning of a new recording session.
    func reset() {
        lock.withLock { state in
            state.noiseFloorRMS = 0.0025
            state.currentGain = 1.0
            state.isBoosting = false
        }
    }

    /// True while adaptive auto-mode is actively applying whisper gain right now.
    var isCurrentlyBoosting: Bool {
        lock.withLock { $0.isBoosting }
    }

    /// Current smoothed linear gain multiplier (`1.0` when idle / normal speech).
    var currentGain: Float {
        lock.withLock { $0.currentGain }
    }

    /// Evaluates the appropriate gain multiplier for the given 16-bit PCM chunk.
    func evaluateGain(
        forPCMData pcmData: Data,
        mode: WhisperBoostMode,
        isLateNight: Bool = WhisperBoostSettings.isLateNightHour()
    ) -> Float {
        switch mode {
        case .off:
            lock.withLock { state in
                state.currentGain = 1.0
                state.isBoosting = false
            }
            return 1.0
        case .alwaysOn:
            lock.withLock { state in
                state.currentGain = WhisperBoostSettings.defaultGain
                state.isBoosting = true
            }
            return WhisperBoostSettings.defaultGain
        case .auto:
            let rms = Self.pcmRMS(pcmData)
            return evaluateAutoGain(rms: rms, isLateNight: isLateNight)
        }
    }

    /// Pure RMS-driven adaptive gain step (exposed internally for deterministic unit tests).
    func evaluateAutoGain(rms: Float, isLateNight: Bool) -> Float {
        lock.withLock { state in
            // 1. Track ambient noise floor (fast drop on quiet frames, slow rise on steady hum).
            if rms < state.noiseFloorRMS {
                state.noiseFloorRMS = state.noiseFloorRMS * 0.75 + rms * 0.25
            } else if rms < min(0.010, state.noiseFloorRMS * 1.75) {
                state.noiseFloorRMS = state.noiseFloorRMS * 0.96 + rms * 0.04
            }
            state.noiseFloorRMS = max(0.0008, min(0.012, state.noiseFloorRMS))

            // 2. Define quiet-speech detection window above the live noise floor.
            let snrFactor: Float = isLateNight ? 1.70 : 2.05
            let minVoiceFloor: Float = isLateNight ? 0.0030 : 0.0044
            let voiceStartRMS = max(minVoiceFloor, state.noiseFloorRMS * snrFactor)
            let normalVoiceRMS: Float = isLateNight ? 0.072 : 0.058
            let targetSpeechRMS: Float = isLateNight ? 0.092 : 0.076
            let maxAutoGain: Float = isLateNight ? 2.55 : 2.15

            let targetGain: Float
            if rms < voiceStartRMS {
                // Pure silence / steady room hum: gently decay toward unity so noise isn't pumped.
                targetGain = 1.0
            } else if rms >= normalVoiceRMS {
                // Normal or loud speech: unity gain (zero coloration).
                targetGain = 1.0
            } else {
                // Genuine quiet/whispered speech: compute smooth proportional boost
                // tapering cleanly back to 1.0 as loudness approaches normal speech.
                let rawNeeded = min(maxAutoGain, max(1.15, targetSpeechRMS / max(rms, 0.004)))
                let upperProgress = max(0, min(1, (rms - voiceStartRMS) / max(0.001, normalVoiceRMS - voiceStartRMS)))
                // Smooth taper over the upper 35% of the whisper band so there is no step jump.
                let taper: Float = upperProgress > 0.65
                    ? max(0, 1.0 - (upperProgress - 0.65) / 0.35)
                    : 1.0
                targetGain = 1.0 + (rawNeeded - 1.0) * taper
            }

            // 3. Asymmetric smoothing: fast release on sudden loud speech, smooth attack on whispers.
            let alpha: Float = targetGain < state.currentGain ? 0.48 : 0.30
            state.currentGain += (targetGain - state.currentGain) * alpha
            if state.currentGain < 1.03 {
                state.currentGain = 1.0
            }
            state.isBoosting = state.currentGain >= 1.16
            return state.currentGain
        }
    }

    /// Processes a PCM16-LE chunk according to the active mode, returning untouched data
    /// when gain is unity (`<= 1.04`).
    func processChunk(
        _ rawChunk: Data,
        mode: WhisperBoostMode = WhisperBoostSettings.mode(),
        isLateNight: Bool = WhisperBoostSettings.isLateNightHour()
    ) -> Data {
        let gain = evaluateGain(forPCMData: rawChunk, mode: mode, isLateNight: isLateNight)
        guard gain > 1.04 else { return rawChunk }
        return WhisperBoostSettings.applySoftGain(to: rawChunk, gain: gain)
    }

    static func pcmRMS(_ data: Data) -> Float {
        let count = data.count / 2
        guard count > 0 else { return 0 }
        let stride = max(1, count / 256)
        var sum: Float = 0
        var sampled = 0
        data.withUnsafeBytes { raw in
            let buf = raw.bindMemory(to: Int16.self)
            var i = 0
            while i < count {
                let v = Float(Int16(littleEndian: buf[i])) / 32768.0
                sum += v * v
                sampled += 1
                i += stride
            }
        }
        guard sampled > 0 else { return 0 }
        return sqrt(sum / Float(sampled))
    }
}

/// Smart late-night & quiet-speech boost configuration.
///
/// Defaults to `.auto` (intelligent sensing) so users never have to remember to
/// manually toggle whisper mode at night or in quiet rooms.
enum WhisperBoostSettings {
    static let enabledKey = "tf_whisperBoostEnabled"
    static let modeKey = "tf_whisperBoostMode"
    static let defaultGain: Float = 2.4

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            enabledKey: false,
            modeKey: WhisperBoostMode.auto.rawValue,
        ])
    }

    static func mode(_ defaults: UserDefaults = .standard) -> WhisperBoostMode {
        if let raw = defaults.string(forKey: modeKey),
           let parsed = WhisperBoostMode(rawValue: raw) {
            return parsed
        }
        // Migrate legacy boolean toggle seamlessly: explicit `true` → `.alwaysOn`, otherwise `.auto`.
        if defaults.object(forKey: enabledKey) != nil && defaults.bool(forKey: enabledKey) {
            return .alwaysOn
        }
        return .auto
    }

    static func setMode(_ mode: WhisperBoostMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: modeKey)
        defaults.set(mode == .alwaysOn, forKey: enabledKey)
    }

    /// True when whisper boost is actively lowering detection floors right now
    /// (`.alwaysOn`, or `.auto` during late-night hours / active quiet speech).
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        switch mode(defaults) {
        case .alwaysOn:
            return true
        case .off:
            return false
        case .auto:
            return isLateNightHour() || AdaptiveWhisperGainController.shared.isCurrentlyBoosting
        }
    }

    /// Legacy boolean setter preserved for existing call sites.
    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        setMode(enabled ? .alwaysOn : .off, defaults: defaults)
    }

    /// Late-night window (22:00 – 07:00 local time) when `.auto` uses heightened
    /// whisper sensitivity automatically.
    static func isLateNightHour(date: Date = Date(), calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= 22 || hour < 7
    }

    /// Concise localized status string for menu bar & settings badges.
    static func statusSubtitle(
        for mode: WhisperBoostMode,
        isLateNight: Bool = isLateNightHour(),
        isBoostingNow: Bool = AdaptiveWhisperGainController.shared.isCurrentlyBoosting
    ) -> String {
        switch mode {
        case .auto:
            if isBoostingNow {
                return L("智能增强中", "Boosting now")
            }
            return isLateNight ? L("夜间自动感知", "Auto · Night") : L("智能感知", "Auto sense")
        case .alwaysOn:
            return L("始终 2.4× 增强", "Always 2.4×")
        case .off:
            return L("已关闭", "Off")
        }
    }

    /// Applies smooth `tanh` soft-clipped gain to 16-bit signed little-endian PCM.
    static func applySoftGain(to pcmData: Data, gain: Float = defaultGain) -> Data {
        let count = pcmData.count / 2
        guard count > 0, gain > 1.01 else { return pcmData }
        var output = Data(count: pcmData.count)
        pcmData.withUnsafeBytes { rawIn in
            output.withUnsafeMutableBytes { rawOut in
                let src = rawIn.bindMemory(to: Int16.self)
                let dst = rawOut.bindMemory(to: Int16.self)
                for i in 0..<count {
                    let normalized = Float(Int16(littleEndian: src[i])) / 32768.0
                    let boosted = tanhf(normalized * gain)
                    let clamped = max(-1.0, min(1.0, boosted))
                    dst[i] = Int16(clamped * 32767.0).littleEndian
                }
            }
        }
        return output
    }
}
