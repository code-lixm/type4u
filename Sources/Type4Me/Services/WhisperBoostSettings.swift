import Foundation

/// Whisper / quiet-room mode: boosts soft speech via soft-clipped software gain
/// so low-volume dictation stays clear without clipping loud transients.
enum WhisperBoostSettings {
    static let enabledKey = "tf_whisperBoostEnabled"
    static let defaultGain: Float = 2.4

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [enabledKey: false])
    }

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey)
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledKey)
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
