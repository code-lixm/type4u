@preconcurrency import AVFoundation
import os

/// Pure decision policy for Bluetooth on-demand cooldown keep-alive.
enum AudioKeepAliveCooldownPolicy {
    static let defaultCooldownSeconds: TimeInterval = 45

    /// Cooldown keep-alive only arms right after an actual Bluetooth recording finishes
    /// when `tf_micKeepAlive` is enabled. Launching the app, waking from sleep, or using
    /// built-in/wired microphones NEVER opens a background keep-alive session (preventing
    /// macOS's persistent orange microphone indicator and AirPods HFP audio degradation).
    static func shouldArmCooldown(
        isEnabled: Bool,
        capturedCategory: AudioInputDeviceCategory,
        deviceUID: String?
    ) -> Bool {
        guard isEnabled,
              capturedCategory == .bluetooth,
              let uid = deviceUID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !uid.isEmpty
        else {
            return false
        }
        return true
    }

    /// Returns whether an already-running cooldown session should be terminated immediately
    /// (for example when the user turns off keep-alive, opens the MacBook lid so Smart Split
    /// moves back to the built-in mic, or switches away from that Bluetooth headset).
    static func shouldTerminateActiveCooldown(
        isEnabled: Bool,
        activeCooldownDeviceUID: String?,
        effectiveInputDevice: AudioInputDevice?
    ) -> Bool {
        guard let activeUID = activeCooldownDeviceUID else { return false }
        guard isEnabled else { return true }
        guard let effective = effectiveInputDevice else { return true }
        return effective.category != .bluetooth || effective.uid != activeUID
    }
}

/// Manages a short, on-demand sliding cooldown keep-alive (45s) for Bluetooth microphones.
///
/// Unlike legacy 24/7 keep-alive (which pinned the macOS orange mic indicator and forced
/// AirPods into mono HFP call audio indefinitely), this manager stays completely idle until
/// a Bluetooth recording finishes, bridges consecutive utterances for 45 seconds, and then
/// automatically releases the microphone so the orange light turns off and Hi-Fi A2DP returns.
enum AudioKeepAliveManager {

    private static let logger = Logger(subsystem: "com.type4me.keepalive", category: "AudioKeepAlive")
    private static let queue = DispatchQueue(label: "com.type4me.keepalive.mic", qos: .background)

    nonisolated(unsafe) private static var micSession: AVCaptureSession?
    nonisolated(unsafe) private static var micDeviceUID: String?
    nonisolated(unsafe) private static var cooldownWorkItem: DispatchWorkItem?

    // MARK: - Public

    /// Reconciles keep-alive state with current preferences and active hardware route.
    /// Intentionally NEVER starts a background mic session while idle; only tears down
    /// an active cooldown session if keep-alive was disabled or the route left Bluetooth.
    static func syncState() {
        syncMicState()
    }

    static func syncMicState() {
        let enabled = UserDefaults.standard.bool(forKey: "tf_micKeepAlive")
        let effective = AudioInputDevicePreferenceStore.activeCachedInputDevice()
        queue.async {
            if AudioKeepAliveCooldownPolicy.shouldTerminateActiveCooldown(
                isEnabled: enabled,
                activeCooldownDeviceUID: micDeviceUID,
                effectiveInputDevice: effective
            ) {
                stopMic(reason: enabled ? "route-changed" : "disabled")
            }
        }
    }

    /// Arms a 45-second sliding cooldown keep-alive immediately after a Bluetooth dictation
    /// stops so consecutive turns stay instant without keeping the mic open indefinitely.
    static func armBluetoothCooldown(
        deviceUID: String,
        duration: TimeInterval = AudioKeepAliveCooldownPolicy.defaultCooldownSeconds
    ) {
        guard !AppDataLocation.isRunningTests else { return }
        guard UserDefaults.standard.bool(forKey: "tf_micKeepAlive") else { return }
        let clampedDuration = max(5, duration)
        queue.async {
            startMic(deviceUID: deviceUID)
            guard micSession != nil else { return }
            cooldownWorkItem?.cancel()
            let work = DispatchWorkItem {
                stopMic(reason: "cooldown-expired(\(Int(clampedDuration))s)")
            }
            cooldownWorkItem = work
            queue.asyncAfter(deadline: .now() + clampedDuration, execute: work)
            DebugFileLogger.log("audio keep-alive: armed Bluetooth cooldown \(Int(clampedDuration))s uid=\(deviceUID)")
        }
    }

    /// Releases any active cooldown session once a real `AudioCaptureEngine` session is running
    /// (called right after `startRunning()` so the HFP SCO route hands over seamlessly).
    static func releaseForActiveRecording() {
        queue.async {
            guard micSession != nil || cooldownWorkItem != nil else { return }
            stopMic(reason: "handed-over-to-recording")
        }
    }

    /// Immediately stops any active cooldown session (used on system sleep or shutdown).
    static func stopImmediately() {
        queue.async {
            guard micSession != nil || cooldownWorkItem != nil else { return }
            stopMic(reason: "stopped-immediately")
        }
    }

    // MARK: - Internals

    private static func startMic(deviceUID: String) {
        if micSession != nil, micDeviceUID == deviceUID { return }
        stopMic(reason: "switch-device")
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            logger.warning("Mic cooldown skipped: no permission")
            return
        }
        guard let device = AVCaptureDevice(uniqueID: deviceUID) else {
            logger.warning("Mic cooldown skipped: selected input device is unavailable")
            return
        }

        let session = AVCaptureSession()
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { return }
            session.addInput(input)

            let output = AVCaptureAudioDataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            // No delegate: captured audio is silently discarded during the brief cooldown bridge.

            session.startRunning()
            micSession = session
            micDeviceUID = deviceUID
            logger.info("Bluetooth mic cooldown keep-alive started")
        } catch {
            logger.error("Bluetooth mic cooldown keep-alive failed: \(error.localizedDescription)")
        }
    }

    private static func stopMic(reason: String) {
        cooldownWorkItem?.cancel()
        cooldownWorkItem = nil
        guard let session = micSession else {
            micDeviceUID = nil
            return
        }
        session.stopRunning()
        micSession = nil
        micDeviceUID = nil
        logger.info("Mic cooldown keep-alive stopped (\(reason, privacy: .public))")
        DebugFileLogger.log("audio keep-alive: stopped reason=\(reason)")
    }
}
