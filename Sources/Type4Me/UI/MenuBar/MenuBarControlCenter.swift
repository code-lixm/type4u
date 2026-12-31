import AppKit
import Foundation
import Observation
import SwiftUI

/// A menu-specific choice. It intentionally does not replace the persisted
/// priority-list model used by audio capture and Settings.
enum MicrophoneChoice: Equatable {
    case systemDefault
    case device(AudioInputDevice)
}

/// The generic application-window entries in the menu bar. Specific
/// workspace actions (History, Vocabulary, and so on) own their destinations
/// separately.
enum MenuBarApplicationDestination: Equatable {
    case home
    case settings
    case models
    case plugins

    var settingsTab: SettingsTab {
        switch self {
        case .home: .general
        case .settings: .preferences
        case .models: .models
        case .plugins: .plugins
        }
    }
}

struct MenuBarASRProviderItem: Identifiable, Equatable {
    let provider: ASRProvider

    var id: String { provider.rawValue }
    var title: String {
        let isBatch = !ASRProviderRegistry.capabilities(for: provider).supportsRealtimeRecognition
        if isBatch {
            return "\(provider.displayName) (\(L("非实时", "Batch")))"
        }
        return provider.displayName
    }
}
struct MenuBarLLMProviderItem: Identifiable, Equatable {
    let provider: LLMProvider
    let isConfigured: Bool

    var id: String { provider.rawValue }
    var title: String {
        isConfigured
            ? provider.displayName
            : "\(provider.displayName) (\(L("未配置", "Not configured")))"
    }
}


enum MenuBarPermissionIssue: Equatable {
    case microphone
    case accessibility

    var title: String {
        switch self {
        case .microphone:
            return L("麦克风权限未开启", "Microphone permission is off")
        case .accessibility:
            return L("辅助功能权限未开启", "Accessibility permission is off")
        }
    }
}

/// Converts independently-owned runtime state into small, privacy-safe menu
/// values. It never stores dictated text or credential material.
@MainActor
@Observable
final class MenuBarControlCenterModel {
    private let appState: AppState
    private var observers: [NSObjectProtocol] = []
    private var historyRefreshTask: Task<Void, Never>?

    private(set) var inputDevices: [AudioInputDevice] = []
    private(set) var configuredASRProviders: [MenuBarASRProviderItem] = []
    private(set) var configuredLLMProviders: [MenuBarLLMProviderItem] = []
    private(set) var selectedASRProvider: ASRProvider = KeychainService.selectedASRProvider
    private(set) var selectedLLMProvider: LLMProvider = KeychainService.selectedLLMProvider
    private(set) var microphonePreferenceMode: AudioInputDevicePreferenceMode = AudioInputDevicePreferenceStore.mode()
    private(set) var canCopyLatestResult = false
    private(set) var permissionIssue: MenuBarPermissionIssue?
    private(set) var canStartRevise = false
    private(set) var lastActionFeedback: String?

    /// System permission APIs do not broadcast a Type4Me-specific change
    /// event. Refresh whenever the application regains focus after Settings.
    static let refreshNotificationNames: [Notification.Name] = [
        .audioInputDevicesDidChange,
        .audioInputDevicePreferenceDidChange,
        .asrProviderDidChange,
        .credentialsDidChange,
        .modesDidChange,
        .historyStoreDidChange,
        .reviseSettingsDidChange,
        NSApplication.didBecomeActiveNotification,
    ]

    init(appState: AppState) {
        self.appState = appState
        observeChanges()
        refresh()
    }

    var selectedMicrophoneLabel: String {
        effectiveInputDevice?.name ?? L("跟随系统", "Follow System")
    }

    var systemDefaultInputDevice: AudioInputDevice? {
        AudioInputDeviceMonitor.shared.currentSnapshot().systemDefaultInput
    }

    var effectiveInputDevice: AudioInputDevice? {
        AudioInputDevicePreferenceStore.activeInputDevice(
            devices: inputDevices,
            systemDefault: systemDefaultInputDevice
        )
    }

    var selectedPriorityMicrophoneUID: String? {
        guard AudioInputDevicePreferenceStore.mode() == .priority else { return nil }
        return AudioInputDevicePreferenceStore.resolvedDevice(devices: inputDevices)?.uid
    }

    var selectedProviderLabel: String {
        let provider = selectedASRProvider
        let isBatch = !ASRProviderRegistry.capabilities(for: provider).supportsRealtimeRecognition
        if isBatch {
            return "\(provider.displayName) (\(L("非实时", "Batch")))"
        }
        return provider.displayName
    }

    var translationMode: ProcessingMode? {
        appState.availableModes.first(where: { $0.id == ProcessingMode.translationModeId })
    }

    var translationTarget: TranslationLanguage? {
        guard let translationMode else { return nil }
        let code = translationMode.translationTargetLanguageCode ?? TranslationLanguage.english.rawValue
        return TranslationLanguage(rawValue: code)
    }

    func refresh() {
        let cached = AudioInputDeviceMonitor.shared.currentDevices()
        inputDevices = cached.isEmpty
            ? AudioInputDeviceMonitor.shared.refreshSynchronously()
            : cached
        configuredASRProviders = MenuBarASRProviderAvailability.configuredItems()
        configuredLLMProviders = MenuBarLLMProviderAvailability.configuredItems()
        selectedASRProvider = KeychainService.selectedASRProvider
        selectedLLMProvider = KeychainService.selectedLLMProvider
        microphonePreferenceMode = AudioInputDevicePreferenceStore.mode()
        permissionIssue = Self.currentPermissionIssue()
        refreshHistoryAvailability()
        refreshReviseAvailability()
    }

    func showActionFeedback(_ message: String) {
        lastActionFeedback = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.lastActionFeedback = nil
        }
    }

    private func observeChanges() {
        observers = Self.refreshNotificationNames.map { name in
            NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                }
            }
        }
    }

    private func refreshHistoryAvailability() {
        historyRefreshTask?.cancel()
        historyRefreshTask = Task { [weak self] in
            let latest = await HistoryStore.shared.latestCopyableFinalText()
            guard !Task.isCancelled else { return }
            self?.canCopyLatestResult = latest != nil
        }
    }

    private func refreshReviseAvailability() {
        Task { [weak self] in
            let isAvailable = await ReviseCoordinator.shared.hasAvailableTarget()
            guard !Task.isCancelled else { return }
            self?.canStartRevise = isAvailable
        }
    }

    private static func currentPermissionIssue() -> MenuBarPermissionIssue? {
        if !PermissionManager.hasMicrophonePermission { return .microphone }
        if !PermissionManager.hasAccessibilityPermission { return .accessibility }
        return nil
    }
}

enum MenuBarASRProviderAvailability {
    static func configuredItems() -> [MenuBarASRProviderItem] {
        ASRProvider.allCases.compactMap { provider in
            guard !provider.isDeprecated else { return nil }
            guard ASRProviderRegistry.capabilities(for: provider).isAvailable else {
                return nil
            }
            if provider.isLocal {
                return MenuBarASRProviderItem(provider: provider)
            }
            guard KeychainService.loadASRConfig(for: provider)?.isValid == true else {
                return nil
            }
            return MenuBarASRProviderItem(provider: provider)
        }
    }
}
enum MenuBarLLMProviderAvailability {
    /// The active provider is always listed even when its credentials are
    /// incomplete, so the menu can still show what the next run will use.
    static func configuredItems() -> [MenuBarLLMProviderItem] {
        let selected = KeychainService.selectedLLMProvider
        return LLMProvider.allCases.compactMap { provider in
            let isConfigured = ModelSettingsHelpers.hasConfiguredCredentials(for: provider)
            guard isConfigured || provider == selected else { return nil }
            return MenuBarLLMProviderItem(provider: provider, isConfigured: isConfigured)
        }
    }
}


/// Routes all menu side effects through AppDelegate's existing runtime
/// ownership. The menu itself therefore never starts a second Session or
/// writes a parallel preference store.
@MainActor
@Observable
final class MenuBarActionCoordinator {
    private unowned let appDelegate: AppDelegate
    private let model: MenuBarControlCenterModel

    init(appDelegate: AppDelegate, model: MenuBarControlCenterModel) {
        self.appDelegate = appDelegate
        self.model = model
    }

    func startRecording(modeID: UUID) {
        appDelegate.requestMenuBarRecordingStart(modeID: modeID)
    }

    func finishRecording() {
        appDelegate.requestMenuBarRecordingControl(.finish)
    }

    func cancelRecording() {
        appDelegate.requestMenuBarRecordingControl(.cancel)
    }

    func setMicrophone(_ choice: MicrophoneChoice) {
        guard appDelegate.menuBarRuntimeSettingsAreEditable else { return }
        switch choice {
        case .systemDefault:
            guard AudioInputDevicePreferenceStore.mode() != .systemDefault else { return }
            AudioInputDevicePreferenceStore.resetToSystemDefault()
        case .device(let device):
            guard model.selectedPriorityMicrophoneUID != device.uid else { return }
            AudioInputDevicePreferenceStore.savePriorityEntries([
                AudioInputDevicePreferenceEntry(uid: device.uid, name: device.name)
            ])
        }
        model.refresh()
    }

    func setASRProvider(_ provider: ASRProvider) {
        appDelegate.selectASRProviderFromMenu(provider)
        model.refresh()
    }

    func setLLMProvider(_ provider: LLMProvider) {
        appDelegate.selectLLMProviderFromMenu(provider)
        model.refresh()
    }

    func setTranslationTarget(_ language: TranslationLanguage) {
        appDelegate.setTranslationTargetFromMenu(language)
        model.refresh()
    }

    func setLiveTranscript(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: LiveTranscriptDisplayPreference.storageKey)
    }

    func setPunctuationMode(_ mode: ModePunctuationMode) {
        appDelegate.setCurrentModePunctuationFromMenu(mode)
        model.refresh()
    }

    func setCJKSpacing(_ mode: CJKSpacingMode) {
        guard appDelegate.menuBarRuntimeSettingsAreEditable else { return }
        guard UserDefaults.standard.string(forKey: CJKSpacingMode.storageKey) != mode.rawValue else { return }
        UserDefaults.standard.set(mode.rawValue, forKey: CJKSpacingMode.storageKey)
    }

    func setCornerQuotes(_ enabled: Bool) {
        guard appDelegate.menuBarRuntimeSettingsAreEditable else { return }
        UserDefaults.standard.set(enabled, forKey: CornerQuotePreference.storageKey)
    }

    func setClipboardOutputPolicy(_ policy: ClipboardOutputPolicy) {
        guard appDelegate.menuBarRuntimeSettingsAreEditable else { return }
        guard UserDefaults.standard.string(forKey: ClipboardOutputPolicy.storageKey) != policy.rawValue else { return }
        UserDefaults.standard.set(policy.rawValue, forKey: ClipboardOutputPolicy.storageKey)
    }

    func copyLatestResult() {
        Task { [weak self] in
            guard let text = await HistoryStore.shared.latestCopyableFinalText() else {
                await MainActor.run {
                    self?.model.refresh()
                }
                return
            }
            await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                self?.model.showActionFeedback(L("已复制上一条结果", "Copied last result"))
            }
        }
    }

    func startRevise() {
        appDelegate.requestMenuBarReviseStart()
    }

    func undoLatestRevise() {
        appDelegate.appState.performReviseUndo()
    }

    func openAskAnything() {
        appDelegate.presentAskAnything(sessionID: nil)
    }

    func openVocabulary() {
        appDelegate.navigationModel.selectedTab = .vocabulary
        appDelegate.presentSettings()
    }

    func openHistory() {
        appDelegate.navigationModel.selectedTab = .history
        appDelegate.presentSettings()
    }

    func openModes() {
        appDelegate.navigationModel.selectedTab = .modes
        appDelegate.presentSettings()
    }

    /// The app-level entry point is deliberately deterministic: it always
    /// opens the Home overview instead of restoring whichever workspace was
    /// last visible in the window.
    func openType4Me() {
        openApplication(.home)
    }

    func openSettings() {
        openApplication(.settings)
    }

    func openModels() {
        openApplication(.models)
    }


    func openPlugins() {
        openApplication(.plugins)
    }
    func openASRSettings() {
        appDelegate.navigationModel.pendingModelCategory = .asr
        openModels()
    }

    func openProcessingEngineSettings() {
        appDelegate.navigationModel.pendingModelCategory = .llm
        openModels()
    }

    private func openApplication(_ destination: MenuBarApplicationDestination) {
        appDelegate.navigationModel.selectedTab = destination.settingsTab
        appDelegate.presentSettings()
    }

    func openPermissionGuide() {
        appDelegate.presentPermissionGuide()
    }

    func performUpdateAction() {
        let updater = appDelegate.appUpdater
        switch updater.state {
        case .idle:
            if !updater.canInstallUpdates {
                NSWorkspace.shared.open(AppUpdater.releasesPage)
            } else if let release = appDelegate.appState.availableUpdates.first {
                updater.downloadUpdate(release: release)
            }
        case .downloading:
            updater.cancelDownload()
        case .readyToInstall:
            updater.installAndRestart()
        case .failed:
            updater.retryDownload(latest: appDelegate.appState.availableUpdates.first)
        case .verifying, .installing:
            break
        }
    }
}

enum MenuBarSelectionState {
    static func resolvedASRProvider(raw: String, fallback: ASRProvider) -> ASRProvider {
        if !raw.isEmpty, let provider = ASRProvider(rawValue: raw) {
            return provider
        }
        return fallback
    }

    static func resolvedLLMProvider(raw: String, fallback: LLMProvider) -> LLMProvider {
        if !raw.isEmpty, let provider = LLMProvider(rawValue: raw) {
            return provider
        }
        return fallback
    }

    static func resolvedMicrophoneMode(raw: String, fallback: AudioInputDevicePreferenceMode) -> AudioInputDevicePreferenceMode {
        AudioInputDevicePreferenceMode(rawValue: raw) ?? fallback
    }
}

/// Redesigned macOS Control Center-style Menu Bar popover for Type4U.
/// Organizes controls into 4 scannable zones:
/// 1. Live status header + primary dictation / stop CTA
/// 2. 2×2 high-frequency toggle tiles (Voiceprint / Revise / Whisper / Live Captions)
/// 3. Inline audio & engine selectors (Microphone / ASR / LLM)
/// 4. Quick jump grid + clean footer bar
struct MenuBarControlCenterView: View {
    @Environment(AppState.self) private var appState
    @Environment(AppUpdater.self) private var appUpdater
    @Environment(MenuBarActionCoordinator.self) private var actions
    @Environment(MenuBarControlCenterModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    @AppStorage(LiveTranscriptDisplayPreference.storageKey)
    private var liveTranscriptEnabled = LiveTranscriptDisplayPreference.defaultValue
    @AppStorage(VoiceprintSettings.enabledKey)
    private var voiceprintEnabled = false
    @AppStorage(WhisperBoostSettings.modeKey)
    private var whisperBoostModeRaw = WhisperBoostMode.auto.rawValue
    @AppStorage(ClipboardOutputPolicy.storageKey)
    private var clipboardOutputPolicyRaw = ClipboardOutputPolicy.defaultValue.rawValue
    @AppStorage(CJKSpacingMode.storageKey) private var cjkSpacingRaw = CJKSpacingMode.defaultValue
    @AppStorage(CornerQuotePreference.storageKey) private var useCornerQuotes = CornerQuotePreference.defaultValue
    @AppStorage(DynamicIslandSettings.enabledKey) private var dynamicIslandEnabled = false
    @AppStorage(ScenePresetSettings.activePresetIDKey) private var activeScenePresetIDRaw = ""
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @AppStorage("tf_settingsTheme") private var settingsTheme = SettingsTheme.system.rawValue
    @AppStorage(KeychainService.selectedASRProviderKey)
    private var selectedASRProviderRaw = ""
    @AppStorage(KeychainService.selectedLLMProviderKey)
    private var selectedLLMProviderRaw = ""
    @AppStorage(AudioInputDevicePreferenceStore.modeKey)
    private var microphonePreferenceModeRaw = AudioInputDevicePreferenceMode.systemDefault.rawValue
    @AppStorage(AudioInputDevicePreferenceStore.priorityEntriesKey)
    private var microphonePriorityEntriesRaw = ""

    @State private var reviseEnabled = ReviseSettingsStore.shared.load().enabled
    @State private var skydive = SkydiveDesktopPlugin.shared
    @State private var hoveredID: String? = nil

    private var currentASRProvider: ASRProvider {
        MenuBarSelectionState.resolvedASRProvider(raw: selectedASRProviderRaw, fallback: model.selectedASRProvider)
    }

    private var currentLLMProvider: LLMProvider {
        MenuBarSelectionState.resolvedLLMProvider(raw: selectedLLMProviderRaw, fallback: model.selectedLLMProvider)
    }

    private var currentMicrophoneMode: AudioInputDevicePreferenceMode {
        MenuBarSelectionState.resolvedMicrophoneMode(raw: microphonePreferenceModeRaw, fallback: model.microphonePreferenceMode)
    }

    // MARK: - Adaptive Control Center Surfaces

    private static let moduleFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.085)
            : NSColor(white: 1.0, alpha: 0.78)
    })

    private static let moduleHoverFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.135)
            : NSColor(white: 1.0, alpha: 0.94)
    })

    private static let rowHoverFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.08)
            : NSColor(white: 0.0, alpha: 0.045)
    })

    private static let hairlineStroke = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.11)
            : NSColor(white: 0.0, alpha: 0.065)
    })

    private static let moduleShadow = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.0, alpha: 0.22)
            : NSColor(white: 0.0, alpha: 0.045)
    })

    private static let inactiveBadgeFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.12)
            : NSColor(white: 0.0, alpha: 0.065)
    })

    private static let popoverTint = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 0.55)
            : NSColor(srgbRed: 0.95, green: 0.96, blue: 0.98, alpha: 0.65)
    })

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection

            if let issue = model.permissionIssue {
                alertStrip(
                    icon: "exclamationmark.triangle.fill",
                    color: TF.settingsAccentAmber,
                    text: issue.title,
                    actionTitle: L("去授权", "Fix")
                ) {
                    dismiss()
                    actions.openPermissionGuide()
                }
            } else if appState.barPhase == .error, !appState.feedbackMessage.isEmpty {
                alertStrip(
                    icon: "exclamationmark.circle.fill",
                    color: TF.settingsAccentRed,
                    text: appState.feedbackMessage,
                    actionTitle: nil,
                    action: {}
                )
            } else if shouldShowUpdate {
                alertStrip(
                    icon: "arrow.down.circle.fill",
                    color: TF.settingsAccentBlue,
                    text: updateActionTitle,
                    actionTitle: L("更新", "Update")
                ) {
                    dismiss()
                    actions.performUpdateAction()
                }
            }

            quickToggleGrid

            audioAndEngineCard

            quickWorkspaceBar

            footerBar
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 9)
        .frame(width: 306)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Self.popoverTint
            }
        )
        .preferredColorScheme(SettingsTheme.resolve(settingsTheme).colorScheme)
        .id(language)
        .onAppear {
            registerGlobalOpenActions()
            model.refresh()
            reviseEnabled = ReviseSettingsStore.shared.load().enabled
        }
        .onReceive(NotificationCenter.default.publisher(for: .reviseSettingsDidChange)) { _ in
            reviseEnabled = ReviseSettingsStore.shared.load().enabled
        }
    }

    // MARK: - 1. Clean Borderless Header

    private var headerSection: some View {
        HStack(spacing: 9) {
            appBrandIcon

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("Type4U")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.primary)
                    statusInlineLabel
                }

                modePickerMenu
            }

            Spacer(minLength: 6)

            primaryHeaderControl
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private var appBrandIcon: some View {
        if let appIcon = NSApp.applicationIconImage {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 38, height: 38)
        } else {
            Image(systemName: "paperplane.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.24, green: 0.58, blue: 1.0), Color(red: 0.0, green: 0.44, blue: 0.98)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
        }
    }

    private var statusInlineLabel: some View {
        let info: (text: String, color: Color) = {
            if skydive.isRunning {
                return (L("操控中", "Skydive"), TF.settingsAccentBlue)
            }
            switch appState.barPhase {
            case .preparing, .recording:
                return (L("录音中", "Live"), TF.settingsAccentRed)
            case .finishing, .processing, .recovering:
                return (L("处理中", "Busy"), TF.settingsAccentBlue)
            case .error:
                return (L("异常", "Error"), TF.settingsAccentRed)
            case .hidden, .done:
                return (L("待命", "Ready"), TF.settingsAccentGreen)
            }
        }()

        return HStack(spacing: 4) {
            Circle()
                .fill(info.color)
                .frame(width: 6, height: 6)
            Text(info.text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var modePickerMenu: some View {
        Menu {
            ForEach(appState.availableModes) { mode in
                Button {
                    dismiss()
                    actions.startRecording(modeID: mode.id)
                } label: {
                    if let summary = hotkeySummary(for: mode) {
                        Text("\(modeMenuTitle(mode))  (\(summary))")
                    } else {
                        Text(modeMenuTitle(mode))
                    }
                }
            }
            Divider()
            Button(L("管理模式…", "Manage Modes…")) {
                dismiss()
                actions.openModes()
            }
        } label: {
            HStack(spacing: 3) {
                Text(localizedModeName(appState.currentMode))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(hoveredID == "mode-picker" ? Self.rowHoverFill : .clear)
            )
            .offset(x: -5)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .disabled(!canStartRecording)
        .onHover { hoveredID = $0 ? "mode-picker" : (hoveredID == "mode-picker" ? nil : hoveredID) }
    }

    @ViewBuilder
    private var primaryHeaderControl: some View {
        if skydive.isRunning {
            Button {
                skydive.stop(clearOverlay: true)
                dismiss()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(L("急停", "Stop"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(TF.settingsAccentRed))
            }
            .buttonStyle(.plain)
        } else if appState.barPhase == .preparing || appState.barPhase == .recording {
            HStack(spacing: 6) {
                Button {
                    actions.cancelRecording()
                    dismiss()
                } label: {
                    Text(L("取消", "Cancel"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(Capsule().fill(Self.inactiveBadgeFill))
                }
                .buttonStyle(.plain)

                Button {
                    actions.finishRecording()
                    dismiss()
                } label: {
                    Text(L("完成", "Done"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(Capsule().fill(TF.settingsAccentBlue))
                }
                .buttonStyle(.plain)
            }
        } else {
            Button {
                let modeID = appState.currentMode.id
                dismiss()
                actions.startRecording(modeID: modeID)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L("开始听写", "Dictate"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .frame(height: 30)
                .background(
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.14, green: 0.56, blue: 1.0),
                                    Color(red: 0.0, green: 0.44, blue: 0.96),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                )
                .shadow(color: Color(red: 0.0, green: 0.44, blue: 0.96).opacity(0.28), radius: 5, x: 0, y: 2)
                .opacity(canStartRecording ? (hoveredID == "start-cta" ? 0.92 : 1.0) : 0.45)
            }
            .buttonStyle(.plain)
            .disabled(!canStartRecording)
            .onHover { hoveredID = $0 ? "start-cta" : (hoveredID == "start-cta" ? nil : hoveredID) }
        }
    }

    // MARK: - 2. 2×2 Apple Control Center Toggle Modules

    private var quickToggleGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
            spacing: 8
        ) {
            quickToggleTile(
                id: "tile-vp",
                icon: "person.wave.2.fill",
                title: L("声纹过滤", "Voiceprint"),
                subtitle: voiceprintEnabled ? L("仅限本人", "Owner only") : L("已关闭", "Off"),
                isOn: voiceprintEnabled
            ) {
                voiceprintEnabled.toggle()
            }

            quickToggleTile(
                id: "tile-revise",
                icon: "arrow.triangle.2.circlepath",
                title: L("说完改口", "Voice Revise"),
                subtitle: reviseEnabled ? L("语义纠错开", "Inline on") : L("已关闭", "Off"),
                isOn: reviseEnabled
            ) {
                let next = !reviseEnabled
                reviseEnabled = next
                var settings = ReviseSettingsStore.shared.load()
                settings.enabled = next
                _ = try? ReviseSettingsStore.shared.save(settings)
            }

            let whisperMode = WhisperBoostMode(rawValue: whisperBoostModeRaw) ?? .auto
            quickToggleTile(
                id: "tile-whisper",
                icon: whisperMode == .auto ? "waveform.badge.mic" : "moon.stars.fill",
                title: L("深夜轻声", "Whisper"),
                subtitle: WhisperBoostSettings.statusSubtitle(for: whisperMode),
                isOn: whisperMode != .off
            ) {
                let next = whisperMode.nextInCycle
                whisperBoostModeRaw = next.rawValue
                WhisperBoostSettings.setMode(next)
            }

            let islandProfile = DynamicIslandController.currentPointerDisplayProfile()
            quickToggleTile(
                id: "tile-island",
                icon: islandProfile == .physicalNotch ? "macbook" : "macwindow.on.rectangle",
                title: L("灵动岛", "Island HUD"),
                subtitle: dynamicIslandEnabled
                    ? (islandProfile == .physicalNotch ? L("物理刘海双翼", "Notch wings") : L("扩展屏光带", "Wide pill"))
                    : L("底部浮条", "Bottom bar"),
                isOn: dynamicIslandEnabled
            ) {
                dynamicIslandEnabled.toggle()
                if !dynamicIslandEnabled {
                    DynamicIslandController.shared.hideImmediately()
                }
            }
        }
    }

    private func quickToggleTile(
        id: String,
        icon: String,
        title: String,
        subtitle: String,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredID == id
        return Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isOn ? Color.white : Color.secondary)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(
                                isOn
                                    ? AnyShapeStyle(
                                        LinearGradient(
                                            colors: [
                                                Color(red: 0.16, green: 0.58, blue: 1.0),
                                                Color(red: 0.0, green: 0.45, blue: 0.98),
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    : AnyShapeStyle(Self.inactiveBadgeFill)
                            )
                    )

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isOn ? TF.settingsAccentBlue : .secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isHovered ? Self.moduleHoverFill : Self.moduleFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Self.hairlineStroke, lineWidth: 0.5)
            )
            .shadow(color: Self.moduleShadow, radius: 2.5, x: 0, y: 1)
        }
        .buttonStyle(.plain)
        .onHover { hoveredID = $0 ? id : (hoveredID == id ? nil : hoveredID) }
    }

    // MARK: - 3. Unified Audio & Engine Selector Module

    private var audioAndEngineCard: some View {
        let _ = microphonePriorityEntriesRaw
        return VStack(spacing: 0) {
            selectorRow(
                id: "sel-mic",
                icon: "mic.fill",
                label: L("麦克风", "Microphone"),
                value: activeMicrophoneSummary
            ) {
                menuSelectionToggle(systemDefaultMicrophoneTitle, isSelected: currentMicrophoneMode == .systemDefault) {
                    actions.setMicrophone(.systemDefault)
                }
                if !model.inputDevices.isEmpty {
                    Divider()
                    ForEach(model.inputDevices) { device in
                        menuSelectionToggle(device.name, isSelected: model.selectedPriorityMicrophoneUID == device.uid) {
                            actions.setMicrophone(.device(device))
                        }
                    }
                }
                Divider()
                Button(L("管理麦克风设置…", "Microphone Settings…")) {
                    dismiss()
                    actions.openSettings()
                }
            }

            insetDivider

            selectorRow(
                id: "sel-asr",
                icon: "waveform",
                label: L("语音识别", "Speech"),
                value: currentASRProvider.displayName
            ) {
                if model.configuredASRProviders.isEmpty {
                    Text(L("未配置识别引擎", "No ASR configured"))
                } else {
                    ForEach(model.configuredASRProviders) { item in
                        menuSelectionToggle(item.title, isSelected: item.provider == currentASRProvider) {
                            actions.setASRProvider(item.provider)
                        }
                    }
                }
                Divider()
                Button(L("配置识别引擎…", "Configure ASR…")) {
                    dismiss()
                    actions.openASRSettings()
                }
            }

            insetDivider

            selectorRow(
                id: "sel-llm",
                icon: "sparkles",
                label: L("文本模型", "Model"),
                value: currentLLMProvider.displayName
            ) {
                if model.configuredLLMProviders.isEmpty {
                    Text(L("未配置文本模型", "No LLM configured"))
                } else {
                    ForEach(model.configuredLLMProviders) { item in
                        menuSelectionToggle(item.title, isSelected: item.provider == currentLLMProvider) {
                            actions.setLLMProvider(item.provider)
                        }
                    }
                }
                Divider()
                Button(L("配置文本模型…", "Configure LLM…")) {
                    dismiss()
                    actions.openProcessingEngineSettings()
                }
            }

            if appState.currentMode.id == ProcessingMode.translationModeId,
               let target = model.translationTarget {
                insetDivider
                selectorRow(
                    id: "sel-trans",
                    icon: "globe",
                    label: L("翻译目标", "Translate"),
                    value: target.displayName
                ) {
                    ForEach(TranslationLanguage.allCases) { lang in
                        menuSelectionToggle(lang.displayName, isSelected: lang == target) {
                            actions.setTranslationTarget(lang)
                        }
                    }
                }
            }

            insetDivider

            let _ = activeScenePresetIDRaw
            let allPresets = ScenePresetStore.shared.allPresets()
            let currentPreset = ScenePresetStore.shared.activePreset
            let currentFocus = SystemFocusMonitor.shared.activeMode
            let currentKB = KeyboardHardwareMonitor.shared.primaryExternalKeyboard
            selectorRow(
                id: "sel-scene-preset",
                icon: currentFocus?.symbolName ?? currentPreset?.icon ?? "moon.circle.fill",
                label: L("场景预设", "Scene"),
                value: currentPreset?.name ?? L("默认", "Default")
            ) {
                if let focus = currentFocus {
                    Text(L("系统专注模式：\(focus.name)", "macOS Focus: \(focus.name)"))
                }
                if let kb = currentKB {
                    Text(L("外接键盘：\(kb.name)", "Keyboard: \(kb.name)"))
                }
                if currentFocus != nil || currentKB != nil {
                    Divider()
                }
                ForEach(allPresets) { preset in
                    menuSelectionToggle(preset.name, isSelected: preset.id == currentPreset?.id) {
                        ScenePresetStore.shared.activate(presetID: preset.id, appState: appState)
                    }
                }
                Divider()
                Button(L("管理场景预设与 MBTI 画像…", "Manage Scenes & MBTI…")) {
                    dismiss()
                    actions.openPlugins()
                }
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Self.moduleFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Self.hairlineStroke, lineWidth: 0.5)
        )
        .shadow(color: Self.moduleShadow, radius: 2.5, x: 0, y: 1)
        .disabled(runtimeSettingsLocked)
    }

    private var insetDivider: some View {
        Rectangle()
            .fill(Self.hairlineStroke)
            .frame(height: 0.5)
            .padding(.leading, 34)
            .padding(.trailing, 8)
    }

    private func selectorRow<MenuContent: View>(
        id: String,
        icon: String,
        label: String,
        value: String,
        @ViewBuilder menuContent: () -> MenuContent
    ) -> some View {
        let isHovered = hoveredID == id
        return Menu {
            menuContent()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(TF.settingsAccentBlue)
                    .frame(width: 20, height: 20)

                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Text(value)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 136, alignment: .trailing)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6.5)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? Self.rowHoverFill : .clear)
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .onHover { hoveredID = $0 ? id : (hoveredID == id ? nil : hoveredID) }
    }

    private var activeMicrophoneSummary: String {
        if currentMicrophoneMode == .priority, let active = model.effectiveInputDevice {
            return active.name
        }
        if let sys = model.systemDefaultInputDevice {
            return sys.name
        }
        return L("跟随系统", "System")
    }

    // MARK: - 4. Unified Quick-Launch Dock Bar (Zero Truncation)

    private var quickWorkspaceBar: some View {
        VStack(spacing: 6) {
            if let feedback = model.lastActionFeedback {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(TF.settingsAccentGreen)
                    Text(feedback)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 6)
            }

            HStack(spacing: 2) {
                dockActionItem(
                    id: "dock-copy",
                    icon: "doc.on.doc",
                    title: L("复制上条", "Copy"),
                    disabled: !model.canCopyLatestResult
                ) {
                    actions.copyLatestResult()
                }

                dockActionItem(
                    id: "dock-plugins",
                    icon: "puzzlepiece.extension",
                    title: L("插件中心", "Plugins"),
                    disabled: false
                ) {
                    dismiss()
                    actions.openPlugins()
                }

                dockActionItem(
                    id: "dock-vocab",
                    icon: "book.closed",
                    title: L("词库", "Vocab"),
                    disabled: false
                ) {
                    dismiss()
                    actions.openVocabulary()
                }

                dockActionItem(
                    id: "dock-history",
                    icon: "clock.arrow.circlepath",
                    title: L("历史", "History"),
                    disabled: false
                ) {
                    dismiss()
                    actions.openHistory()
                }
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Self.moduleFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Self.hairlineStroke, lineWidth: 0.5)
            )
            .shadow(color: Self.moduleShadow, radius: 2.5, x: 0, y: 1)
        }
    }

    private func dockActionItem(
        id: String,
        icon: String,
        title: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = !disabled && hoveredID == id
        return Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(disabled ? Color.secondary.opacity(0.45) : TF.settingsAccentBlue)
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(disabled ? Color.secondary.opacity(0.45) : Color.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHovered ? Self.rowHoverFill : .clear)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hoveredID = $0 ? id : (hoveredID == id ? nil : hoveredID) }
    }

    // MARK: - 5. Minimal Footer Strip

    private var footerBar: some View {
        VStack(spacing: 7) {
            Rectangle()
                .fill(Self.hairlineStroke)
                .frame(height: 0.5)
                .padding(.horizontal, 2)

            HStack(spacing: 4) {
                Menu {
                    Toggle(
                        L("实时字幕", "Live Transcript"),
                        isOn: Binding(
                            get: { liveTranscriptEnabled },
                            set: { actions.setLiveTranscript($0) }
                        )
                    )
                    Divider()
                    Menu(L("剪贴板保留", "Clipboard Retention")) {
                        ForEach(ClipboardOutputPolicy.allCases) { policy in
                            menuSelectionToggle(policy.displayName, isSelected: policy.rawValue == clipboardOutputPolicyRaw) {
                                actions.setClipboardOutputPolicy(policy)
                            }
                        }
                    }
                    if appState.currentMode.supportsOutputFormatting {
                        Menu(L("当前模式标点", "Punctuation")) {
                            ForEach(ModePunctuationMode.allCases, id: \.self) { mode in
                                menuSelectionToggle(punctuationTitle(mode), isSelected: mode == appState.currentMode.punctuationMode) {
                                    actions.setPunctuationMode(mode)
                                }
                            }
                        }
                    }
                    Menu(L("中英文间距", "CJK Spacing")) {
                        ForEach(CJKSpacingMode.allCases, id: \.rawValue) { mode in
                            menuSelectionToggle(cjkSpacingTitle(mode), isSelected: mode.rawValue == cjkSpacingRaw) {
                                actions.setCJKSpacing(mode)
                            }
                        }
                    }
                    Toggle(
                        L("直角引号「」", "Corner Quotes 「」"),
                        isOn: Binding(get: { useCornerQuotes }, set: { actions.setCornerQuotes($0) })
                    )
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .medium))
                        Text(L("格式", "Format"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(hoveredID == "foot-fmt" ? Self.rowHoverFill : .clear)
                    )
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .disabled(runtimeSettingsLocked)
                .onHover { hoveredID = $0 ? "foot-fmt" : (hoveredID == "foot-fmt" ? nil : hoveredID) }

                Spacer()

                footerButton(id: "foot-settings", icon: "gearshape", title: L("设置", "Settings")) {
                    dismiss()
                    actions.openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)

                footerButton(id: "foot-quit", icon: "power", title: L("退出", "Quit")) {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            }
        }
    }

    private func footerButton(
        id: String,
        icon: String,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hoveredID == id ? Self.rowHoverFill : .clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { hoveredID = $0 ? id : (hoveredID == id ? nil : hoveredID) }
    }

    private func alertStrip(
        icon: String,
        color: Color,
        text: String,
        actionTitle: String?,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 4)
            if let actionTitle {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(color.opacity(0.14)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(color.opacity(0.10))
        )
    }

    // MARK: - Helpers

    private var systemDefaultMicrophoneTitle: String {
        guard let device = model.systemDefaultInputDevice else {
            return L("跟随系统", "Follow System")
        }
        return L("跟随系统（当前：\(device.name)）", "Follow System (Current: \(device.name))")
    }

    private var canStartRecording: Bool {
        MenuBarPresentation.canStartRecording(in: appState.barPhase)
    }

    private var runtimeSettingsLocked: Bool {
        MenuBarPresentation.locksRuntimeSettings(in: appState.barPhase)
    }

    private var shouldShowUpdate: Bool {
        if !appState.availableUpdates.isEmpty { return true }
        switch appUpdater.state {
        case .idle: return false
        case .downloading, .verifying, .readyToInstall, .installing, .failed: return true
        }
    }

    private var updateActionTitle: String {
        switch appUpdater.state {
        case .idle:
            if let release = appState.availableUpdates.first {
                return L("发现新版本 \(release.version)", "Update \(release.version) Available")
            }
            return L("检查更新…", "Check for Updates…")
        case .downloading(let progress):
            return L("下载更新中 \(Int(progress * 100))%", "Downloading \(Int(progress * 100))%")
        case .verifying:
            return L("正在验证更新…", "Verifying Update…")
        case .readyToInstall:
            return L("更新就绪，点击重启", "Install & Restart")
        case .installing:
            return L("正在安装更新…", "Installing Update…")
        case .failed:
            return L("更新下载失败，重试", "Retry Update Download")
        }
    }

    private func modeMenuTitle(_ mode: ProcessingMode) -> String {
        guard mode.id == ProcessingMode.translationModeId,
              let target = model.translationTarget
        else { return localizedModeName(mode) }
        return "\(localizedModeName(mode)) → \(target.displayName)"
    }

    private func localizedModeName(_ mode: ProcessingMode) -> String {
        _ = language
        return mode.localizedDisplayName
    }

    private func hotkeySummary(for mode: ProcessingMode) -> String? {
        guard !mode.hotkeyBindings.isEmpty else { return nil }
        return mode.hotkeyBindings
            .map { HotkeyRecorderView.keyDisplayName(keyCode: $0.keyCode, modifiers: $0.modifiers) }
            .joined(separator: " / ")
    }

    private func menuSelectionToggle(
        _ title: String,
        isSelected: Bool,
        select: @escaping () -> Void
    ) -> some View {
        Toggle(title, isOn: Binding(
            get: { isSelected },
            set: { _ in select() }
        ))
    }

    private func punctuationTitle(_ mode: ModePunctuationMode) -> String {
        switch mode {
        case .inherit: return L("跟随通用设置", "Follow General Settings")
        case .preserve: return L("保留标点", "Keep Punctuation")
        case .stripTrailing: return L("去除句末标点", "Strip Trailing Punctuation")
        case .questionsAndExclamationsOnly: return L("只保留问号和感叹号", "Keep ? and ! Only")
        case .removeAll: return L("去除所有标点", "Remove All Punctuation")
        }
    }

    private func cjkSpacingTitle(_ mode: CJKSpacingMode) -> String {
        switch mode {
        case .pangu: return L("盘古之白", "Pangu Spacing")
        case .off: return L("保持原样", "Keep As Is")
        case .remove: return L("移除空格", "Remove Spaces")
        }
    }

    private func registerGlobalOpenActions() {
        AppDelegate.openSettingsAction = { [openWindow] in
            openWindow(id: "settings")
        }
        AppDelegate.openPermissionGuideAction = { [openWindow] in
            openWindow(id: "permission-guide")
        }
        AppDelegate.openSetupAction = { [openWindow] in
            openWindow(id: "setup")
        }
    }
}

enum MenuBarPresentation {
    static func canStartRecording(in phase: FloatingBarPhase) -> Bool {
        switch phase {
        case .hidden, .done, .error:
            return true
        case .preparing, .recording, .finishing, .processing, .recovering:
            return false
        }
    }

    static func locksRuntimeSettings(in phase: FloatingBarPhase) -> Bool {
        phase == .preparing || phase == .recording || phase == .finishing
    }
}
