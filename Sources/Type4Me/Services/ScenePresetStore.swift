import Foundation
import Type4MeIntelliSenseCore

/// UserDefaults settings for Synced Scene Presets driven primarily by macOS native
/// Focus Modes (System Settings → Focus / Focus Filters), with optional hardware-keyboard
/// fallback and per-Mac independent active selection.
///
/// Key multi-Mac design:
/// - `scene-presets.json`, `tf_scenePresetFocusAutoSwitch`, and
///   `tf_scenePresetKeyboardAutoSwitch` SYNC across all Macs.
/// - `tf_activeScenePresetID` is strictly LOCAL-ONLY so your Office Mac stays on
///   "Office" while your Home Mac stays on "Home" without overwriting each other.
enum ScenePresetSettings {
    static let activePresetIDKey = "tf_activeScenePresetID"
    static let focusAutoSwitchKey = "tf_scenePresetFocusAutoSwitch"
    static let keyboardAutoSwitchKey = "tf_scenePresetKeyboardAutoSwitch"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            focusAutoSwitchKey: true,
            keyboardAutoSwitchKey: true,
        ])
    }

    static func isFocusAutoSwitchEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: focusAutoSwitchKey) == nil { return true }
        return defaults.bool(forKey: focusAutoSwitchKey)
    }

    static func setFocusAutoSwitchEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: focusAutoSwitchKey)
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
    /// macOS Focus Mode identifiers (e.g. `com.apple.focus.work` or custom Focus IDs)
    /// that automatically activate this preset when macOS enters that Focus Mode.
    var triggerFocusModeIDs: [String]
    /// Human-readable Focus Mode names kept alongside IDs for cross-Mac portability
    /// (so custom Focus modes with the same name like "家里工作" match on every Mac).
    var triggerFocusModeNames: [String]
    /// Optional fallback: connected external keyboard fingerprints (`vid:pid:name`).
    var triggerKeyboardFingerprints: [String]
    /// Human-readable keyboard names kept alongside fingerprints for cross-Mac portability.
    var triggerKeyboardNames: [String]
    /// When true, activates as fallback whenever ONLY the built-in MacBook keyboard is present.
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

    enum CodingKeys: String, CodingKey {
        case id, name, icon, locationTag
        case triggerFocusModeIDs, triggerFocusModeNames
        case triggerKeyboardFingerprints, triggerKeyboardNames, matchesBuiltInOnly
        case defaultModeID, dynamicIslandEnabled, voiceprintEnabled, whisperBoostMode
        case reviseEnabled, appAutoModeEnabled, cjkSpacingMode, toneOverride
    }

    init(
        id: UUID,
        name: String,
        icon: String,
        locationTag: String,
        triggerFocusModeIDs: [String] = [],
        triggerFocusModeNames: [String] = [],
        triggerKeyboardFingerprints: [String] = [],
        triggerKeyboardNames: [String] = [],
        matchesBuiltInOnly: Bool = false,
        defaultModeID: UUID? = nil,
        dynamicIslandEnabled: Bool,
        voiceprintEnabled: Bool,
        whisperBoostMode: WhisperBoostMode,
        reviseEnabled: Bool,
        appAutoModeEnabled: Bool,
        cjkSpacingMode: String,
        toneOverride: ScenePresetToneOverride
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.locationTag = locationTag
        self.triggerFocusModeIDs = triggerFocusModeIDs
        self.triggerFocusModeNames = triggerFocusModeNames
        self.triggerKeyboardFingerprints = triggerKeyboardFingerprints
        self.triggerKeyboardNames = triggerKeyboardNames
        self.matchesBuiltInOnly = matchesBuiltInOnly
        self.defaultModeID = defaultModeID
        self.dynamicIslandEnabled = dynamicIslandEnabled
        self.voiceprintEnabled = voiceprintEnabled
        self.whisperBoostMode = whisperBoostMode
        self.reviseEnabled = reviseEnabled
        self.appAutoModeEnabled = appAutoModeEnabled
        self.cjkSpacingMode = cjkSpacingMode
        self.toneOverride = toneOverride
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        icon = try c.decode(String.self, forKey: .icon)
        locationTag = try c.decode(String.self, forKey: .locationTag)
        triggerFocusModeIDs = try c.decodeIfPresent([String].self, forKey: .triggerFocusModeIDs) ?? []
        triggerFocusModeNames = try c.decodeIfPresent([String].self, forKey: .triggerFocusModeNames) ?? []
        triggerKeyboardFingerprints = try c.decodeIfPresent([String].self, forKey: .triggerKeyboardFingerprints) ?? []
        triggerKeyboardNames = try c.decodeIfPresent([String].self, forKey: .triggerKeyboardNames) ?? []
        matchesBuiltInOnly = try c.decodeIfPresent(Bool.self, forKey: .matchesBuiltInOnly) ?? false
        defaultModeID = try c.decodeIfPresent(UUID.self, forKey: .defaultModeID)
        dynamicIslandEnabled = try c.decodeIfPresent(Bool.self, forKey: .dynamicIslandEnabled) ?? true
        voiceprintEnabled = try c.decodeIfPresent(Bool.self, forKey: .voiceprintEnabled) ?? false
        whisperBoostMode = try c.decodeIfPresent(WhisperBoostMode.self, forKey: .whisperBoostMode) ?? .auto
        reviseEnabled = try c.decodeIfPresent(Bool.self, forKey: .reviseEnabled) ?? true
        appAutoModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .appAutoModeEnabled) ?? true
        cjkSpacingMode = try c.decodeIfPresent(String.self, forKey: .cjkSpacingMode) ?? CJKSpacingMode.defaultValue
        toneOverride = try c.decodeIfPresent(ScenePresetToneOverride.self, forKey: .toneOverride) ?? .followMBTI
    }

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
                triggerFocusModeIDs: [SystemFocusMode.workIdentifier],
                triggerFocusModeNames: [L("工作", "Work")],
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
                triggerFocusModeIDs: [
                    SystemFocusMode.personalIdentifier,
                    SystemFocusMode.sleepIdentifier,
                ],
                triggerFocusModeNames: [
                    L("个人", "Personal"),
                    L("睡眠", "Sleep"),
                ],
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
                triggerFocusModeIDs: [],
                triggerFocusModeNames: [],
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
/// selection, and system-native automatic switching via macOS Focus Modes (primary)
/// and connected HID keyboards (secondary fallback).
final class ScenePresetStore: @unchecked Sendable {
    static let shared = ScenePresetStore()
    static let didChangeNotification = Notification.Name("Type4Me.scenePresetsDidChange")
    static let activeDidChangeNotification = Notification.Name("Type4Me.activeScenePresetDidChange")
    static let fileName = "scene-presets.json"

    private let lock = NSLock()
    private let fileURL: URL
    private let defaults: UserDefaults
    private var presets: [ScenePreset]
    @MainActor weak var boundAppState: AppState?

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

    /// Zero-permission inferred context label fed into Voice MBTI tracking:
    /// prefers the active macOS Focus Mode name (e.g., "工作" / "家里工作" / "个人"),
    /// then the active Scene Preset's locationTag, then hardware topology.
    @MainActor
    func currentInferredLocationTag() -> String {
        if let focusName = SystemFocusMonitor.shared.activeMode?.name.trimmingCharacters(in: .whitespacesAndNewlines),
           !focusName.isEmpty {
            return focusName
        }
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

    /// Binds a macOS Focus Mode (built-in or user-created custom Focus like "家里工作")
    /// exclusively to `presetID`, clearing any conflicting binding on other presets.
    func bindFocusMode(_ focusMode: SystemFocusMode, toPresetID presetID: UUID) {
        lock.lock()
        for i in presets.indices {
            presets[i].triggerFocusModeIDs.removeAll { $0 == focusMode.identifier }
            presets[i].triggerFocusModeNames.removeAll {
                $0.caseInsensitiveCompare(focusMode.name) == .orderedSame
            }
            if presets[i].id == presetID {
                presets[i].triggerFocusModeIDs.append(focusMode.identifier)
                presets[i].triggerFocusModeNames.append(focusMode.name)
            }
        }
        let snapshot = presets
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    /// Removes a bound macOS Focus Mode from `presetID`.
    func unbindFocusMode(identifier: String, name: String? = nil, fromPresetID presetID: UUID) {
        lock.lock()
        if let idx = presets.firstIndex(where: { $0.id == presetID }) {
            presets[idx].triggerFocusModeIDs.removeAll { $0 == identifier }
            if let name {
                presets[idx].triggerFocusModeNames.removeAll {
                    $0.caseInsensitiveCompare(name) == .orderedSame
                }
            }
        }
        let snapshot = presets
        lock.unlock()
        persist(snapshot)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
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
            triggerFocusModeIDs: existing?.triggerFocusModeIDs ?? [],
            triggerFocusModeNames: existing?.triggerFocusModeNames ?? [],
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
        let resolvedAppState = appState ?? boundAppState
        ScenePresetSettings.setActivePresetID(preset.id, defaults: defaults)

        DynamicIslandSettings.setEnabled(preset.dynamicIslandEnabled, defaults: defaults)
        if !preset.dynamicIslandEnabled {
            DynamicIslandController.shared.hideImmediately()
        }
        defaults.set(preset.voiceprintEnabled, forKey: VoiceprintSettings.enabledKey)
        WhisperBoostSettings.setMode(preset.whisperBoostMode, defaults: defaults)
        defaults.set(preset.appAutoModeEnabled, forKey: AppAutoModeSettings.enabledKey)
        // Note: Global synced preferences (`tf_cjkSpacingMode`, `revise-settings.json`) are intentionally
        // left untouched here so activating a local Scene Preset on one Mac never overwrites another Mac
        // via iCloud Sync. Tone steering (`preset.toneOverride`) applies dynamically per-Mac at runtime.

        if let modeID = preset.defaultModeID,
           let resolvedAppState,
           let mode = resolvedAppState.availableModes.first(where: { $0.id == modeID }) {
            resolvedAppState.selectModeForRecording(mode)
        }

        VoiceMBTIStore.shared.recordConfigAction(.presetSwitch, locationTag: preset.locationTag)
        NotificationCenter.default.post(name: Self.activeDidChangeNotification, object: preset.id)

        if let resolvedAppState {
            let toast: String
            if let reason, !reason.isEmpty {
                toast = L("\(reason) → 场景「\(preset.name)」", "\(reason) → Scene: \(preset.name)")
            } else {
                toast = L("已切换场景：\(preset.name)", "Switched scene: \(preset.name)")
            }
            resolvedAppState.showTransientNotification(toast, delay: .seconds(2.2))
        }
        DebugFileLogger.log("scene-preset: activated id=\(preset.id.uuidString.prefix(8)) name=\(preset.name) reason=\(reason ?? "manual")")
        return preset
    }

    /// Invoked directly by Apple's official `SetFocusFilterIntent` when macOS activates a Focus Filter.
    @MainActor
    func activateFromSystemFocusFilter(presetID: UUID) {
        guard ScenePresetSettings.activePresetID(defaults) != presetID else { return }
        activate(presetID: presetID, reason: L("系统专注过滤", "Focus Filter"), appState: boundAppState)
    }

    /// Invoked via `type4me://scene?id=<uuid>` or `type4me://scene?name=<name>` (e.g. Apple Shortcuts).
    @MainActor
    @discardableResult
    func activateByURLQuery(idRaw: String?, nameRaw: String?, appState: AppState? = nil) -> ScenePreset? {
        let all = allPresets()
        if let idRaw, let uuid = UUID(uuidString: idRaw),
           all.contains(where: { $0.id == uuid }) {
            return activate(presetID: uuid, reason: L("快捷指令", "Shortcuts"), appState: appState)
        }
        if let nameRaw = nameRaw?.trimmingCharacters(in: .whitespacesAndNewlines), !nameRaw.isEmpty,
           let match = all.first(where: { $0.name.caseInsensitiveCompare(nameRaw) == .orderedSame }) {
            return activate(presetID: match.id, reason: L("快捷指令", "Shortcuts"), appState: appState)
        }
        return nil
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

    /// Pure system-first scene resolver (exposed for deterministic unit tests):
    /// 1. **macOS Focus Mode (highest priority)**: matches by exact `modeIdentifier`,
    ///    then by case-insensitive Focus Mode name (portable across Macs for custom Focus modes).
    /// 2. **Physical HID Keyboard fallback**: exact hardware fingerprint, then keyboard name,
    ///    then built-in-only portable fallback when no Focus Mode rule matched.
    static func resolveAutoMatchedPreset(
        activeFocus: SystemFocusMode? = nil,
        connectedKeyboards: [ConnectedKeyboard],
        presets: [ScenePreset],
        allowFocus: Bool = true,
        allowKeyboard: Bool = true
    ) -> (preset: ScenePreset, triggerLabel: String)? {
        if allowFocus, let focus = activeFocus {
            if let byID = presets.first(where: { $0.triggerFocusModeIDs.contains(focus.identifier) }) {
                return (byID, L("专注模式「\(focus.name)」", "Focus · \(focus.name)"))
            }
            if let byName = presets.first(where: { preset in
                preset.triggerFocusModeNames.contains(where: { $0.caseInsensitiveCompare(focus.name) == .orderedSame })
            }) {
                return (byName, L("专注模式「\(focus.name)」", "Focus · \(focus.name)"))
            }
        }

        guard allowKeyboard else { return nil }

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

    /// Evaluates macOS native Focus Mode first, then optional HID keyboard fallback.
    @MainActor
    func evaluateAutoSwitch(appState: AppState? = nil) {
        guard PluginHost.shared.isEnabled(BuiltinPluginIDs.scenePresets) else { return }
        let allowFocus = ScenePresetSettings.isFocusAutoSwitchEnabled(defaults)
        let allowKeyboard = ScenePresetSettings.isKeyboardAutoSwitchEnabled(defaults)
        guard allowFocus || allowKeyboard else { return }
        guard let match = Self.resolveAutoMatchedPreset(
            activeFocus: SystemFocusMonitor.shared.activeMode,
            connectedKeyboards: KeyboardHardwareMonitor.shared.connectedKeyboards,
            presets: allPresets(),
            allowFocus: allowFocus,
            allowKeyboard: allowKeyboard
        ) else {
            return
        }
        guard ScenePresetSettings.activePresetID(defaults) != match.preset.id else { return }
        activate(presetID: match.preset.id, reason: match.triggerLabel, appState: appState)
    }

    /// Backwards-compatible alias kept for callers invoking keyboard-triggered evaluation.
    @MainActor
    func evaluateKeyboardAutoSwitch(appState: AppState?) {
        evaluateAutoSwitch(appState: appState)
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
