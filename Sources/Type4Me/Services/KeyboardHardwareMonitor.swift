import AppKit
import Foundation
import IOKit
import IOKit.hid

/// One connected physical HID keyboard detected with zero system permissions via IOKit.
struct ConnectedKeyboard: Codable, Identifiable, Equatable, Hashable, Sendable {
    let fingerprint: String
    let name: String
    let vendorID: Int
    let productID: Int
    let transport: String
    let isBuiltIn: Bool

    var id: String { fingerprint }

    static func makeFingerprint(vendorID: Int, productID: Int, name: String) -> String {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(vendorID):\(productID):\(normalized)"
    }
}

/// Zero-permission IOKit HID keyboard monitor that tracks connected built-in and
/// external USB/Bluetooth keyboards and fires live notifications on hot-plug/disconnect.
@MainActor
@Observable
final class KeyboardHardwareMonitor {
    static let shared = KeyboardHardwareMonitor()
    static let didChangeNotification = Notification.Name("Type4Me.connectedKeyboardsDidChange")

    private(set) var connectedKeyboards: [ConnectedKeyboard] = []
    private var hidManager: IOHIDManager?
    private var isStarted = false
    private var debounceWorkItem: DispatchWorkItem?

    /// Non-built-in physical keyboards currently attached (e.g. EK868, HHKB, Keychron, Magic Keyboard).
    var externalKeyboards: [ConnectedKeyboard] {
        connectedKeyboards.filter { !$0.isBuiltIn && !Self.isLikelyNonTypingHID($0.name) }
    }

    var primaryExternalKeyboard: ConnectedKeyboard? {
        externalKeyboards.first
    }

    var isBuiltInOnly: Bool {
        externalKeyboards.isEmpty
    }

    /// Zero-permission inferred environment label fed into Voice MBTI location tracking.
    var inferredHardwareLocationTag: String {
        if let kb = primaryExternalKeyboard {
            return kb.name
        }
        let externalDisplays = NSScreen.screens.filter { $0.safeAreaInsets.top == 0 }.count
        if externalDisplays > 0 {
            return L("外接屏桌面", "External Desk")
        }
        return L("笔记本便携", "Portable Laptop")
    }

    private init() {}

    func start() {
        guard !isStarted, !AppDataLocation.isRunningTests else { return }
        isStarted = true
        refreshSynchronously()

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOHIDDeviceCallback = { ctx, _, _, _ in
            guard let ctx else { return }
            let monitor = Unmanaged<KeyboardHardwareMonitor>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in
                monitor.scheduleRefresh()
            }
        }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, callback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, callback, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let openStatus = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if openStatus == kIOReturnSuccess {
            hidManager = manager
            DebugFileLogger.log("keyboard-monitor: started external=\(externalKeyboards.map(\.name).joined(separator: ", "))")
        } else {
            DebugFileLogger.log("keyboard-monitor: IOHIDManagerOpen status=\(openStatus)")
        }
    }

    func stop() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        if let manager = hidManager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            hidManager = nil
        }
        isStarted = false
    }

    func refreshSynchronously() {
        let snapshot = Self.enumerateKeyboards()
        if snapshot != connectedKeyboards {
            connectedKeyboards = snapshot
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    private func scheduleRefresh() {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.refreshSynchronously()
            }
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    /// Filters out IR/BLE TV remotes and generic mouse dongles that advertise a HID keyboard usage.
    nonisolated static func isLikelyNonTypingHID(_ name: String) -> Bool {
        let lower = name.lowercased()
        let ignoreTokens = [
            "遥控器", "remote", "headset", "earbuds", "airpods", "mouse", "trackpad", "touch bar",
        ]
        return ignoreTokens.contains(where: { lower.contains($0) })
    }

    /// Enumerates and deduplicates connected HID keyboards via IOKit.
    nonisolated static func enumerateKeyboards() -> [ConnectedKeyboard] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Keyboard,
        ]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        guard IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            return []
        }
        defer { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }

        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            return []
        }

        var seen = Set<String>()
        var results: [ConnectedKeyboard] = []
        for device in devices {
            let name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { continue }
            let vid = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int) ?? 0
            let pid = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int) ?? 0
            let transport = (IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String) ?? ""
            let builtIn = (IOHIDDeviceGetProperty(device, kIOHIDBuiltInKey as CFString) as? Bool) ?? false
            let fp = ConnectedKeyboard.makeFingerprint(vendorID: vid, productID: pid, name: name)
            guard seen.insert(fp).inserted else { continue }
            results.append(ConnectedKeyboard(
                fingerprint: fp,
                name: name,
                vendorID: vid,
                productID: pid,
                transport: transport,
                isBuiltIn: builtIn
            ))
        }
        return results.sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn { return !lhs.isBuiltIn }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
