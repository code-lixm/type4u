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
    @AppStorage(WhisperBoostSettings.enabledKey)
    private var whisperBoostEnabled = false
    @AppStorage(ClipboardOutputPolicy.storageKey)
    private var clipboardOutputPolicyRaw = ClipboardOutputPolicy.defaultValue.rawValue
    @AppStorage(CJKSpacingMode.storageKey)
    private var cjkSpacingRaw = CJKSpacingMode.defaultValue
    @AppStorage(CornerQuotePreference.storageKey)
    private var useCornerQuotes = CornerQuotePreference.defaultValue
    @AppStorage(DynamicIslandSettings.enabledKey) private var dynamicIslandEnabled = false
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

    private var currentASRProvider: ASRProvider {
        MenuBarSelectionState.resolvedASRProvider(raw: selectedASRProviderRaw, fallback: model.selectedASRProvider)
    }

    private var currentLLMProvider: LLMProvider {
        MenuBarSelectionState.resolvedLLMProvider(raw: selectedLLMProviderRaw, fallback: model.selectedLLMProvider)
    }

    private var currentMicrophoneMode: AudioInputDevicePreferenceMode {
        MenuBarSelectionState.resolvedMicrophoneMode(raw: microphonePreferenceModeRaw, fallback: model.microphonePreferenceMode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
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

            quickWorkspaceGrid

            footerBar
        }
        .padding(12)
        .frame(width: 318)
        .background(TF.settingsBg)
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

    // MARK: - 1. Header & Primary CTA

    private var headerSection: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(appState.barPhase == .recording ? TF.settingsAccentRed : TF.settingsAccentBlue)
                    )

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("Type4U")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(TF.settingsText)
                        statusPill
                    }
                    Text(localizedModeName(appState.currentMode))
                        .font(.system(size: 11))
                        .foregroundStyle(TF.settingsTextTertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            primaryHeaderControl
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).fill(TF.settingsCard))
        .overlay(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).strokeBorder(TF.settingsBorder, lineWidth: 0.75))
    }

    private var statusPill: some View {
        let info: (text: String, color: Color) = {
            if skydive.isRunning {
                return (L("桌面操控中", "Skydive"), TF.settingsAccentBlue)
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
                .frame(width: 5.5, height: 5.5)
            Text(info.text)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(info.color)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(info.color.opacity(0.12)))
    }

    @ViewBuilder
    private var primaryHeaderControl: some View {
        if skydive.isRunning {
            Button(L("急停", "Stop")) {
                skydive.stop(clearOverlay: true)
                dismiss()
            }
            .buttonStyle(.tf(.destructive, size: .small))
        } else if appState.barPhase == .preparing || appState.barPhase == .recording {
            HStack(spacing: 5) {
                Button(L("取消", "Cancel")) {
                    actions.cancelRecording()
                    dismiss()
                }
                .buttonStyle(.tf(.ghost, size: .small))

                Button(L("完成", "Done")) {
                    actions.finishRecording()
                    dismiss()
                }
                .buttonStyle(.tf(.primary, size: .small))
            }
        } else {
            HStack(spacing: 4) {
                Button {
                    let modeID = appState.currentMode.id
                    dismiss()
                    actions.startRecording(modeID: modeID)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(L("开始听写", "Dictate"))
                    }
                }
                .buttonStyle(.tf(.primary, size: .small))
                .disabled(!canStartRecording)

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
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(TF.settingsTextSecondary)
                        .frame(width: 24, height: 26)
                        .background(RoundedRectangle(cornerRadius: TF.radiusSM, style: .continuous).fill(TF.settingsControl))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(!canStartRecording)
                .accessibilityLabel(L("选择模式开始听写", "Choose mode to dictate"))
            }
        }
    }

    // MARK: - 2. 2×2 Quick Toggle Tiles (Apple Control Center Rhythm)

    private var quickToggleGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
            spacing: 8
        ) {
            quickToggleTile(
                icon: "person.wave.2.fill",
                title: L("声纹过滤", "Voiceprint"),
                subtitle: voiceprintEnabled ? L("仅识别本人", "Owner only") : L("已关闭", "Off"),
                isOn: voiceprintEnabled
            ) {
                voiceprintEnabled.toggle()
            }

            quickToggleTile(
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

            quickToggleTile(
                icon: "moon.stars.fill",
                title: L("深夜轻声", "Whisper Boost"),
                subtitle: whisperBoostEnabled ? L("轻声增益开", "Boosted") : L("标准音量", "Normal"),
                isOn: whisperBoostEnabled
            ) {
                whisperBoostEnabled.toggle()
            }

            quickToggleTile(
                icon: "macwindow.on.rectangle",
                title: L("灵动岛", "Dynamic Island"),
                subtitle: dynamicIslandEnabled ? L("顶部刘海 HUD", "Notch HUD") : L("底部浮条", "Bottom bar"),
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
        icon: String,
        title: String,
        subtitle: String,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isOn ? .white : TF.settingsTextSecondary)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle().fill(isOn ? TF.settingsAccentBlue : TF.settingsControl)
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TF.settingsText)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(isOn ? TF.settingsAccentBlue : TF.settingsTextTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                    .fill(TF.settingsCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                    .strokeBorder(
                        isOn ? TF.settingsAccentBlue.opacity(0.32) : TF.settingsBorder,
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 3. Audio & Engine Card (Inline Active Values)

    private var audioAndEngineCard: some View {
        let _ = microphonePriorityEntriesRaw
        return VStack(spacing: 0) {
            selectorRow(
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

            SettingsDivider()

            selectorRow(
                icon: "waveform.and.mic",
                label: L("语音识别", "Speech Engine"),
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

            SettingsDivider()

            selectorRow(
                icon: "sparkles",
                label: L("文本模型", "LLM Engine"),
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
                SettingsDivider()
                selectorRow(
                    icon: "globe",
                    label: L("翻译目标", "Translate To"),
                    value: target.displayName
                ) {
                    ForEach(TranslationLanguage.allCases) { lang in
                        menuSelectionToggle(lang.displayName, isSelected: lang == target) {
                            actions.setTranslationTarget(lang)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).fill(TF.settingsCard))
        .overlay(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).strokeBorder(TF.settingsBorder, lineWidth: 0.75))
        .disabled(runtimeSettingsLocked)
    }

    private func selectorRow<MenuContent: View>(
        icon: String,
        label: String,
        value: String,
        @ViewBuilder menuContent: () -> MenuContent
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(TF.settingsAccentBlue)
                .frame(width: 18)
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(TF.settingsText)
            Spacer(minLength: 6)
            Menu {
                menuContent()
            } label: {
                HStack(spacing: 4) {
                    Text(value)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(TF.settingsTextSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 148, alignment: .trailing)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(TF.settingsTextTertiary)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(TF.settingsControl))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 6)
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

    // MARK: - 4. Quick Workspace Actions

    private var quickWorkspaceGrid: some View {
        VStack(spacing: 6) {
            if let feedback = model.lastActionFeedback {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(TF.settingsAccentGreen)
                    Text(feedback)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(TF.settingsTextSecondary)
                    Spacer()
                }
                .padding(.horizontal, 4)
            }

            HStack(spacing: 6) {
                compactActionChip(
                    icon: "doc.on.doc",
                    title: L("复制上条", "Copy Last"),
                    disabled: !model.canCopyLatestResult
                ) {
                    actions.copyLatestResult()
                }

                compactActionChip(
                    icon: "puzzlepiece.extension",
                    title: L("插件 / Skydive", "Plugins"),
                    disabled: false
                ) {
                    dismiss()
                    actions.openPlugins()
                }

                compactActionChip(
                    icon: "book.closed",
                    title: L("词库", "Vocab"),
                    disabled: false
                ) {
                    dismiss()
                    actions.openVocabulary()
                }

                compactActionChip(
                    icon: "clock.arrow.circlepath",
                    title: L("历史", "History"),
                    disabled: false
                ) {
                    dismiss()
                    actions.openHistory()
                }
            }
        }
    }

    private func compactActionChip(
        icon: String,
        title: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(disabled ? TF.settingsTextTertiary : TF.settingsAccentBlue)
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(disabled ? TF.settingsTextTertiary : TF.settingsText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).fill(TF.settingsCard))
            .overlay(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).strokeBorder(TF.settingsBorder, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: - 5. Footer Bar (Output Format + Main Window + Quit)

    private var footerBar: some View {
        HStack(spacing: 6) {
            Menu {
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
                    Image(systemName: "textformat")
                        .font(.system(size: 10.5, weight: .medium))
                    Text(L("格式", "Format"))
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(TF.settingsTextSecondary)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(TF.settingsControl))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(runtimeSettingsLocked)

            Spacer()

            Button(L("打开设置", "Settings")) {
                dismiss()
                actions.openSettings()
            }
            .buttonStyle(.tf(.ghost, size: .small))
            .keyboardShortcut(",", modifiers: .command)

            Button(L("退出", "Quit")) {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.tf(.ghost, size: .small))
            .keyboardShortcut("q", modifiers: .command)
        }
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
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(TF.settingsText)
                .lineLimit(2)
            Spacer(minLength: 4)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.tf(.secondary, size: .small))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).fill(color.opacity(0.11)))
        .overlay(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).strokeBorder(color.opacity(0.28), lineWidth: 0.75))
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
