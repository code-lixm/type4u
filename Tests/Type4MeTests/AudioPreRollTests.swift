import XCTest
@testable import Type4Me

final class AudioPreRollTests: XCTestCase {
    private func pcm(_ samples: [Int16]) -> Data {
        var data = Data()
        for sample in samples {
            var little = sample.littleEndian
            data.append(Data(bytes: &little, count: 2))
        }
        return data
    }

    func testAppendKeepsOnlyMostRecentWindow() {
        var buffer = Data()
        let chunk = Data(repeating: 1, count: AudioPreRoll.maxBytes / 2)
        AudioPreRoll.append(chunk, to: &buffer)
        AudioPreRoll.append(chunk, to: &buffer)
        XCTAssertEqual(buffer.count, AudioPreRoll.maxBytes)
    }

    func testTrimDropsLeadingSilenceAndKeepsAttack() {
        // 1 second of silence then 0.1 s of voice.
        var samples = [Int16](repeating: 0, count: 16000)
        samples.append(contentsOf: [Int16](repeating: 2000, count: 1600))
        let trimmed = AudioPreRoll.trimLeadingSilence(pcm(samples))
        let expectedKeep = Int(AudioPreRoll.leadingSilenceKeep * AudioPreRoll.sampleRate)
        let expectedBytes = (1600 + expectedKeep) * 2
        XCTAssertEqual(trimmed.count, expectedBytes)
        XCTAssertEqual(trimmed.count % 2, 0)
    }

    func testTrimLeavesAllSilenceUntouched() {
        let data = pcm([Int16](repeating: 10, count: 1600))
        XCTAssertEqual(AudioPreRoll.trimLeadingSilence(data), data)
    }

    func testTrimLeavesShortBufferUntouched() {
        let data = pcm([Int16](repeating: 2000, count: 100))
        XCTAssertEqual(AudioPreRoll.trimLeadingSilence(data), data)
    }
}
