import Foundation

/// Buffers audio captured while a prefix-modifier hotkey is still waiting to be
/// classified, so speech spoken right after pressing the key is not lost.
enum AudioPreRoll {
    /// Longest window kept ahead of the recording (the prefix wait is far shorter).
    static let maxDuration: TimeInterval = 0.6
    static let sampleRate: Double = 16000
    static let bytesPerSample = 2
    /// Natural attack kept before the first voiced sample.
    static let leadingSilenceKeep: TimeInterval = 0.08
    /// Absolute 16-bit sample amplitude that counts as voice rather than room noise.
    static let speechThreshold: Int16 = 300

    static var maxBytes: Int {
        Int(maxDuration * sampleRate) * bytesPerSample
    }

    static func append(_ chunk: Data, to buffer: inout Data) {
        buffer.append(chunk)
        if buffer.count > maxBytes {
            buffer.removeFirst(buffer.count - maxBytes)
        }
    }

    /// Drops leading silence so the pre-roll hand-off does not push a long
    /// blank stretch in front of the first word, while keeping a short attack.
    /// Threshold for one buffer, adapted to the room noise measured over the
    /// first 100 ms. Quiet rooms let quiet speech count as voiced (down to 80);
    /// noisy rooms keep the original 300 so background hiss is not speech.
    static func adaptiveThreshold(_ data: Data) -> Int {
        let sampleCount = data.count / bytesPerSample
        let window = min(sampleCount, Int(0.1 * sampleRate))
        guard window > 0 else { return Int(speechThreshold) }
        var sum = 0
        data.withUnsafeBytes { raw in
            for index in 0..<window {
                let offset = index * bytesPerSample
                let low = UInt16(raw[offset])
                let high = UInt16(raw[offset + 1]) << 8
                let sample = Int16(bitPattern: low | high)
                sum += abs(Int(sample))
            }
        }
        let noiseFloor = sum / window
        return min(Int(speechThreshold), max(80, noiseFloor * 3))
    }

    static func trimLeadingSilence(_ data: Data) -> Data {
        let sampleCount = data.count / bytesPerSample
        guard sampleCount > 0 else { return data }
        let threshold = adaptiveThreshold(data)
        var firstVoiced = sampleCount
        data.withUnsafeBytes { raw in
            for index in 0..<sampleCount {
                let offset = index * bytesPerSample
                let low = UInt16(raw[offset])
                let high = UInt16(raw[offset + 1]) << 8
                let sample = Int16(bitPattern: low | high)
                if abs(Int(sample)) >= threshold {
                    firstVoiced = index
                    break
                }
            }
        }
        guard firstVoiced < sampleCount else { return data }
        let keepSamples = Int(leadingSilenceKeep * sampleRate)
        let startSample = max(0, firstVoiced - keepSamples)
        let startByte = startSample * bytesPerSample
        guard startByte > 0, startByte < data.count else { return data }
        return data.subdata(in: startByte..<data.count)
    }
}

/// Thread-safe holder for the pre-roll window: written on the audio output
/// queue and consumed on the session actor.
final class PreRollStore: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private var buffer = Data()

    func begin() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !active else { return false }
        active = true
        buffer = Data()
        return true
    }

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard active else { return }
        AudioPreRoll.append(chunk, to: &buffer)
    }

    func take() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard active else { return nil }
        active = false
        let data = buffer
        buffer = Data()
        return data
    }

    func cancel() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let wasActive = active
        active = false
        buffer = Data()
        return wasActive
    }
}
