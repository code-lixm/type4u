import SwiftUI

// MARK: - Navigation Item

enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
    case general
    case askAnything
    case models
    case vocabulary
    case modes
    case plugins
    case history
    case mobile
    case preferences
    case appearance
    case about
    case debug
    #if HAS_CLOUD_SUBSCRIPTION
    case account
    #endif

    var id: String { rawValue }

    #if HAS_CLOUD_SUBSCRIPTION
    static func tabs(for edition: AppEdition?) -> [SettingsTab] {
        switch edition {
        case .member:
            return [.general, .askAnything, .modes, .vocabulary, .history, .mobile, .preferences, .about]
        case .byoKey, .none:
            return [.general, .askAnything, .models, .vocabulary, .modes, .history, .mobile, .preferences, .about]
        }
    }
    #endif

    var displayName: String {
        switch self {
        case .general:     return L("首页", "Home")
        case .askAnything: return L("随便问", "Ask Anything")
        case .models:      return L("模型", "Models")
        case .vocabulary:  return L("词汇", "Vocabulary")
        case .modes:       return L("模式", "Modes")
        case .plugins:     return L("插件", "Plugins")
        case .history:     return L("历史", "History")
        case .mobile:      return L("手机版", "Mobile")
        case .preferences: return L("设置", "Settings")
        case .appearance:  return L("外观", "Appearance")
        case .about:       return L("关于", "About")
        case .debug:       return L("调试", "Debug")
        #if HAS_CLOUD_SUBSCRIPTION
        case .account:     return L("账户", "Account")
        #endif
        }
    }

    var subtitle: String {
        switch self {
        case .general:    return L("模式与使用概览", "Modes & usage overview")
        case .askAnything: return L("历史问答与持续追问", "Past questions & follow-ups")
        case .models:      return L("语音识别与 LLM 引擎", "ASR & LLM engines")
        case .vocabulary:  return L("热词与片段替换", "Hotwords & snippets")
        case .modes:       return L("推理与默认行为", "Processing & defaults")
        case .plugins:     return L("微内核插件与桌面操控", "Plugins & Skydive desktop")
        case .history:     return L("会话与日志保留", "Sessions & logs")
        case .mobile:      return L("下载手机版与同步配置", "Get the mobile app & sync setup")
        case .preferences: return L("偏好与系统权限", "Preferences & permissions")
        case .appearance:  return L("录音显示与文本输出", "Recording display & text output")
        case .about:       return L("版本、许可证与支持", "Version, license & support")
        case .debug:       return L("运行状态、日志与诊断", "Runtime, logs & diagnostics")
        #if HAS_CLOUD_SUBSCRIPTION
        case .account:     return L("登录与订阅管理", "Login & subscription")
        #endif
        }
    }

    var icon: String {
        switch self {
        case .general:     return "house"
        case .askAnything: return "text.bubble"
        case .models:      return "cpu"
        case .vocabulary:  return "book.closed"
        case .modes:       return "slider.horizontal.3"
        case .plugins:     return "puzzlepiece.extension"
        case .history:     return "clock.arrow.circlepath"
        case .mobile:      return "iphone"
        case .preferences: return "gearshape"
        case .appearance:  return "paintbrush"
        case .about:       return "questionmark.circle"
        case .debug:       return "ladybug"
        #if HAS_CLOUD_SUBSCRIPTION
        case .account:     return "person.crop.circle"
        #endif
        }
    }
}

@MainActor
@Observable
final class AppNavigationModel {
    var selectedTab: SettingsTab = .general
    var pendingModelCategory: ModelCategory?
    var pendingAskAnythingSessionID: UUID?
    var pendingModeSelectionID: UUID?
    var pendingModeCreation = false
}

// MARK: - Settings View

struct SettingsView: View {

    @Environment(AppState.self) private var appState
    @Environment(AppNavigationModel.self) private var navigationModel
    @State private var hoveredTab: SettingsTab?
    @State private var pendingHotwordCount = 0
    private let draftCoordinator = SettingsDraftCoordinator.shared
    @State private var windowBox = WeakSettingsWindowBox()
    @State private var isContentMounted = false
    @State private var bypassNextCloseGuard = false
    @AppStorage(SettingsTheme.storageKey) private var settingsTheme = SettingsTheme.defaultValue.rawValue
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    #if HAS_CLOUD_SUBSCRIPTION
    @State private var showDeviceConflict = false
    @AppStorage("tf_app_edition") private var editionRaw: String?
    private var edition: AppEdition? { editionRaw.flatMap { AppEdition(rawValue: $0) } }
    #endif

    private var selectedTab: SettingsTab {
        get { navigationModel.selectedTab }
        nonmutating set { navigationModel.selectedTab = newValue }
    }

    var body: some View {
        ZStack {
            TF.settingsBg
                .ignoresSafeArea()

            if isContentMounted {
                VStack(spacing: 0) {
                    topToolbarChrome
                    SettingsDivider()
                    content
                }
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .id(language)
        .frame(minWidth: 900, minHeight: 600)
        .settingsTooltipHost(.settings)
        .background(SettingsWindowConfigurator(
            windowBox: windowBox,
            theme: SettingsTheme.resolve(settingsTheme),
            onVisibilityChanged: { isVisible in
                isContentMounted = isVisible
            },
            onShouldClose: shouldCloseWindow
        ))
        .preferredColorScheme(SettingsTheme.resolve(settingsTheme).colorScheme)
        .onAppear {
            pendingHotwordCount = HotwordMemoryStore.shared.pendingPromotions().count
            if VocabularyNavigationCenter.shared.hasPendingSettingsNavigation {
                requestNavigation(to: .vocabulary, afterCommit: {
                    VocabularyNavigationCenter.shared.consumeSettingsNavigation()
                })
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: HotwordMemoryStore.didChangeNotification)) { _ in
            pendingHotwordCount = HotwordMemoryStore.shared.pendingPromotions().count
        }
        #if HAS_CLOUD_SUBSCRIPTION
        .onAppear {
            if (selectedTab == .models && edition == .member) ||
               (selectedTab == .account && edition != .member) {
                requestNavigation(to: .preferences)
            }
        }
        .onChange(of: editionRaw) { _, _ in
            if (selectedTab == .models && edition == .member) ||
               (selectedTab == .account && edition != .member) {
                requestNavigation(to: .preferences)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .cloudDeviceConflict)) { _ in
            showDeviceConflict = true
        }
        .alert(L("设备冲突", "Device Conflict"), isPresented: $showDeviceConflict) {
            Button(L("确定", "OK")) {
                if edition == .member { requestNavigation(to: .account) }
            }
        } message: {
            Text(L("你的账户已在其他设备登录，当前设备已自动登出。",
                    "Your account has been logged in on another device. This device has been signed out."))
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .navigateToMode)) { note in
            let modeId = note.object as? UUID
            requestNavigation(to: .modes, beforeCommit: {
                navigationModel.pendingModeSelectionID = modeId
            })
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToHistory)) { _ in
            requestNavigation(to: .history)
        }
        .onReceive(NotificationCenter.default.publisher(for: .navigateToVocabulary)) { note in
            requestNavigation(to: .vocabulary, afterCommit: {
                if note.object is VocabularyNavigationRequest {
                    VocabularyNavigationCenter.shared.consumeSettingsNavigation()
                }
            })
        }
    }

    // MARK: - Consolidated 5-Module Top Toolbar

    private enum PrimaryModule: String, CaseIterable, Identifiable {
        case home
        case dictation
        case vocabulary
        case history
        case engines
        case plugins

        var id: String { rawValue }

        var title: String {
            switch self {
            case .home:       return L("首页", "Home")
            case .dictation:  return L("听写", "Dictation")
            case .vocabulary: return L("词库", "Vocabulary")
            case .history:    return L("历史", "History")
            case .engines:    return L("引擎", "Engines")
            case .plugins:    return L("插件", "Plugins")
            }
        }

        var icon: String {
            switch self {
            case .home:       return "house"
            case .dictation:  return "mic"
            case .vocabulary: return "book.closed"
            case .history:    return "clock.arrow.circlepath"
            case .engines:    return "cpu"
            case .plugins:    return "puzzlepiece.extension"
            }
        }

        var defaultTab: SettingsTab {
            switch self {
            case .home:       return .general
            case .dictation:  return .preferences
            case .vocabulary: return .vocabulary
            case .history:    return .history
            case .engines:    return .modes
            case .plugins:    return .plugins
            }
        }

        func contains(_ tab: SettingsTab) -> Bool {
            switch self {
            case .home:       return tab == .general
            case .dictation:  return tab == .preferences || tab == .appearance
            case .vocabulary: return tab == .vocabulary
            case .history:    return tab == .history || tab == .askAnything
            case .engines:    return tab == .modes || tab == .models
            case .plugins:    return tab == .plugins
            }
        }
    }

    private var activeModule: PrimaryModule? {
        PrimaryModule.allCases.first { $0.contains(selectedTab) }
    }

    private var isOverflowTabActive: Bool {
        activeModule == nil
    }

    private var topToolbarChrome: some View {
        // Unified single-row 52pt toolbar: traffic lights on the left, 5 crisp
        // horizontal module pills in the center, version & overflow menu on the right.
        ZStack {
            HStack(spacing: 6) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 21, height: 21)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.24, green: 0.56, blue: 1.0), Color(red: 0.09, green: 0.29, blue: 0.86)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                Text("Type4U")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(TF.settingsText)
                Spacer()
            }
            .padding(.leading, 82)

            HStack(spacing: 4) {
                ForEach(PrimaryModule.allCases) { module in
                    moduleToolbarButton(module)
                }
            }

            HStack(spacing: 8) {
                Spacer()
                #if HAS_CLOUD_SUBSCRIPTION
                EditionSwitchLink()
                #endif
                Text(AppBuildInfo.current.compactLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(TF.settingsTextTertiary)
                overflowMenuButton
            }
            .padding(.trailing, 16)
        }
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .background(TF.settingsWindowBackground)
    }

    private var overflowMenuButton: some View {
        Menu {
            Button {
                requestNavigation(to: .mobile)
            } label: {
                Label(L("手机版同步", "Mobile App & Sync"), systemImage: "iphone")
            }
            Button {
                requestNavigation(to: .about)
            } label: {
                Label(
                    appState.hasUnseenUpdate
                        ? L("关于 Type4U（有新版本）", "About Type4U (Update Available)")
                        : L("关于 Type4U", "About Type4U"),
                    systemImage: "info.circle"
                )
            }
            #if HAS_CLOUD_SUBSCRIPTION
            if edition == .member {
                Divider()
                Button {
                    requestNavigation(to: .account)
                } label: {
                    Label(L("账户与订阅", "Account"), systemImage: "person.crop.circle")
                }
            }
            #endif
            #if TYPE4ME_DEV_BUILD
            Divider()
            Button {
                requestNavigation(to: .debug)
            } label: {
                Label(L("调试诊断", "Debug"), systemImage: "ladybug")
            }
            #endif
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isOverflowTabActive ? TF.settingsAccentBlue : TF.settingsTextSecondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: TF.radiusSM, style: .continuous)
                            .fill(isOverflowTabActive ? TF.settingsAccentBlue.opacity(0.12) : .clear)
                    )
                if appState.hasUnseenUpdate {
                    Circle()
                        .fill(TF.settingsAccentRed)
                        .frame(width: 6, height: 6)
                        .offset(x: -2, y: 2)
                }
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L("更多页面", "More pages"))
    }

    private func moduleToolbarButton(_ module: PrimaryModule) -> some View {
        let isActive = activeModule == module
        let targetTab = module.defaultTab
        let isHovered = hoveredTab == targetTab
        let showHotwordBadge = module == .vocabulary && pendingHotwordCount > 0

        return Button {
            if !isActive {
                requestNavigation(to: targetTab)
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    Image(systemName: module.icon)
                        .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? TF.settingsAccentBlue : TF.settingsTextSecondary)
                    Text(module.title)
                        .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? TF.settingsAccentBlue : TF.settingsText)
                        .lineLimit(1)
                    if showHotwordBadge {
                        Text("\(min(pendingHotwordCount, 99))")
                            .font(.system(size: 9.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(minHeight: 15)
                            .background(Capsule().fill(TF.settingsAccentBlue))
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(
                    RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                        .fill(
                            isActive
                                ? TF.settingsAccentBlue.opacity(0.12)
                                : (isHovered ? TF.settingsControl : .clear)
                        )
                )
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(SidebarNavButtonStyle())
        .accessibilityLabel(module.title)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                hoveredTab = hovering ? targetTab : nil
            }
        }
    }

    private func inlineSubtabBar(_ tabs: [(tab: SettingsTab, label: String, icon: String)]) -> some View {
        HStack {
            LiquidGlassTabPicker(
                items: tabs.map(\.tab),
                selection: selectedTab,
                onSelectionChange: { requestNavigation(to: $0) }
            ) { tab, isSelected, _ in
                let meta = tabs.first(where: { $0.tab == tab })
                HStack(spacing: 6) {
                    if let icon = meta?.icon {
                        Image(systemName: icon)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(meta?.label ?? tab.displayName)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                }
                .foregroundStyle(isSelected ? TF.settingsText : TF.settingsTextSecondary)
                .padding(.horizontal, 14)
                .frame(height: 28)
            }
            .fixedSize()
            Spacer()
        }
    }

    // MARK: - Single-Layer Content (5 Consolidated Modules + Overflow Pages)

    @ViewBuilder
    private var content: some View {
        switch selectedTab {
        case .general:
            ZStack(alignment: .bottomTrailing) {
                fixedPage {
                    HomeDashboardView(isActive: selectedTab == .general) { modeId in
                        requestNavigation(to: .modes, beforeCommit: {
                            navigationModel.pendingModeSelectionID = modeId
                        })
                    }
                }
                FloatingModelAlertCards()
                    .padding(.trailing, 28)
                    .padding(.bottom, TF.spacingXL)
            }

        case .preferences, .appearance:
            VStack(alignment: .leading, spacing: 0) {
                inlineSubtabBar([
                    (.preferences, L("录音与功能", "Recording & Features"), "mic"),
                    (.appearance, L("外观与浮条", "Appearance & Bar"), "paintbrush"),
                ])
                .frame(maxWidth: 840, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 16)
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity, alignment: .center)

                if selectedTab == .preferences {
                    tabPage(topPadding: 12) { GeneralSettingsTab(showsHeader: false) }
                } else {
                    tabPage(topPadding: 12) { AppearanceSettingsTab() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TF.settingsBg)

        case .vocabulary:
            fixedPage { VocabularyTab() }

        case .history, .askAnything:
            VStack(alignment: .leading, spacing: 0) {
                inlineSubtabBar([
                    (.history, L("听写记录", "Dictation History"), "clock.arrow.circlepath"),
                    (.askAnything, L("随便问", "Ask Anything"), "text.bubble"),
                ])
                .padding(.horizontal, 28)
                .padding(.top, 16)
                .padding(.bottom, 4)

                if selectedTab == .history {
                    fixedPage(topPadding: 10) { HistoryTab(isActive: selectedTab == .history) }
                } else {
                    fixedPage(topPadding: 10) { AskAnythingPage(isActive: selectedTab == .askAnything) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TF.settingsBg)

        case .modes, .models:
            VStack(alignment: .leading, spacing: 0) {
                #if HAS_CLOUD_SUBSCRIPTION
                if edition != .member {
                    inlineSubtabBar([
                        (.modes, L("处理模式", "Processing Modes"), "slider.horizontal.3"),
                        (.models, L("模型引擎", "ASR & LLM Engines"), "cpu"),
                    ])
                    .padding(.horizontal, 28)
                    .padding(.top, 16)
                    .padding(.bottom, 4)
                }
                #else
                inlineSubtabBar([
                    (.modes, L("处理模式", "Processing Modes"), "slider.horizontal.3"),
                    (.models, L("模型引擎", "ASR & LLM Engines"), "cpu"),
                ])
                .padding(.horizontal, 28)
                .padding(.top, 16)
                .padding(.bottom, 4)
                #endif

                if selectedTab == .models {
                    #if HAS_CLOUD_SUBSCRIPTION
                    if edition != .member {
                        fixedPage(topPadding: 10) { ModelSettingsTab(showsHeader: false, draftCoordinator: draftCoordinator) }
                    } else {
                        fixedPage(topPadding: 10) { ModesSettingsTab(showsHeader: false, draftCoordinator: draftCoordinator) }
                    }
                    #else
                    fixedPage(topPadding: 10) { ModelSettingsTab(showsHeader: false, draftCoordinator: draftCoordinator) }
                    #endif
                } else {
                    fixedPage(topPadding: 10) { ModesSettingsTab(showsHeader: false, draftCoordinator: draftCoordinator) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TF.settingsBg)

        case .plugins:
            tabPage(topPadding: 18) { PluginsSettingsTab() }
        case .mobile:
            tabPage { MobileAppPage() }
        case .about:
            tabPage { AboutTab(showsHeader: false) }
        case .debug:
            #if TYPE4ME_DEV_BUILD
            tabPage { DebugSettingsTab() }
            #else
            tabPage { GeneralSettingsTab(showsHeader: false) }
            #endif
        #if HAS_CLOUD_SUBSCRIPTION
        case .account:
            tabPage { AccountTab() }
        #endif
        }
    }

    /// Scrollable single-layer page on soft neutral canvas (`TF.settingsBg`)
    /// so crisp white cards (`TF.settingsCard`) stand out with Apple-native contrast.
    private func tabPage<V: View>(topPadding: CGFloat = 22, @ViewBuilder content: () -> V) -> some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .frame(maxWidth: 840, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, topPadding)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TF.settingsBg)
    }

    /// Fixed-height single-layer tab page (content manages its own internal scroll).
    private func fixedPage<V: View>(topPadding: CGFloat = 16, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(.horizontal, 28)
        .padding(.top, topPadding)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TF.settingsBg)
    }

    private func requestNavigation(
        to tab: SettingsTab,
        beforeCommit: (() -> Void)? = nil,
        afterCommit: (() -> Void)? = nil
    ) {
        guard tab != selectedTab else {
            beforeCommit?()
            afterCommit?()
            return
        }
        guard draftCoordinator.hasUnsavedChanges else {
            commitNavigation(to: tab, beforeCommit: beforeCommit, afterCommit: afterCommit)
            return
        }
        draftCoordinator.confirmUnsavedChanges(on: windowBox.window) { result in
            if result != .cancelled {
                commitNavigation(to: tab, beforeCommit: beforeCommit, afterCommit: afterCommit)
            }
        }
    }

    private func commitNavigation(
        to tab: SettingsTab,
        beforeCommit: (() -> Void)?,
        afterCommit: (() -> Void)?
    ) {
        beforeCommit?()
        selectedTab = tab
        if tab == .about {
            UpdateChecker.shared.markAsSeen(appState: appState)
        }
        if let afterCommit {
            DispatchQueue.main.async(execute: afterCommit)
        }
    }

    private func shouldCloseWindow() -> Bool {
        if bypassNextCloseGuard {
            bypassNextCloseGuard = false
            isContentMounted = false
            return true
        }
        guard draftCoordinator.hasUnsavedChanges else {
            isContentMounted = false
            return true
        }
        draftCoordinator.confirmUnsavedChanges(on: windowBox.window) { [weak windowBox] result in
            if result != .cancelled {
                bypassNextCloseGuard = true
                isContentMounted = false
                windowBox?.window?.performClose(nil)
            }
        }
        return false
    }
}

// MARK: - Window Chrome

/// Makes the title-bar area use the exact same solid canvas color as the page
/// and lets AppKit position the real macOS controls within the inset sidebar
/// card, preserving native hover glyphs and the tiling/full-screen menu.
private struct SettingsWindowConfigurator: NSViewRepresentable {
    let windowBox: WeakSettingsWindowBox
    let theme: SettingsTheme
    let onVisibilityChanged: @MainActor (Bool) -> Void
    let onShouldClose: @MainActor () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(
            windowBox: windowBox,
            onVisibilityChanged: onVisibilityChanged,
            onShouldClose: onShouldClose
        )
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        configureWhenAttached(view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onVisibilityChanged = onVisibilityChanged
        context.coordinator.onShouldClose = onShouldClose
        configureWhenAttached(nsView, coordinator: context.coordinator)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    private func configureWhenAttached(_ view: NSView, coordinator: Coordinator) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            coordinator.attach(to: window)
            window.isOpaque = true
            // Scope AppKit fields, title bar and attached sheets to this window.
            // nil removes the override so system changes remain live.
            window.appearance = theme.appearance
            window.backgroundColor = NSColor(TF.settingsWindowBackground)
            window.titlebarAppearsTransparent = true
            // Only the native title bar strip should move the window;
            // dragging elsewhere is reserved for in-content interactions.
            window.isMovableByWindowBackground = false
            window.contentMinSize = NSSize(width: 900, height: 600)
            if window.toolbar == nil {
                let toolbar = NSToolbar(identifier: "Type4MeSettingsToolbar")
                toolbar.showsBaselineSeparator = false
                window.toolbar = toolbar
            }
            window.toolbarStyle = .unifiedCompact
            window.titleVisibility = .hidden
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        let windowBox: WeakSettingsWindowBox
        var onVisibilityChanged: @MainActor (Bool) -> Void
        var onShouldClose: @MainActor () -> Bool
        private weak var previousDelegate: NSWindowDelegate?
        private weak var attachedWindow: NSWindow?
        private var observers: [NSObjectProtocol] = []

        init(
            windowBox: WeakSettingsWindowBox,
            onVisibilityChanged: @escaping @MainActor (Bool) -> Void,
            onShouldClose: @escaping @MainActor () -> Bool
        ) {
            self.windowBox = windowBox
            self.onVisibilityChanged = onVisibilityChanged
            self.onShouldClose = onShouldClose
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }

        func attach(to window: NSWindow) {
            windowBox.window = window
            guard attachedWindow !== window else {
                if window.delegate !== self {
                    previousDelegate = window.delegate
                    window.delegate = self
                }
                if window.isVisible { onVisibilityChanged(true) }
                return
            }
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            attachedWindow = window
            if window.delegate !== self {
                previousDelegate = window.delegate
                window.delegate = self
            }
            let center = NotificationCenter.default
            observers.append(center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onVisibilityChanged(true) }
            })
            observers.append(center.addObserver(
                forName: NSWindow.didMiniaturizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onVisibilityChanged(false) }
            })
            observers.append(center.addObserver(
                forName: NSWindow.didDeminiaturizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onVisibilityChanged(true) }
            })
            if window.isVisible { onVisibilityChanged(true) }
        }

        func detach() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            if let attachedWindow, attachedWindow.delegate === self {
                attachedWindow.delegate = previousDelegate
            }
            attachedWindow = nil
            windowBox.window = nil
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            if previousDelegate?.windowShouldClose?(sender) == false { return false }
            return onShouldClose()
        }

        func windowWillClose(_ notification: Notification) {
            onVisibilityChanged(false)
            previousDelegate?.windowWillClose?(notification)
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || previousDelegate?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if previousDelegate?.responds(to: selector) == true {
                return previousDelegate
            }
            return super.forwardingTarget(for: selector)
        }
    }

}

// MARK: - Reusable Components

struct SettingsSectionHeader: View {
    let label: String
    let title: String
    let description: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(TF.settingsText)
            Text(description)
                .font(.system(size: 13))
                .foregroundStyle(TF.settingsTextTertiary)
                .lineSpacing(2)
        }
        .padding(.bottom, TF.spacingXL)
    }
}

struct SettingsRow: View {
    let label: String
    let value: String
    var statusColor: Color? = nil

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(TF.settingsText)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(statusColor ?? TF.settingsTextSecondary)
        }
        .padding(.vertical, TF.spacingMD)
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(TF.settingsInk.opacity(0.045))
            .frame(height: 1)
    }
}

private struct SidebarNavButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.spring(response: 0.16, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

