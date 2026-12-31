import AppKit
import Foundation
import IOKit

extension Notification.Name {
    static let macBookLidStateDidChange = Notification.Name("Type4MeMacBookLidStateDidChange")
}

/// Zero-permission IOKit monitor for MacBook lid / clamshell state (`AppleClamshellState`).
///
/// Apple Silicon MacBooks physically disconnect the built-in microphone when the lid is
/// closed. Tracking clamshell state lets Type4U split Bluetooth headphones cleanly when
/// open (AirPods for Hi-Fi audio output, MacBook built-in mic for recording) while
/// automatically allowing Bluetooth microphone capture the moment the lid closes.
final class LidStateMonitor: @unchecked Sendable {
    static let shared = LidStateMonitor()

    private let lock = NSLock()
    private var started = false
    private var cachedClamshellClosed: Bool = false
    private var notificationPort: IONotificationPortRef?
    private var interestNotification: io_object_t = 0
    private var observers: [NSObjectProtocol] = []

    private init() {}

    /// Current MacBook clamshell state. Always returns `false` on desktop Macs (no lid)
    /// and during unit tests so test outcomes stay deterministic across host machines.
    static func currentClamshellClosed() -> Bool {
        guard !AppDataLocation.isRunningTests else { return false }
        return readAppleClamshellState() ?? false
    }

    /// Reads `IOPMrootDomain`'s `AppleClamshellState` directly from IOKit (< 0.05 ms, zero permissions).
    static func readAppleClamshellState() -> Bool? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        guard let prop = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return prop as? Bool
    }

    func start() {
        guard !AppDataLocation.isRunningTests else { return }
        lock.lock()
        guard !started else {
            lock.unlock()
            return
        }
        started = true
        cachedClamshellClosed = Self.readAppleClamshellState() ?? false
        lock.unlock()

        installIOKitInterestObserver()

        let appObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshIfChanged()
        }
        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshIfChanged()
        }
        lock.lock()
        observers = [appObserver, wakeObserver]
        lock.unlock()

        DebugFileLogger.log("lid-monitor: started clamshellClosed=\(cachedClamshellClosed)")
    }

    func refreshIfChanged() {
        let latest = Self.readAppleClamshellState() ?? false
        let didChange: Bool = {
            lock.lock()
            defer { lock.unlock() }
            guard latest != cachedClamshellClosed else { return false }
            cachedClamshellClosed = latest
            return true
        }()
        guard didChange else { return }
        DebugFileLogger.log("lid-monitor: clamshellClosed=\(latest)")
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .macBookLidStateDidChange, object: latest)
        }
    }

    private func installIOKitInterestObserver() {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPMrootDomain")
        )
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        let runLoopSource = IONotificationPortGetRunLoopSource(port).takeUnretainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)

        var notification: io_object_t = 0
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceInterestCallback = { refcon, _, _, _ in
            guard let refcon else { return }
            let monitor = Unmanaged<LidStateMonitor>.fromOpaque(refcon).takeUnretainedValue()
            monitor.refreshIfChanged()
        }
        let kr = IOServiceAddInterestNotification(
            port,
            service,
            kIOGeneralInterest,
            callback,
            refcon,
            &notification
        )
        if kr == KERN_SUCCESS {
            lock.lock()
            notificationPort = port
            interestNotification = notification
            lock.unlock()
        } else {
            IONotificationPortDestroy(port)
        }
    }
}
