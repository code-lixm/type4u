import Foundation
import Type4MeIntelliSenseCore

/// UserDefaults settings for automatic per-App processing mode switching.
enum AppAutoModeSettings {
    static let enabledKey = "tf_appAutoModeEnabled"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [enabledKey: false])
    }

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey)
    }
}

/// Maps either a specific app bundle ID or an app category (e.g. coding, messaging)
/// to a target `ProcessingMode` so one dictation hotkey adapts to the active app.
struct AppAutoModeRule: Codable, Identifiable, Equatable, Sendable {
    enum MatchKind: String, Codable, CaseIterable, Sendable {
        case bundleIdentifier
        case category

        var displayName: String {
            switch self {
            case .bundleIdentifier: return L("指定应用", "Specific App")
            case .category:         return L("应用场景", "App Category")
            }
        }
    }

    var id: UUID
    var matchKind: MatchKind
    /// Either a bundle identifier (e.g. `com.tencent.xinWeChat`) or an
    /// `AppCategory.rawValue` (e.g. `development`, `messaging`, `email`).
    var matcher: String
    var displayName: String
    var modeID: UUID

    init(
        id: UUID = UUID(),
        matchKind: MatchKind,
        matcher: String,
        displayName: String,
        modeID: UUID
    ) {
        self.id = id
        self.matchKind = matchKind
        self.matcher = matcher.trimmingCharacters(in: .whitespacesAndNewlines)
        self.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.modeID = modeID
    }
}

/// Persistent store and resolver for per-App automatic mode switching.
final class AppAutoModeStore: @unchecked Sendable {
    static let shared = AppAutoModeStore()
    static let didChangeNotification = Notification.Name("Type4Me.appAutoModeDidChange")

    private let lock = NSLock()
    private let fileURL: URL
    private let defaults: UserDefaults
    private var rules: [AppAutoModeRule]

    init(fileURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.rules = Self.readRules(from: self.fileURL)
    }

    private static func defaultFileURL() -> URL {
        AppDataLocation.profileDirectory.appendingPathComponent("app-auto-mode.json")
    }

    func allRules() -> [AppAutoModeRule] {
        lock.lock(); defer { lock.unlock() }
        return rules
    }

    func upsert(_ rule: AppAutoModeRule) {
        guard !rule.matcher.isEmpty else { return }
        lock.lock()
        if let idx = rules.firstIndex(where: {
            $0.id == rule.id || ($0.matchKind == rule.matchKind && $0.matcher.caseInsensitiveCompare(rule.matcher) == .orderedSame)
        }) {
            rules[idx] = rule
        } else {
            rules.append(rule)
        }
        let snapshot = rules
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func remove(id: UUID) {
        lock.lock()
        rules.removeAll { $0.id == id }
        let snapshot = rules
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func reloadFromDisk() {
        let fresh = Self.readRules(from: fileURL)
        lock.lock()
        rules = fresh
        lock.unlock()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    /// Resolves the effective recording mode for the frontmost app when auto-mode
    /// is enabled. Exact bundle-ID rules take precedence over category rules.
    /// Non-recording modes (e.g. Selection Ask) are never overridden.
    func resolveMode(
        defaultMode: ProcessingMode,
        availableModes: [ProcessingMode],
        frontmostBundleIdentifier: String?,
        frontmostAppName: String?
    ) -> ProcessingMode {
        guard AppAutoModeSettings.isEnabled(defaults),
              defaultMode.executionKind == .recording else {
            return defaultMode
        }
        let currentRules = allRules()
        guard !currentRules.isEmpty else { return defaultMode }

        if let bundle = frontmostBundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundle.isEmpty,
           let exact = currentRules.first(where: {
               $0.matchKind == .bundleIdentifier
                   && $0.matcher.caseInsensitiveCompare(bundle) == .orderedSame
           }),
           let mode = availableModes.first(where: { $0.id == exact.modeID && $0.executionKind == .recording }) {
            return mode
        }

        let category = AppContextClassifier.classify(
            bundleIdentifier: frontmostBundleIdentifier,
            appName: frontmostAppName
        )
        if let catRule = currentRules.first(where: {
            $0.matchKind == .category
                && $0.matcher.caseInsensitiveCompare(category.rawValue) == .orderedSame
        }),
           let mode = availableModes.first(where: { $0.id == catRule.modeID && $0.executionKind == .recording }) {
            return mode
        }

        return defaultMode
    }

    private func persist(_ rules: [AppAutoModeRule]) {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            let data = try encoder.encode(rules)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            DebugFileLogger.log("app auto-mode persist failed: \(error.localizedDescription)")
        }
    }

    private static func readRules(from url: URL) -> [AppAutoModeRule] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([AppAutoModeRule].self, from: data) else {
            return []
        }
        return decoded
    }
}
