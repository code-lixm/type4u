import Foundation
import Type4MeIntelliSenseCore

/// UserDefaults settings for Synced Scene Presets & keyboard-driven auto-switching.
///
/// Key multi-Mac design:
/// - `scene-presets.json` and `tf_scenePresetKeyboardAutoSwitch` SYNC across all Macs.
/// - `tf_activeScenePresetID` is strictly LOCAL-ONLY so your Office Mac stays on
///   "Office" while your Home Mac stays on "Home" without overwriting each other.
enum ScenePresetSettings {
    static let activePresetIDKey = "tf_activeScenePresetID"
    static let keyboardAutoSwitchKey = "tf_scenePresetKeyboardAutoSwitch"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            keyboardAutoSwitchKey: true,
        ])
    }

    static func isKeyboardAutoSwitchEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: keyboardAutoSwitchKey) == nil { return true }
        return defaults.bool(forKey: keyboardAutoSwitchKey)
    }

    static func setKeyboardAutoSwitchEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: keyboardAutoSwitchKey)
    }

    static func activePresetID(_ defaults: UserDefaults = .standard) -> UUID? {
        defaults.string(forKey: activePresetIDKey).flatMap(UUID.init(uuidString:))
    }

    static func setActivePresetID(_ id: UUID?, defaults: UserDefaults = .standard) {
        if let id {
            defaults.set(id.uuidString, forKey: activePresetIDKey)
        } else {
            defaults.removeObject(forKey: activePresetIDKey)
        }
    }
}

/// One portable, multi-Mac-syncable workspace habit preset.
/// Captures the user's preferred speech/prompt/HUD habits without touching
/// per-Mac hardware mic UIDs or local biometric voiceprint files.
struct ScenePreset: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var icon: String
    /// Human-readable inferred location label (fed into Voice MBTI context).
    var locationTag: String
    /// Connected external keyboard fingerprints (`vid:pid:name`) that auto-activate this preset.
    var triggerKeyboardFingerprints: [String]
    /// Human-readable keyboard names kept alongside fingerprints for cross-Mac portability.
    var triggerKeyboardNames: [String]
    /// When true, activates automatically whenever ONLY the built-in MacBook keyboard is present.
    var matchesBuiltInOnly: Bool

    // Captured habit preferences
    var defaultModeID: UUID?
    var dynamicIslandEnabled: Bool
    var voiceprintEnabled: Bool
    var whisperBoostMode: WhisperBoostMode
    var reviseEnabled: Bool
    var appAutoModeEnabled: Bool
    var cjkSpacingMode: String
    var toneOverride: ScenePresetToneOverride

    static let officePresetID = UUID(uuidString: "A1000000-0000-0000-0000-000000000001")!
    static let homePresetID   = UUID(uuidString: "A1000000-0000-0000-0000-000000000002")!
    static let mobilePresetID = UUID(uuidString: "A1000000-0000-0000-0000-000000000003")!

    static var builtInDefaults: [ScenePreset] {
        [
            ScenePreset(
                id: officePresetID,
                name: L("公司工位", "Office Desk"),
                icon: "building.2.fill",
                locationTag: L("公司工位", "Office"),
                triggerKeyboardFingerprints: [],
                triggerKeyboardNames: [],
                matchesBuiltInOnly: false,
                defaultModeID: ProcessingMode.intelliSenseId,
                dynamicIslandEnabled: true,
                voiceprintEnabled: true,
                whisperBoostMode: .auto,
                reviseEnabled: true,
                appAutoModeEnabled: true,
                cjkSpacingMode: CJKSpacingMode.pangu.rawValue,
                toneOverride: .conciseDirect
            ),
            ScenePreset(
                id: homePresetID,
                name: L("家里书房", "Home Study"),
                icon: "house.fill",
                locationTag: L("家里书房", "Home"),
                triggerKeyboardFingerprints: [],
                triggerKeyboardNames: [],
                matchesBuiltInOnly: false,
                defaultModeID: ProcessingMode.intelliSenseId,
                dynamicIslandEnabled: true,
                voiceprintEnabled: false,
                whisperBoostMode: .auto,
                reviseEnabled: true,
                appAutoModeEnabled: true,
                cjkSpacingMode: CJKSpacingMode.pangu.rawValue,
                toneOverride: .followMBTI
            ),
            ScenePreset(
                id: mobilePresetID,
                name: L("移动便携", "On The Go"),
                icon: "laptopcomputer",
                locationTag: L("移动便携", "Mobile"),
                triggerKeyboardFingerprints: [],
                triggerKeyboardNames: [],
                matchesBuiltInOnly: true,
                defaultModeID: ProcessingMode.intelliSenseId,
                dynamicIslandEnabled: true,
                voiceprintEnabled: true,
                whisperBoostMode: .auto,
                reviseEnabled: true,
                appAutoModeEnabled: true,
                cjkSpacingMode: CJKSpacingMode.pangu.rawValue,
                toneOverride: .followMBTI
            ),
        ]
    }
}

/// Manages synced workspace Scene Presets (`scene-presets.json`), per-Mac active preset
/// selection, and automatic switching triggered by physical HID keyboard detection.
final class ScenePresetStore: @unchecked Sendable {
    static let shared = ScenePresetStore()
    static let didChangeNotification = Notification.Name("Type4Me.scenePresetsDidChange")
    static let activeDidChangeNotification = Notification.Name("Type4Me.activeScenePresetDidChange")
    static let fileName = "scene-presets.json"

    private let lock = NSLock()
    private let fileURL: URL
    private let defaults: UserDefaults
    private var presets: [ScenePreset]

    init(fileURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fileURL = fileURL ?? AppDataLocation.profileDirectory.appendingPathComponent(Self.fileName)
        let loaded = Self.readPresets(from: self.fileURL)
        self.presets = loaded.isEmpty ? ScenePreset.builtInDefaults : loaded
    }

    func allPresets() -> [ScenePreset] {
        lock.lock(); defer { lock.unlock() }
        return presets
    }

    var activePreset: ScenePreset? {
        let all = allPresets()
        if let activeID = ScenePresetSettings.activePresetID(defaults),
           let found = all.first(where: { $0.id == activeID }) {
            return found
        }
        return all.first
    }

    /// Zero-permission inferred location label used by Voice MBTI tracking:
    /// prefers the active Scene Preset's locationTag, enriched with live keyboard topology.
    @MainActor
    func currentInferredLocationTag() -> String {
        if let tag = activePreset?.locationTag.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            return tag
        }
        return KeyboardHardwareMonitor.shared.inferredHardwareLocationTag
    }

    func upsert(_ preset: ScenePreset) {
        lock.lock()
        if let idx = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[idx] = preset
        } else {
            presets.append(preset)
        }
        let snapshot = presets
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func remove(id: UUID) {
        lock.lock()
        guard presets.count > 1 else {
            lock.unlock()
            return
        }
        presets.removeAll { $0.id == id }
        let snapshot = presets
        lock.unlock()
        if ScenePresetSettings.activePresetID(defaults) == id {
            ScenePresetSettings.setActivePresetID(snapshot.first?.id, defaults: defaults)
        }
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        NotificationCenter.default.post(name: Self.activeDidChangeNotification, object: nil)
    }

    /// Binds a connected external keyboard (or built-in-only mode) exclusively to `presetID`,
    /// automatically clearing conflicting bindings from other presets.
    func bindKeyboard(_ keyboard: ConnectedKeyboard?, builtInOnly: Bool = false, toPresetID presetID: UUID) {
        lock.lock()
        for i in presets.indices {
            if let kb = keyboard {
                presets[i].triggerKeyboardFingerprints.removeAll { $0 == kb.fingerprint }
                presets[i].triggerKeyboardNames.removeAll { $0.caseInsensitiveCompare(kb.name) == .orderedSame }
                if presets[i].id == presetID {
                    presets[i].triggerKeyboardFingerprints.append(kb.fingerprint)
                    presets[i].triggerKeyboardNames.append(kb.name)
                    presets[i].matchesBuiltInOnly = false
                }
            } else if builtInOnly {
                if presets[i].id == presetID {
                    presets[i].matchesBuiltInOnly = true
                } else {
                    presets[i].matchesBuiltInOnly = false
                }
            }
        }
        let snapshot = presets
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    /// Captures the Mac's current live habits into an existing or new preset so the user
    /// can preserve & sync their setup to other Macs in one click.
    func captureCurrentHabits(
        into presetID: UUID? = nil,
        name: String? = nil,
        icon: String = "sparkles",
        locationTag: String? = nil,
        currentModeID: UUID? = nil
    ) -> ScenePreset {
        let existing = presetID.flatMap { id in allPresets().first(where: { $0.id == id }) }
        let preset = ScenePreset(
            id: existing?.id ?? UUID(),
            name: name ?? existing?.name ?? L("自定义场景", "Custom Scene"),
            icon: existing?.icon ?? icon,
            locationTag: locationTag ?? existing?.locationTag ?? (name ?? L("自定义", "Custom")),
            triggerKeyboardFingerprints: existing?.triggerKeyboardFingerprints ?? [],
            triggerKeyboardNames: existing?.triggerKeyboardNames ?? [],
            matchesBuiltInOnly: existing?.matchesBuiltInOnly ?? false,
            defaultModeID: currentModeID ?? existing?.defaultModeID,
            dynamicIslandEnabled: DynamicIslandSettings.isEnabled(defaults),
            voiceprintEnabled: VoiceprintSettings.isEnabled(defaults),
            whisperBoostMode: WhisperBoostSettings.mode(defaults),
            reviseEnabled: ReviseSettingsStore.shared.load().enabled,
            appAutoModeEnabled: AppAutoModeSettings.isEnabled(defaults),
            cjkSpacingMode: defaults.string(forKey: CJKSpacingMode.storageKey) ?? CJKSpacingMode.defaultValue,
            toneOverride: existing?.toneOverride ?? .followMBTI
        )
        upsert(preset)
        return preset
    }

    /// Applies `presetID` on THIS Mac (recording the active ID locally so other Macs keep theirs).
    @MainActor
    @discardableResult
    func activate(
        presetID: UUID,
        reason: String? = nil,
        appState: AppState? = nil
    ) -> ScenePreset? {
        guard let preset = allPresets().first(where: { $0.id == presetID }) else { return nil }
        ScenePresetSettings.setActivePresetID(preset.id, defaults: defaults)

        DynamicIslandSettings.setEnabled(preset.dynamicIslandEnabled, defaults: defaults)
        if !preset.dynamicIslandEnabled {
            DynamicIslandController.shared.hideImmediately()
        }
        defaults.set(preset.voiceprintEnabled, forKey: VoiceprintSettings.enabledKey)
        WhisperBoostSettings.setMode(preset.whisperBoostMode, defaults: defaults)
        defaults.set(preset.appAutoModeEnabled, forKey: AppAutoModeSettings.enabledKey)
        defaults.set(preset.cjkSpacingMode, forKey: CJKSpacingMode.storageKey)

        var revise = ReviseSettingsStore.shared.load()
        if revise.enabled != preset.reviseEnabled {
            revise.enabled = preset.reviseEnabled
            _ = try? ReviseSettingsStore.shared.save(revise)
        }

        if let modeID = preset.defaultModeID,
           let appState,
           let mode = appState.availableModes.first(where: { $0.id == modeID }) {
            appState.selectModeForRecording(mode)
        }

        VoiceMBTIStore.shared.recordConfigAction(.presetSwitch, locationTag: preset.locationTag)
        NotificationCenter.default.post(name: Self.activeDidChangeNotification, object: preset.id)

        if let appState {
            let toast: String
            if let reason, !reason.isEmpty {
                toast = L("\(reason) → 场景「\(preset.name)」", "\(reason) → Scene: \(preset.name)")
            } else {
                toast = L("已切换场景：\(preset.name)", "Switched scene: \(preset.name)")
            }
            appState.showTransientNotification(toast, delay: .seconds(2.2))
        }
        DebugFileLogger.log("scene-preset: activated id=\(preset.id.uuidString.prefix(8)) name=\(preset.name) reason=\(reason ?? "manual")")
        return preset
    }

    /// Cycles to the next saved Scene Preset (for `Fn + Tab` or one-tap switching).
    @MainActor
    @discardableResult
    func cycleNext(appState: AppState? = nil) -> ScenePreset? {
        let all = allPresets()
        guard !all.isEmpty else { return nil }
        let currentID = ScenePresetSettings.activePresetID(defaults)
        let nextIndex: Int
        if let currentID, let idx = all.firstIndex(where: { $0.id == currentID }) {
            nextIndex = (idx + 1) % all.count
        } else {
            nextIndex = 0
        }
        return activate(presetID: all[nextIndex].id, reason: nil, appState: appState)
    }

    /// Pure keyboard-to-preset resolver (exposed for deterministic unit tests):
    /// 1. Exact hardware fingerprint match on any connected external keyboard.
    /// 2. Case-insensitive product name match (portable across Macs using the same keyboard model).
    /// 3. Built-in-only preset when no external typing keyboard is connected.
    static func resolveAutoMatchedPreset(
        connectedKeyboards: [ConnectedKeyboard],
        presets: [ScenePreset]
    ) -> (preset: ScenePreset, triggerLabel: String)? {
        let externals = connectedKeyboards.filter { !$0.isBuiltIn && !KeyboardHardwareMonitor.isLikelyNonTypingHID($0.name) }
        if !externals.isEmpty {
            let fpSet = Set(externals.map(\.fingerprint))
            for preset in presets {
                if let matched = externals.first(where: { preset.triggerKeyboardFingerprints.contains($0.fingerprint) }),
                   fpSet.contains(matched.fingerprint) {
                    return (preset, L("键盘 \(matched.name)", "Keyboard \(matched.name)"))
                }
            }
            for preset in presets {
                for kb in externals {
                    if preset.triggerKeyboardNames.contains(where: { $0.caseInsensitiveCompare(kb.name) == .orderedSame }) {
                        return (preset, L("键盘 \(kb.name)", "Keyboard \(kb.name)"))
                    }
                }
            }
            return nil
        }

        // Only built-in MacBook keyboard is active.
        if let portable = presets.first(where: { $0.matchesBuiltInOnly }) {
            return (portable, L("内建键盘", "Built-in keyboard"))
        }
        return nil
    }

    /// Evaluates current connected HID keyboards and auto-switches if a bound preset matches.
    @MainActor
    func evaluateKeyboardAutoSwitch(appState: AppState?) {
        guard ScenePresetSettings.isKeyboardAutoSwitchEnabled(defaults),
              PluginHost.shared.isEnabled(BuiltinPluginIDs.scenePresets) else { return }
        let keyboards = KeyboardHardwareMonitor.shared.connectedKeyboards
        guard let match = Self.resolveAutoMatchedPreset(connectedKeyboards: keyboards, presets: allPresets()) else {
            return
        }
        guard ScenePresetSettings.activePresetID(defaults) != match.preset.id else { return }
        activate(presetID: match.preset.id, reason: match.triggerLabel, appState: appState)
    }

    func reloadFromDisk() {
        let loaded = Self.readPresets(from: fileURL)
        guard !loaded.isEmpty else { return }
        lock.lock()
        presets = loaded
        lock.unlock()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    private func persist(_ snapshot: [ScenePreset]) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            DebugFileLogger.log("scene-preset: persist failed: \(error.localizedDescription)")
        }
    }

    private static func readPresets(from url: URL) -> [ScenePreset] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ScenePreset].self, from: data) else {
            return []
        }
        return decoded
    }
}
