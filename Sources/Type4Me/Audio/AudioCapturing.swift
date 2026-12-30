import Foundation

/// Minimal protocol for audio capture engines to support test injection and timing inspection.
protocol AudioCapturing: AnyObject, Sendable {
    var selectedDeviceUID: String? { get set }
    var onAudioChunk: ((Data) -> Void)? { get set }
    var onAudioLevel: ((Float) -> Void)? { get set }
    var onFirstSample: (@Sendable (ContinuousClock.Instant) -> Void)? { get set }

    var lastStartInfo: AudioCaptureStartInfo { get }
    /// True once any non-zero sample has arrived since the last `start()`.
    var hasReceivedSignal: Bool { get }

    func start() throws
    func stop()
    func getRecordedAudio() -> Data
    func warmUp()
    func prepareIfEligible()
    func invalidatePrepared(reason: String)
    /// Re-points a running capture at another input device without dropping
    /// the recording session.
    func switchInputDevice(to uid: String)
}

extension AudioCapturing {
    func warmUp() {}
    func prepareIfEligible() {}
    func invalidatePrepared(reason: String) {}
    func switchInputDevice(to uid: String) {}
    /// Test doubles deliver audio immediately, so they never look silent.
    var hasReceivedSignal: Bool { true }
}

struct AudioCaptureStartInfo: Sendable {
    var deviceInputDuration: Duration?
    var startRunningDuration: Duration?
    var preparedStatus: String
    var deviceCategory: String

    init(
        deviceInputDuration: Duration? = nil,
        startRunningDuration: Duration? = nil,
        preparedStatus: String = "-",
        deviceCategory: String = "-"
    ) {
        self.deviceInputDuration = deviceInputDuration
        self.startRunningDuration = startRunningDuration
        self.preparedStatus = preparedStatus
        self.deviceCategory = deviceCategory
    }
}
