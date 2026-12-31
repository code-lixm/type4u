import AppKit
import Foundation

/// One macOS native Focus Mode discovered from the system Focus database
/// (covers both built-in modes like Work / Personal / Sleep / Do Not Disturb
/// and any user-created custom Focus modes like "家里工作" or "公司工作").
struct SystemFocusMode: Codable, Identifiable, Equatable, Hashable, Sendable {
    let identifier: String
    let name: String
    let symbolName: String

    var id: String { identifier }

    static let workIdentifier = "com.apple.focus.work"
    static let personalIdentifier = "com.apple.focus.personal-time"
    static let sleepIdentifier = "com.apple.sleep.sleep-mode"
    static let doNotDisturbIdentifier = "com.apple.donotdisturb.mode.default"
}

/// Watches macOS native Focus Modes (`~/Library/DoNotDisturb/DB`) with zero
/// intrusive polling by reacting to directory file-system events and system
/// notifications, exposing both all configured Focus modes and the active one.
@MainActor
@Observable
final class SystemFocusMonitor {
    static let shared = SystemFocusMonitor()
    static let didChangeNotification = Notification.Name("Type4Me.systemFocusDidChange")

    private(set) var configuredModes: [SystemFocusMode] = []
    private(set) var activeMode: SystemFocusMode? = nil
    private(set) var activeModeIdentifier: String? = nil

    private let dbDirectoryURL: URL
    private var dirDescriptor: Int32 = -1
    private var dirWatchSource: DispatchSourceFileSystemObject?
    private var distributedObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var debounceWorkItem: DispatchWorkItem?
    private var isStarted = false

    private init() {
        self.dbDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/DoNotDisturb/DB", isDirectory: true)
    }

    func start() {
        guard !isStarted, !AppDataLocation.isRunningTests else { return }
        isStarted = true
        refreshSynchronously()
        startDirectoryWatcher()

        let distNames = [
            Notification.Name("_NSDoNotDisturbEnabledNotification"),
            Notification.Name("_NSDoNotDisturbDisabledNotification"),
            Notification.Name("com.apple.donotdisturb.mode.changed"),
        ]
        distributedObservers = distNames.map { name in
            DistributedNotificationCenter.default().addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleRefresh()
                }
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            wsCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleRefresh()
                }
            },
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshSynchronously()
                }
            },
        ]

        DebugFileLogger.log(
            "focus-monitor: started configured=\(configuredModes.count) active=\(activeMode?.name ?? "none")"
        )
    }

    func stop() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        dirWatchSource?.cancel()
        dirWatchSource = nil
        if dirDescriptor >= 0 {
            close(dirDescriptor)
            dirDescriptor = -1
        }
        for obs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        distributedObservers = []
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            NotificationCenter.default.removeObserver(obs)
        }
        workspaceObservers = []
        isStarted = false
    }

    func refreshSynchronously() {
        let modesURL = dbDirectoryURL.appendingPathComponent("ModeConfigurations.json")
        let assertionsURL = dbDirectoryURL.appendingPathComponent("Assertions.json")

        let newModes: [SystemFocusMode]
        if let data = try? Data(contentsOf: modesURL) {
            newModes = Self.parseConfiguredModes(from: data)
        } else {
            newModes = configuredModes
        }

        let newActiveID: String?
        if let data = try? Data(contentsOf: assertionsURL) {
            newActiveID = Self.parseActiveModeIdentifier(from: data)
        } else {
            newActiveID = nil
        }

        let newActiveMode: SystemFocusMode?
        if let id = newActiveID {
            newActiveMode = newModes.first(where: { $0.identifier == id })
                ?? SystemFocusMode(identifier: id, name: Self.fallbackDisplayName(for: id), symbolName: "moon.fill")
        } else {
            newActiveMode = nil
        }

        let changed = (newModes != configuredModes) || (newActiveID != activeModeIdentifier)
        configuredModes = newModes
        activeModeIdentifier = newActiveID
        activeMode = newActiveMode

        if changed {
            DebugFileLogger.log(
                "focus-monitor: updated active=\(newActiveMode?.name ?? "none") (\(newActiveID ?? "-")) total=\(newModes.count)"
            )
            NotificationCenter.default.post(name: Self.didChangeNotification, object: newActiveMode)
        }
    }

    /// Opens macOS System Settings → Focus so users can create custom Focus modes
    /// (e.g., "家里工作", "公司工作") or attach native Focus Filters.
    static func openSystemFocusSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startDirectoryWatcher() {
        let fd = open(dbDirectoryURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        dirDescriptor = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend, .attrib],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.scheduleRefresh()
            }
        }
        source.setCancelHandler { [weak self] in
            guard let self else { return }
            if self.dirDescriptor >= 0 {
                close(self.dirDescriptor)
                self.dirDescriptor = -1
            }
        }
        dirWatchSource = source
        source.resume()
    }

    private func scheduleRefresh() {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.refreshSynchronously()
            }
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    // MARK: - Pure Parsers (Deterministic & Unit-Tested)

    /// Parses macOS `ModeConfigurations.json` into sorted `SystemFocusMode` entries.
    nonisolated static func parseConfiguredModes(from data: Data) -> [SystemFocusMode] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataArray = root["data"] as? [[String: Any]],
              let first = dataArray.first,
              let configs = first["modeConfigurations"] as? [String: Any] else {
            return []
        }

        var modes: [SystemFocusMode] = []
        for (fallbackKey, rawEntry) in configs {
            guard let entry = rawEntry as? [String: Any],
                  let modeDict = entry["mode"] as? [String: Any] else {
                continue
            }
            let identifier = (modeDict["modeIdentifier"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? fallbackKey
            let rawName = (modeDict["name"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !identifier.isEmpty else { continue }
            let name = rawName.isEmpty ? fallbackDisplayName(for: identifier) : rawName
            let symbol = (modeDict["symbolImageName"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            modes.append(SystemFocusMode(
                identifier: identifier,
                name: name,
                symbolName: (symbol?.isEmpty == false) ? symbol! : "moon.fill"
            ))
        }

        return modes.sorted { lhs, rhs in
            let lPriority = sortPriority(lhs.identifier)
            let rPriority = sortPriority(rhs.identifier)
            if lPriority != rPriority { return lPriority < rPriority }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Parses macOS `Assertions.json` and returns the most recently started active Focus mode identifier.
    nonisolated static func parseActiveModeIdentifier(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataArray = root["data"] as? [[String: Any]],
              let first = dataArray.first,
              let records = first["storeAssertionRecords"] as? [[String: Any]],
              !records.isEmpty else {
            return nil
        }

        var bestIdentifier: String?
        var bestTimestamp: Double = -.greatestFiniteMagnitude
        for record in records {
            guard let details = record["assertionDetails"] as? [String: Any],
                  let modeID = (details["assertionDetailsModeIdentifier"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  !modeID.isEmpty else {
                continue
            }
            let ts = (record["assertionStartDateTimestamp"] as? Double) ?? 0
            if ts >= bestTimestamp {
                bestTimestamp = ts
                bestIdentifier = modeID
            }
        }
        return bestIdentifier
    }

    nonisolated private static func sortPriority(_ id: String) -> Int {
        switch id {
        case SystemFocusMode.workIdentifier: return 0
        case SystemFocusMode.personalIdentifier: return 1
        case SystemFocusMode.sleepIdentifier: return 2
        case SystemFocusMode.doNotDisturbIdentifier: return 3
        default: return 10
        }
    }

    nonisolated static func fallbackDisplayName(for identifier: String) -> String {
        switch identifier {
        case SystemFocusMode.workIdentifier: return L("工作", "Work")
        case SystemFocusMode.personalIdentifier: return L("个人", "Personal")
        case SystemFocusMode.sleepIdentifier: return L("睡眠", "Sleep")
        case SystemFocusMode.doNotDisturbIdentifier: return L("勿扰模式", "Do Not Disturb")
        default: return identifier.split(separator: ".").last.map(String.init) ?? identifier
        }
    }
}
