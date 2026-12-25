import Foundation
/// Thread-safe buffer for audio chunks during ASR connection setup.
/// Collects chunks from AudioCaptureEngine while WebSocket is connecting,
/// then drains them for replay once the connection is established.
final class AudioChunkBuffer: @unchecked Sendable {
    /// 10 s of 16 kHz / 16-bit mono PCM. A connection that takes longer than
    /// this drops the oldest audio instead of growing without bound.
    static let maxBytes = 320_000

    private var chunks: [Data] = []
    private var bufferedBytes = 0
    private var droppedBytes = 0
    private let lock = NSLock()

    var count: Int {
        lock.withLock { bufferedBytes }
    }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock {
            chunks.append(data)
            bufferedBytes += data.count
            if bufferedBytes > Self.maxBytes {
                dropOldestLocked()
            }
        }
    }

    /// Remove and return all buffered chunks.
    func drain() -> [Data] {
        lock.withLock {
            let result = chunks
            chunks.removeAll(keepingCapacity: false)
            bufferedBytes = 0
            droppedBytes = 0
            return result
        }
    }

    private func dropOldestLocked() {
        var droppedNow = 0
        while bufferedBytes > Self.maxBytes, !chunks.isEmpty {
            let removed = chunks.removeFirst()
            bufferedBytes -= removed.count
            droppedNow += removed.count
        }
        droppedBytes += droppedNow
        DebugFileLogger.log(
            "audio chunk buffer capped bytes=\(bufferedBytes) dropped=\(droppedBytes) (lastDrop=\(droppedNow))"
        )
    }
}
