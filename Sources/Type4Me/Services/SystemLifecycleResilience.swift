import AppKit
import Foundation
import Network

/// Coordinates macOS sleep/wake recovery and network-change socket hygiene so
/// Type4U stays responsive after lid close/open, Wi-Fi switches, or VPN toggles.
@MainActor
final class SystemLifecycleResilience {
    struct Callbacks {
        let onWillSleep: @MainActor () -> Void
        let onDidWake: @MainActor () -> Void
        let onNetworkRecovered: @MainActor () -> Void
    }

    private let callbacks: Callbacks
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pathMonitor: NWPathMonitor?
    private let monitorQueue = DispatchQueue(label: "com.type4me.lifecycle.network", qos: .utility)
    private var wakeDebounceTask: Task<Void, Never>?
    private var networkDebounceTask: Task<Void, Never>?
    private var lastNetworkFingerprint: String?
    private var hasStarted = false

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
    }

    func start() {
        guard !hasStarted, !AppDataLocation.isRunningTests else { return }
        hasStarted = true

        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleWillSleep() }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleWakeRecovery(source: "didWake") }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleWakeRecovery(source: "screensDidWake") }
            }
        )

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let fingerprint = Self.pathFingerprint(for: path)
            let isSatisfied = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                self?.handleNetworkPathChange(fingerprint: fingerprint, isSatisfied: isSatisfied)
            }
        }
        monitor.start(queue: monitorQueue)
        pathMonitor = monitor
    }

    func stop() {
        wakeDebounceTask?.cancel()
        wakeDebounceTask = nil
        networkDebounceTask?.cancel()
        networkDebounceTask = nil
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
        pathMonitor?.cancel()
        pathMonitor = nil
        hasStarted = false
    }

    private func handleWillSleep() {
        wakeDebounceTask?.cancel()
        DebugFileLogger.log("lifecycle: willSleep — restoring volume & invalidating prewarmed connections")
        callbacks.onWillSleep()
    }

    private func scheduleWakeRecovery(source: String) {
        wakeDebounceTask?.cancel()
        wakeDebounceTask = Task { @MainActor [weak self] in
            // Debounce simultaneous screensDidWake + didWake notifications and let
            // macOS audio/network subsystems settle briefly before re-warming.
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self else { return }
            DebugFileLogger.log("lifecycle: wake recovery running source=\(source)")
            self.callbacks.onDidWake()
        }
    }

    private func handleNetworkPathChange(fingerprint: String, isSatisfied: Bool) {
        let previous = lastNetworkFingerprint
        lastNetworkFingerprint = fingerprint
        // Ignore the initial path snapshot on startup; only react to actual transitions.
        guard previous != nil, previous != fingerprint else { return }

        networkDebounceTask?.cancel()
        if !isSatisfied {
            VolcSessionPrewarmer.invalidateAll()
            DebugFileLogger.log("lifecycle: network unsatisfied — invalidated prewarmed sessions")
            return
        }
        networkDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            DebugFileLogger.log("lifecycle: network changed (\(fingerprint)) — refreshing prewarmed connections")
            self.callbacks.onNetworkRecovered()
        }
    }

    private nonisolated static func pathFingerprint(for path: NWPath) -> String {
        let interfaces = path.availableInterfaces.map { "\($0.type):\($0.name)" }.sorted().joined(separator: ",")
        return "\(path.status)|\(interfaces)"
    }
}

/// Safety watchdog that prevents the floating recording bar or hotkey state from
/// ever staying wedged in a transient `.preparing` / `.finishing` / `.processing`
/// state if an OS audio daemon or half-open network socket stops responding.
@MainActor
final class ProcessingStallWatchdog {
    private let timeout: Duration
    private let onStall: @MainActor (FloatingBarPhase) -> Void
    private var armedTask: Task<Void, Never>?
    private var armedPhase: FloatingBarPhase?

    init(
        timeout: Duration = .seconds(22),
        onStall: @escaping @MainActor (FloatingBarPhase) -> Void
    ) {
        self.timeout = timeout
        self.onStall = onStall
    }

    func observe(phase: FloatingBarPhase) {
        switch phase {
        case .preparing, .finishing, .processing:
            if armedPhase == phase, armedTask != nil { return }
            armedTask?.cancel()
            armedPhase = phase
            let watchedPhase = phase
            let duration = timeout
            armedTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: duration)
                guard !Task.isCancelled, let self, self.armedPhase == watchedPhase else { return }
                self.armedTask = nil
                self.armedPhase = nil
                DebugFileLogger.log("watchdog: recovered stalled barPhase=\(watchedPhase)")
                self.onStall(watchedPhase)
            }
        case .hidden, .recording, .done, .error, .recovering:
            cancel()
        }
    }

    func cancel() {
        armedTask?.cancel()
        armedTask = nil
        armedPhase = nil
    }
}
