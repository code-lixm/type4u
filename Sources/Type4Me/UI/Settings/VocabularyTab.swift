import SwiftUI
import Type4MeTransferCore
import Observation

/// Chrome-style tab shape with concave bottom corners.
///
/// The shape is split into two zones:
/// - **Body** (top portion): the visible tab, with convex rounded top corners
/// - **Feet** (bottom portion, height = footRadius): extends wider than the body,
///   connected by concave quarter-circle arcs
///
///       ╭──────────────╮
///       │   Tab Text   │
///    ╭──╯              ╰──╮
///    ╰────────────────────╯   ← flat bottom, sits on content area
///
private struct ChromeTabShape: Shape {
    var topRadius: CGFloat = 8
    var footRadius: CGFloat = 6
    var skipLeftFoot: Bool = false
    /// Extra height on left side to cover content area's top-left corner
    var leftExtraBottom: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let tr = min(topRadius, (h - footRadius) / 2)
        let fr = min(footRadius, h / 3)

        return Path { p in
            if skipLeftFoot {
                // No left foot: straight left edge, extends below to cover corner gap
                let leftBottom = h + leftExtraBottom
                p.move(to: CGPoint(x: 0, y: leftBottom))
                p.addLine(to: CGPoint(x: 0, y: tr))

                // Top-left corner (convex)
                p.addArc(
                    center: CGPoint(x: tr, y: tr),
                    radius: tr,
                    startAngle: .degrees(180),
                    endAngle: .degrees(270),
                    clockwise: false
                )
            } else {
                // Left foot with concave arc
                p.move(to: CGPoint(x: 0, y: h))
                p.addArc(
                    center: CGPoint(x: 0, y: h - fr),
                    radius: fr,
                    startAngle: .degrees(90),
                    endAngle: .degrees(0),
                    clockwise: true
                )
                p.addLine(to: CGPoint(x: fr, y: tr))

                // Top-left corner (convex)
                p.addArc(
                    center: CGPoint(x: fr + tr, y: tr),
                    radius: tr,
                    startAngle: .degrees(180),
                    endAngle: .degrees(270),
                    clockwise: false
                )
            }

            // Top edge
            let rightBodyX = w - fr - tr
            p.addLine(to: CGPoint(x: rightBodyX, y: 0))

            // Top-right corner (convex)
            p.addArc(
                center: CGPoint(x: rightBodyX, y: tr),
                radius: tr,
                startAngle: .degrees(270),
                endAngle: .degrees(0),
                clockwise: false
            )

            // Right side down to right foot
            p.addLine(to: CGPoint(x: w - fr, y: h - fr))

            // Right foot: concave arc
            p.addArc(
                center: CGPoint(x: w, y: h - fr),
                radius: fr,
                startAngle: .degrees(180),
                endAngle: .degrees(90),
                clockwise: true
            )
        }
    }
}

private struct VocabularyToolbarButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(TF.settingsTextSecondary)
                .frame(width: 34, height: 34)
            .background(
                RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                    .fill(isHovered ? TF.settingsControlHover : TF.settingsControl)
            )
            .overlay(
                RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                    .stroke(TF.settingsInk.opacity(0.06), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsTooltip(title)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
            if hovering {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }
}

private struct AddAppButtonAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>?

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct VocabularyTab: View, SettingsCardHelpers {
    var showsHeader: Bool = false

    private enum VocabularyInputFocus: Hashable {
        case hotword
        case snippetTrigger
        case snippetReplacement
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedSection: VocabularySection = .hotwords
    @State private var isSearchExpanded = false
    @State private var searchQuery = ""
    @FocusState private var isSearchFocused: Bool
    @FocusState private var focusedVocabularyInput: VocabularyInputFocus?

    // Hotwords (user file)
    @State private var hotwords: [String] = HotwordStorage.load()
    @State private var newHotword: String = ""
    @State private var showBulkHotwordsSheet = false
    @State private var bulkHotwordsText = ""
    /// Filtered and sorted hotwords, rebuilt only when the inputs change. A
    /// computed property re-filtered and re-sorted thousands of words on every
    /// body evaluation, including each keystroke in the search field.
    @State private var displayHotwords: [String] = []
    /// Tags rendered so far. The first page alone used to be every word: a
    /// few thousand chips, each with its own hover handler and buttons, were
    /// laid out on the main thread the moment the tab opened.
    @State private var hotwordVisibleCount = VocabularyTab.hotwordPageSize
    private static let hotwordPageSize = 240
    @State private var editingHotword: String?
    @State private var editingHotwordText = ""
    @State private var selectedBucket: HotwordBucket = .all
    @State private var anomalyCount: Int = 0
    @State private var memoryNormalizedWords: Set<String> = []
    @State private var autoMemoryNormalizedWords: Set<String> = []
    @State private var isSelectionMode = false
    @State private var selectedHotwords: Set<String> = []
    @State private var confirmBulkDeleteArmed = false
    @State private var showCleanupSheet = false
    @State private var cleanupPreviewWords: [String] = []

    // Snippets (user file + built-in)
    @State private var snippets: [SnippetRule] = SnippetStorage.load()
    /// Grouped, filtered and sorted rows for the snippet list.
    /// See `recomputeDisplaySnippets()` for why this is cached rather than computed.
    @State private var displaySnippets: [SnippetGroup] = []
    @State private var replacementDraft: SnippetReplacementDraft? = nil
    @State private var displayedSnippetQuery: String = ""
    @State private var activeNavigationToken: UUID? = nil
    @State private var newTrigger: String = ""
    @State private var newSnippetTriggers: [String] = []
    @State private var newValue: String = ""
    @State private var newSnippetMatch: String? = nil
    @State private var isAddAppHovered = false
    @State private var showBulkSnippetsSheet = false
    @State private var bulkSnippetsText = ""

    // App-specific scope
    @State private var registeredApps: [SnippetStorage.AppInfo] = []
    @State private var selectedAppScope: String? = nil  // nil = global
    @State private var deletingAppBundleId: String? = nil

    // Built-in example snippet
    private static let builtinExampleReplacement = "Type4U"
    private static let builtinExampleTriggers = ["typeform me", "typefrom me", "type for me", "typeform"]

    // Highlight & scroll
    @State private var highlightedGroup: String? = nil
    /// An existing rule to reveal. Resolved inside the scroll reader, the only place
    /// that can scroll.
    @State private var pendingReveal: SnippetRevealTarget? = nil
    /// The scope an in-flight reveal switched to, so its own switch is not mistaken
    /// for the user leaving the list it is revealing.
    @State private var activeRevealScope: String? = nil

    // Sort
    @State private var hotwordSort: VocabSort = .byTime
    @State private var snippetSort: VocabSort = .byTime

    private enum VocabSort {
        case byTime, byAlpha
        mutating func toggle() { self = self == .byTime ? .byAlpha : .byTime }
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                if showsHeader {
                    SettingsSectionHeader(
                        label: L("词汇", "VOCABULARY"),
                        title: L("词汇管理", "Vocabulary"),
                        description: L("热词提升识别准确率，片段替换实现语音快捷输入。", "Hotwords improve recognition accuracy. Snippets enable voice shortcuts.")
                    )
                }

                HStack(spacing: 16) {
                    vocabularySectionPicker
                    Spacer(minLength: 20)
                    vocabularySectionToolbar
                }
                .padding(.bottom, TF.spacingSM)

                Text(vocabularySectionDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(TF.settingsTextTertiary)
                    .padding(.bottom, 18)

                Group {
                    switch selectedSection {
                    case .hotwords:
                        hotwordsSection
                    case .snippets:
                        snippetsSection
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .onReceive(NotificationCenter.default.publisher(for: .navigateToVocabulary)) { note in
                let token = UUID()
                activeNavigationToken = token
                highlightedGroup = nil

                if let request = note.object as? VocabularyNavigationRequest {
                    applyNavigationRequest(request)
                    return
                }
                guard let replacement = note.object as? String else { return }
                // Quick Correction always writes to the global snippet store.
                revealSnippetGroup(replacement: replacement, scope: nil, token: token, proxy: proxy)
            }
            .onChange(of: pendingReveal) { _, target in
                guard let target else { return }
                pendingReveal = nil
                let token = UUID()
                activeNavigationToken = token
                highlightedGroup = nil
                revealSnippetGroup(
                    replacement: target.replacement,
                    scope: target.scope,
                    token: token,
                    proxy: proxy
                )
            }
        } // ScrollViewReader
        .onAppear {
            hotwords = HotwordStorage.load()
            recomputeDisplayHotwords()
            snippets = SnippetStorage.load()
            registeredApps = SnippetStorage.loadRegistry()
            seedExampleIfNeeded()
            recomputeDisplaySnippets()
            if let request = VocabularyNavigationCenter.shared.pendingRequest {
                applyNavigationRequest(request)
            }
        }
        .onChange(of: selectedSection) { _, newSection in
            if newSection != .snippets {
                activeNavigationToken = nil
                highlightedGroup = nil
            }
        }
        .onChange(of: selectedAppScope) { _, newScope in
            // A reveal that switched to a scope itself must survive its own switch.
            if newScope != activeRevealScope {
                activeNavigationToken = nil
                highlightedGroup = nil
            }
        }
        .onChange(of: searchQuery) { _, newQuery in
            if !newQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                activeNavigationToken = nil
                highlightedGroup = nil
            } else {
                recomputeDisplaySnippets()
            }
            hotwordVisibleCount = Self.hotwordPageSize
            recomputeDisplayHotwords()
        }
        .task(id: searchQuery) {
            let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return }
            do {
                try await Task.sleep(nanoseconds: 200_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            recomputeDisplaySnippets()
        }
        .onReceive(NotificationCenter.default.publisher(for: SnippetStorage.didChangeNotification)) { _ in
            if let bundleId = selectedAppScope {
                snippets = SnippetStorage.loadAppSnippets(bundleId: bundleId)
            } else {
                snippets = SnippetStorage.load()
            }
            recomputeDisplaySnippets()
        }
        .onReceive(NotificationCenter.default.publisher(for: HotwordStorage.didChangeNotification)) { _ in
            hotwords = HotwordStorage.load()
            recomputeDisplayHotwords()
        }
        .onReceive(NotificationCenter.default.publisher(for: HotwordMemoryStore.didChangeNotification)) { _ in
            recomputeDisplayHotwords()
        }
        .onChange(of: selectedBucket) { _, _ in
            selectedHotwords.removeAll()
            confirmBulkDeleteArmed = false
            recomputeDisplayHotwords()
        }
        .sheet(isPresented: $showCleanupSheet) {
            hotwordCleanupSheet
        }
        .sheet(isPresented: $showBulkHotwordsSheet) {
            bulkHotwordsSheet
                .onAppear {
                    bulkHotwordsText = hotwords.joined(separator: "\n")
                }
        }
        .sheet(isPresented: $showBulkSnippetsSheet) {
            bulkSnippetsSheet
                .onAppear {
                    bulkSnippetsText = snippetsToBulkText(snippets)
                }
        }
        .alert(
            L("移除应用", "Remove App"),
            isPresented: Binding(
                get: { deletingAppBundleId != nil },
                set: { if !$0 { deletingAppBundleId = nil } }
            )
        ) {
            Button(L("取消", "Cancel"), role: .cancel) { deletingAppBundleId = nil }
            Button(L("移除", "Remove"), role: .destructive) {
                if let id = deletingAppBundleId {
                    removeAppScope(bundleId: id)
                    deletingAppBundleId = nil
                }
            }
        } message: {
            if let id = deletingAppBundleId, let app = registeredApps.first(where: { $0.bundleId == id }) {
                Text(L("确定要移除「\(app.name)」的专属片段吗？已配置的片段将被删除。",
                        "Remove \"\(app.name)\" and its snippets? This cannot be undone."))
            }
        }
    }

    // MARK: - Primary Section Tabs

    private var vocabularySectionPicker: some View {
        LiquidGlassTabPicker(
            items: [.hotwords, .snippets],
            selection: selectedSection,
            onSelectionChange: { selectedSection = $0 }
        ) { section, isSelected, _ in
            Text(section == .hotwords ? L("ASR 热词", "ASR Hotwords") : L("片段替换", "Snippets"))
                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? TF.settingsText : TF.settingsTextSecondary)
                .padding(.horizontal, 18)
                .frame(height: 32)
        }
        .fixedSize()
    }

    private var vocabularySectionDescription: String {
        switch selectedSection {
        case .hotwords:
            return L(
                "添加热词，将被上传给识别引擎被优先识别。",
                "Added hotwords are uploaded to the ASR engine for priority recognition."
            )
        case .snippets:
            return L(
                "本地执行规则，将任何文字替换成你想要的文字。",
                "Local rules that replace any text with what you want."
            )
        }
    }

    @ViewBuilder
    private var vocabularySectionToolbar: some View {
        switch selectedSection {
        case .hotwords:
            HStack(spacing: 7) {
                vocabularySearchControl

                VocabularyToolbarButton(
                    title: hotwordSort == .byTime
                        ? L("按添加时间排序", "Sort by time added")
                        : L("按首字母排序", "Sort alphabetically"),
                    icon: hotwordSort == .byTime ? "clock.arrow.circlepath" : "textformat.abc"
                ) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        hotwordSort.toggle()
                        recomputeDisplayHotwords()
                    }
                }

                VocabularyToolbarButton(
                    title: L("批量编辑", "Bulk Edit"),
                    icon: "list.bullet.rectangle"
                ) {
                    showBulkHotwordsSheet = true
                }
            }
        case .snippets:
            HStack(spacing: 7) {
                vocabularySearchControl

                VocabularyToolbarButton(
                    title: snippetSort == .byTime
                        ? L("按添加时间排序", "Sort by time added")
                        : L("按首字母排序", "Sort alphabetically"),
                    icon: snippetSort == .byTime ? "clock.arrow.circlepath" : "textformat.abc"
                ) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        snippetSort.toggle()
                        recomputeDisplaySnippets()
                    }
                }

                VocabularyToolbarButton(
                    title: L("批量编辑", "Bulk Edit"),
                    icon: "list.bullet.rectangle"
                ) {
                    showBulkSnippetsSheet = true
                }
            }
        }
    }

    private var vocabularySearchControl: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(TF.settingsTextSecondary)

            if isSearchExpanded {
                TextField(L("搜索词汇", "Search vocabulary"), text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($isSearchFocused)
                    .transition(.opacity)

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        searchQuery = ""
                        isSearchExpanded = false
                    }
                    isSearchFocused = false
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.tfIcon(.chipRemove))
            }
        }
        .padding(.horizontal, isSearchExpanded ? 10 : 0)
        .frame(width: isSearchExpanded ? 190 : 34, height: 34)
        .background(
            RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                .fill(TF.settingsControl)
        )
        .overlay(
            RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                .stroke(TF.settingsInk.opacity(0.06), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous))
        .settingsTooltip(L("搜索", "Search"), isEnabled: !isSearchExpanded)
        .onTapGesture {
            guard !isSearchExpanded else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                isSearchExpanded = true
            }
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isSearchExpanded)
    }

    private var hotwordAddControl: some View {
        HStack(spacing: 10) {
            TextField(L("输入新的热词", "Enter a new hotword"), text: $newHotword)
                .focused($focusedVocabularyInput, equals: .hotword)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, TF.spacingMD)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(
                    RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                        .fill(TF.settingsControl)
                )
                .onSubmit { addHotword() }

            Button(action: addHotword) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TF.settingsOnStrong)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                        .fill(newHotword.trimmingCharacters(in: .whitespaces).isEmpty
                              ? TF.settingsTextTertiary
                              : TF.settingsText)
                    )
            }
            .buttonStyle(.plain)
            .disabled(newHotword.trimmingCharacters(in: .whitespaces).isEmpty)
            .settingsTooltip(L("添加新热词", "Add new hotword"))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: TF.radiusXL, style: .continuous)
                .fill(TF.settingsCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: TF.radiusXL, style: .continuous)
                .stroke(TF.settingsBorder, lineWidth: 1)
        )
    }

    /// Cloud hotword table controls for the current recognition provider, when
    /// that provider has a public table API (see `HotwordTableRegistry`).
    @ViewBuilder
    private var dynamicHotwordTableSection: some View {
        let provider = KeychainService.selectedASRProvider
        if let tableProvider = HotwordTableRegistry.current(for: provider) {
            HotwordTableSection(
                provider: tableProvider,
                hotwords: hotwords,
                tableID: Binding(
                    get: { provider == .volcano ? VolcanoHotwordTableProvider.legacyTableID() : HotwordTableStore.tableID(for: provider) },
                    set: { newID in
                        if provider == .volcano {
                            VolcanoHotwordTableProvider.setLegacyTableID(newID)
                        } else {
                            HotwordTableStore.setTableID(newID, for: provider)
                        }
                    }
                )
            )
        }
    }
    private static let hotwordGridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 185, maximum: 280), spacing: 8),
    ]

    private var hotwordsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            hotwordAddControl
                .zIndex(3)

            VolcHotwordLimitNotice(hotwords: hotwords)

            HotwordMemorySettingsCard()

            hotwordFilterAndActionBar

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    if !displayHotwords.isEmpty {
                        LazyVGrid(columns: Self.hotwordGridColumns, alignment: .leading, spacing: 8) {
                            ForEach(displayHotwords, id: \.self) { word in
                                hotwordTag(word)
                            }
                        }
                        .padding(.bottom, TF.spacingSM)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: isSearching ? "magnifyingglass" : "checkmark.seal")
                                .font(.system(size: 20))
                                .foregroundStyle(TF.settingsTextTertiary)
                            Text(isSearching
                                 ? L("没有匹配的热词", "No matching hotwords")
                                 : L("当前分类暂无词条", "No words in this filter"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(TF.settingsTextSecondary)
                            Text(isSearching
                                 ? L("尝试更换搜索关键词或切换分类。", "Try a different search term or filter.")
                                 : L("词库很干净，或切换其他分类查看全部热词。", "This bucket is empty. Switch filters to see all words."))
                                .font(.system(size: 11))
                                .foregroundStyle(TF.settingsTextTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var hotwordFilterAndActionBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(HotwordBucket.allCases) { bucket in
                        let isSelected = selectedBucket == bucket
                        Button {
                            selectedBucket = bucket
                        } label: {
                            HStack(spacing: 5) {
                                Text(bucket.displayName)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                if bucket == .all {
                                    Text("\(hotwords.count)")
                                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                        .foregroundStyle(isSelected ? TF.settingsAccentBlue : TF.settingsTextTertiary)
                                } else if bucket == .anomalies && anomalyCount > 0 {
                                    Text("\(anomalyCount)")
                                        .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                        .foregroundStyle(TF.settingsAccentAmber)
                                }
                            }
                            .foregroundStyle(isSelected ? TF.settingsAccentBlue : TF.settingsTextSecondary)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(
                                Capsule().fill(
                                    isSelected
                                        ? TF.settingsAccentBlue.opacity(0.12)
                                        : TF.settingsCard
                                )
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isSelected ? TF.settingsAccentBlue.opacity(0.28) : TF.settingsBorder,
                                    lineWidth: 0.75
                                )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 6)

            if anomalyCount > 0 && !isSelectionMode {
                Button {
                    cleanupPreviewWords = HotwordHealthAnalyzer.partitionAnomalies(in: hotwords).anomalies
                    showCleanupSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(L("清理 \(anomalyCount) 条异常词", "Clean \(anomalyCount)"))
                    }
                }
                .buttonStyle(.tf(.secondary, size: .small))
            }

            if isSelectionMode {
                if !selectedHotwords.isEmpty {
                    Button(confirmBulkDeleteArmed
                           ? L("再次点击删除 \(selectedHotwords.count) 项", "Click again to delete \(selectedHotwords.count)")
                           : L("删除已选 (\(selectedHotwords.count))", "Delete (\(selectedHotwords.count))")) {
                        if confirmBulkDeleteArmed {
                            removeSelectedHotwords()
                        } else {
                            confirmBulkDeleteArmed = true
                        }
                    }
                    .buttonStyle(.tf(confirmBulkDeleteArmed ? .destructive : .secondary, size: .small))
                }
                Button(L("完成", "Done")) {
                    isSelectionMode = false
                    selectedHotwords.removeAll()
                    confirmBulkDeleteArmed = false
                }
                .buttonStyle(.tf(.ghost, size: .small))
            } else {
                Button(L("批量管理", "Select")) {
                    isSelectionMode = true
                    selectedHotwords.removeAll()
                    confirmBulkDeleteArmed = false
                }
                .buttonStyle(.tf(.ghost, size: .small))
            }
        }
    }

    private var hotwordCleanupSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("词库体检与异常词清理", "Hotword Cleanup"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(TF.settingsText)
                Spacer()
                TFCloseButton(action: { showCleanupSheet = false })
            }

            Text(L(
                "检测到 \(cleanupPreviewWords.count) 条带括号释义、标点符号、过长或单字的噪音词。清理后既能减少热词权重稀释，也能让词库更清爽。",
                "Found \(cleanupPreviewWords.count) noisy entries (parenthetical glosses, punctuation, single characters, or overly long phrases). Removing them sharpens ASR hotword boosting."
            ))
            .font(.system(size: 12))
            .foregroundStyle(TF.settingsTextSecondary)
            .fixedSize(horizontal: false, vertical: true)

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(cleanupPreviewWords.prefix(120), id: \.self) { word in
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.circle")
                                .font(.system(size: 11))
                                .foregroundStyle(TF.settingsAccentAmber)
                            Text(word)
                                .font(.system(size: 12))
                                .foregroundStyle(TF.settingsText)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: TF.radiusSM, style: .continuous)
                                .fill(TF.settingsCard)
                        )
                    }
                    if cleanupPreviewWords.count > 120 {
                        Text(L("还有 \(cleanupPreviewWords.count - 120) 条未展开…", "And \(cleanupPreviewWords.count - 120) more…"))
                            .font(.system(size: 11))
                            .foregroundStyle(TF.settingsTextTertiary)
                            .padding(.top, 4)
                    }
                }
            }
            .frame(maxHeight: 260)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                    .fill(TF.settingsBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                    .strokeBorder(TF.settingsBorder, lineWidth: 0.75)
            )

            HStack {
                Text(L("保留其余 \(max(0, hotwords.count - cleanupPreviewWords.count)) 条有效热词",
                       "Keeps the remaining \(max(0, hotwords.count - cleanupPreviewWords.count)) valid hotwords"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TF.settingsTextTertiary)
                Spacer()
                Button(L("取消", "Cancel")) { showCleanupSheet = false }
                    .buttonStyle(.tf(.secondary, size: .small))
                Button(L("确认清理 \(cleanupPreviewWords.count) 条", "Remove \(cleanupPreviewWords.count) Entries")) {
                    applyAnomalyCleanup()
                    showCleanupSheet = false
                }
                .buttonStyle(.tf(.destructive, size: .small))
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(TF.settingsWindowBackground)
    }

    private var snippetsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            appScopeBar()
                .zIndex(4)

            newSnippetEditor
                .zIndex(3)

            ScrollView(.vertical, showsIndicators: true) {
                // Lazy on purpose: a plain VStack materialised every group up
                // front, and each row carries a horizontal ScrollView plus a
                // TextField, so a few hundred groups meant a few hundred
                // NSScrollViews and NSTextFields built on the main thread the
                // moment the tab was selected.
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(displaySnippets) { group in
                        SnippetGroupRow(
                            group: group,
                            isExample: group.replacement == Self.builtinExampleReplacement,
                            replacementDraft: replacementDraft?.replacement == group.replacement ? replacementDraft : nil,
                            isHighlighted: highlightedGroup == group.replacement,
                            onStartEdit: { replacementDraft = SnippetReplacementDraft(replacement: group.replacement) },
                            onCommitEdit: { commitGroupEdit(oldReplacement: group.replacement, newText: $0) },
                            onCancelEdit: { replacementDraft = nil },
                            onDeleteGroup: { removeGroup(replacement: group.replacement) },
                            onRemoveTrigger: { removeTrigger(trigger: $0, replacement: group.replacement) },
                            onAddTrigger: { addTrigger($0, to: group.replacement) }
                        )
                        .equatable()
                        .id("snippet-\(group.id)")
                    }

                    if displaySnippets.isEmpty {
                        snippetEmptyState
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, TF.spacingXS)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var newSnippetEditor: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                TextField(L("替换内容", "Replacement text"), text: $newValue)
                    .focused($focusedVocabularyInput, equals: .snippetReplacement)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, TF.spacingMD)
                    .frame(width: 240, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                            .fill(TF.settingsControl)
                    )

                Image(systemName: "arrow.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TF.settingsTextTertiary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(newSnippetTriggers, id: \.self) { trigger in
                            draftTriggerTag(trigger)
                        }

                        TextField(
                            L(
                                "输入触发词，回车可继续添加",
                                "Trigger · Return to add more"
                            ),
                            text: $newTrigger
                        )
                        .focused($focusedVocabularyInput, equals: .snippetTrigger)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .frame(minWidth: 130, idealWidth: 170)
                        .onSubmit { stageNewSnippetTrigger() }
                    }
                    .padding(.horizontal, TF.spacingMD)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(
                    RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                        .fill(TF.settingsControl)
                )

                Button(action: addSnippet) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(TF.settingsOnStrong)
                        .frame(width: 38, height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                                .fill(canAddSnippet ? TF.settingsText : TF.settingsTextTertiary)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canAddSnippet)
                .settingsTooltip(L("添加片段替换", "Add snippet"))
            }
            snippetMatchPicker
            dynamicMacroInsertStrip
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: TF.radiusXL, style: .continuous)
                .fill(TF.settingsCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: TF.radiusXL, style: .continuous)
                .stroke(TF.settingsBorder, lineWidth: 1)
        )
    }

    private var canAddSnippet: Bool {
        (!newSnippetTriggers.isEmpty || !newTrigger.trimmingCharacters(in: .whitespaces).isEmpty)
            && !newValue.trimmingCharacters(in: .whitespaces).isEmpty
    }
    /// Picks whether the trigger matches literally or by pinyin, and how strict.
    private var snippetMatchPicker: some View {
        let options: [(value: String, label: String)] = [
            ("", L("字面匹配", "Literal")),
            (Pinyin.Options(precision: .tone, wholeWord: true).spec, L("拼音 · 同音同调", "Pinyin · same sound and tone")),
            (Pinyin.Options(precision: .sound, wholeWord: true).spec, L("拼音 · 同音不限调", "Pinyin · same sound")),
            (Pinyin.Options(precision: .near, wholeWord: true).spec, L("拼音 · 近音（模糊）", "Pinyin · near homophone")),
            (Pinyin.Options(precision: .initial, wholeWord: true).spec, L("拼音 · 仅声母", "Pinyin · initial")),
            (Pinyin.Options(precision: .final, wholeWord: true).spec, L("拼音 · 仅韵母", "Pinyin · final")),
        ]
        return HStack(spacing: 10) {
            Text(L("匹配方式", "Match"))
                .font(.system(size: 11))
                .foregroundStyle(TF.settingsTextSecondary)
            settingsDropdown(selection: Binding(
                get: { newSnippetMatch ?? "" },
                set: { newSnippetMatch = $0.isEmpty ? nil : $0 }
            ), options: options, icon: "textformat")
            .frame(width: 220)
            if let spec = newSnippetMatch, let options = Pinyin.Options(spec: spec) {
                Text(options.wholeWord
                     ? L("整词替换；可输入拼音，如 yi xiao", "Whole word; pinyin input like yi xiao works")
                     : L("任意位置", "Anywhere"))
                    .font(.system(size: 10))
                    .foregroundStyle(TF.settingsTextTertiary)
            }
            Spacer()
        }
    }

    private func draftTriggerTag(_ trigger: String) -> some View {
        HStack(spacing: 5) {
            Text(trigger)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(TF.settingsTextSecondary)
            Button {
                newSnippetTriggers.removeAll { $0 == trigger }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.tfIcon(.chipRemove))
        }
        .padding(.leading, 9)
        .padding(.trailing, TF.spacingSM)
        .frame(height: 26)
        .background(Capsule().fill(TF.settingsCard.opacity(0.86)))
        .overlay(Capsule().stroke(TF.settingsInk.opacity(0.05), lineWidth: 1))
    }

    private var snippetEmptyState: some View {
        let isSearchingSnippets = !displayedSnippetQuery.isEmpty
        return VStack(spacing: 8) {
            Image(systemName: isSearchingSnippets ? "magnifyingglass" : "text.badge.plus")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(TF.settingsTextTertiary)
            Text(isSearchingSnippets
                 ? L("没有匹配的片段", "No matching snippets")
                 : L("还没有片段替换规则", "No snippet rules yet"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TF.settingsTextSecondary)
            Text(isSearchingSnippets
                 ? L("尝试更换搜索关键词。", "Try a different search term.")
                 : L("添加触发词，让常用内容一说即用。", "Add a trigger phrase to insert frequently used text instantly."))
                .font(.system(size: 11))
                .foregroundStyle(TF.settingsTextTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .background(
            RoundedRectangle(cornerRadius: TF.radiusXL, style: .continuous)
                .fill(TF.settingsInk.opacity(0.018))
        )
        .overlay(
            RoundedRectangle(cornerRadius: TF.radiusXL, style: .continuous)
                .stroke(TF.settingsBorder, lineWidth: 1)
        )
    }

    // MARK: - Hotword Tag

    private var dynamicMacroInsertStrip: some View {
        HStack(spacing: 6) {
            Text(L("动态变量", "Macros"))
                .font(.system(size: 11))
                .foregroundStyle(TF.settingsTextTertiary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(DynamicSnippetMacroExpander.availableMacros) { macro in
                        Button {
                            newValue += macro.token
                            focusedVocabularyInput = .snippetReplacement
                        } label: {
                            HStack(spacing: 3) {
                                Text(macro.token)
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                Text(macro.label)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(TF.settingsTextTertiary)
                            }
                            .foregroundStyle(TF.settingsAccentBlue)
                            .padding(.horizontal, 7)
                            .frame(height: 22)
                            .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.09)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func hotwordTag(_ word: String) -> some View {
        let normalized = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isAutoOrigin = autoMemoryNormalizedWords.contains(normalized)
        return HotwordTagView(
            word: word,
            isEditing: editingHotword == word,
            isSelectionMode: isSelectionMode,
            isSelected: selectedHotwords.contains(word),
            isAutoOrigin: isAutoOrigin,
            isFromMemory: memoryNormalizedWords.contains(normalized),
            isAnomaly: HotwordHealthAnalyzer.isAnomaly(word),
            editingText: $editingHotwordText,
            onToggleSelect: {
                confirmBulkDeleteArmed = false
                if selectedHotwords.contains(word) {
                    selectedHotwords.remove(word)
                } else {
                    selectedHotwords.insert(word)
                }
            },
            onStartEdit: { startHotwordEdit(word) },
            onCommitEdit: { commitHotwordEdit(original: word) },
            onCancelEdit: { cancelHotwordEdit() },
            onConvertToSnippet: { convertHotwordToSnippet(word) },
            onDelete: { removeHotword(word) }
        )
    }

    // MARK: - Snippet List Data

    private func recomputeDisplayHotwords() {
        let activeMemory = HotwordMemoryStore.shared.activePromotedEntries()
        let memoryWords = Set(
            activeMemory
                .map { $0.word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        )
        let autoWords = Set(
            activeMemory
                .filter { $0.origin == .auto }
                .map { $0.word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        )
        memoryNormalizedWords = memoryWords
        autoMemoryNormalizedWords = autoWords

        // Include auto-promoted memory words alongside manual hotwords so users can
        // spot Auto vs Manual badges and replace or delete any auto-promoted term in place.
        var combined = hotwords
        var seen = Set(hotwords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        for entry in activeMemory {
            let norm = entry.word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !norm.isEmpty && seen.insert(norm).inserted {
                combined.append(entry.word)
            }
        }

        anomalyCount = combined.reduce(into: 0) { count, word in
            if HotwordHealthAnalyzer.isAnomaly(word) { count += 1 }
        }
        let filtered = combined.filter { word in
            HotwordHealthAnalyzer.matches(
                word: word,
                bucket: selectedBucket,
                memoryNormalizedWords: memoryWords
            ) && matchesSearch(word)
        }
        switch hotwordSort {
        case .byTime: displayHotwords = filtered
        case .byAlpha: displayHotwords = filtered.sorted { $0.localizedAlphabeticalCompare($1) == .orderedAscending }
        }
    }

    private var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func matchesSearch(_ value: String) -> Bool {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return matches(value, query)
    }

    private func matches(_ value: String, _ query: String) -> Bool {
        value.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Rebuilds `displaySnippets` from the current entries, search query and sort.
    ///
    /// This used to be a computed property. Grouping is O(entries) and the store
    /// can hold several hundred groups, so every hover and every keystroke
    /// re-grouped the whole list before rendering it. Callers now drive the
    /// recompute explicitly, from the few places that actually change the inputs.
    private func recomputeDisplaySnippets() {
        var order: [String] = []
        var dict: [String: [String]] = [:]
        order.reserveCapacity(snippets.count)
        var matchDict: [String: String?] = [:]
        for entry in snippets {
            if dict[entry.value] == nil { order.append(entry.value) }
            dict[entry.value, default: []].append(entry.trigger)
            if matchDict[entry.value] == nil { matchDict[entry.value] = entry.match }
        }
        if let draft = replacementDraft, dict[draft.replacement] == nil {
            replacementDraft = nil
        }
        var groups = order.map { SnippetGroup(replacement: $0, triggers: dict[$0]!, match: matchDict[$0] ?? nil) }

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            groups = groups.filter { group in
                matches(group.replacement, query) || group.triggers.contains { matches($0, query) }
            }
        }

        if snippetSort == .byAlpha {
            groups.sort { $0.replacement.localizedAlphabeticalCompare($1.replacement) == .orderedAscending }
        }

        displaySnippets = groups
        displayedSnippetQuery = query
    }


    // MARK: - App Scope Bar

    private func appScopeBar() -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                LiquidGlassTabPicker(
                    items: appScopeBundleIDs,
                    selection: selectedAppScope,
                    onSelectionChange: switchScope(to:)
                ) { bundleId, isSelected, _ in
                    let app = bundleId.flatMap { id in
                        registeredApps.first(where: { $0.bundleId == id })
                    }
                    HStack(spacing: 6) {
                        if bundleId == nil {
                            Image(systemName: "globe")
                                .font(.system(size: 11, weight: .medium))
                        } else if let bundleId, let icon = appIcon(for: bundleId) {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 14, height: 14)
                        }
                        Text(app?.name ?? L("全局生效", "Global"))
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? TF.settingsText : TF.settingsTextSecondary)
                    .padding(.horizontal, TF.spacingLG)
                    .frame(height: 30)
                    .contextMenu {
                        if let bundleId {
                            Button(role: .destructive) {
                                removeAppScope(bundleId: bundleId)
                            } label: {
                                Label(L("移除", "Remove"), systemImage: "trash")
                            }
                        }
                    }
                }

                Button { pickApp() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TF.settingsTextSecondary)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle().fill(
                                isAddAppHovered
                                    ? TF.settingsControlHover
                                    : TF.settingsControl
                            )
                        )
                        .overlay(Circle().stroke(TF.settingsInk.opacity(0.06), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .anchorPreference(key: AddAppButtonAnchorKey.self, value: .bounds) { $0 }
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.08)) {
                        isAddAppHovered = hovering
                    }
                    if hovering {
                        NSCursor.pointingHand.set()
                    } else {
                        NSCursor.arrow.set()
                    }
                }
            }
        }
        .overlayPreferenceValue(AddAppButtonAnchorKey.self) { anchor in
            GeometryReader { proxy in
                if let anchor, isAddAppHovered {
                    let buttonFrame = proxy[anchor]
                    SettingsTooltipBubble(text: L("添加应用范围", "Add app scope"))
                        .position(
                            x: buttonFrame.midX,
                            y: buttonFrame.maxY + 20
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                }
            }
        }
    }

    private var appScopeBundleIDs: [String?] {
        [nil] + registeredApps.map { Optional($0.bundleId) }
    }

    private func appIcon(for bundleId: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 14, height: 14)
        return icon
    }

    private func switchScope(to bundleId: String?) {
        if selectedAppScope != bundleId {
            replacementDraft = nil
        }
        selectedAppScope = bundleId
        if let bundleId = bundleId {
            snippets = SnippetStorage.loadAppSnippets(bundleId: bundleId)
        } else {
            snippets = SnippetStorage.load()
        }
        recomputeDisplaySnippets()
    }

    private func pickApp() {
        let panel = NSOpenPanel()
        panel.title = L("选择应用", "Select Application")
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        // Use begin() instead of runModal() to avoid first-click focus issues in SwiftUI
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            guard let bundle = Bundle(url: url),
                  let bundleId = bundle.bundleIdentifier else { return }

            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent

            let app = SnippetStorage.AppInfo(bundleId: bundleId, name: name)
            guard !self.registeredApps.contains(app) else {
                self.switchScope(to: bundleId)
                return
            }
            SnippetStorage.addApp(app)
            self.registeredApps = SnippetStorage.loadRegistry()
            self.switchScope(to: bundleId)
        }
    }

    private func removeAppScope(bundleId: String) {
        SnippetStorage.removeApp(bundleId: bundleId)
        registeredApps = SnippetStorage.loadRegistry()
        if selectedAppScope == bundleId {
            switchScope(to: nil)
        }
    }

    private func saveCurrentSnippets() {
        if let bundleId = selectedAppScope {
            SnippetStorage.saveAppSnippets(snippets, bundleId: bundleId)
        } else {
            SnippetStorage.save(snippets)
        }
        recomputeDisplaySnippets()
    }

    // MARK: - Example Seeding

    private static let seededKey = "tf_snippetExampleSeeded"

    private func seedExampleIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.seededKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.seededKey)
        guard snippets.isEmpty else { return }
        for trigger in Self.builtinExampleTriggers {
            snippets.append(SnippetRule(trigger: trigger, replacement: Self.builtinExampleReplacement))
        }
        SnippetStorage.save(snippets)
    }

    // MARK: - Group Actions

    private func commitGroupEdit(oldReplacement: String, newText: String) {
        let newReplacement = newText.trimmingCharacters(in: .whitespaces)
        guard !newReplacement.isEmpty, newReplacement != oldReplacement else {
            replacementDraft = nil
            return
        }
        for i in snippets.indices {
            if snippets[i].value == oldReplacement {
                snippets[i] = SnippetRule(trigger: snippets[i].trigger, replacement: newReplacement, match: snippets[i].match)
            }
        }
        saveCurrentSnippets()
        replacementDraft = nil
    }

    private func removeGroup(replacement: String) {
        snippets.removeAll { $0.value == replacement }
        saveCurrentSnippets()
    }

    private func removeTrigger(trigger: String, replacement: String) {
        if let idx = snippets.firstIndex(where: { $0.trigger == trigger && $0.value == replacement }) {
            snippets.remove(at: idx)
            saveCurrentSnippets()
        }
    }

    private func addTrigger(_ rawTrigger: String, to replacement: String) {
        let trigger = rawTrigger.trimmingCharacters(in: .whitespaces)
        guard !trigger.isEmpty else { return }
        guard !snippets.contains(where: { $0.trigger.lowercased() == trigger.lowercased() }) else { return }
        snippets.append(SnippetRule(trigger: trigger, replacement: replacement))
        saveCurrentSnippets()
    }

    /// Clears view-only filters, switches to the rule's scope, then scrolls to and
    /// briefly highlights its group. Shared by Quick Correction, which has just added
    /// a global rule, and by requests to open a rule that already exists — which may
    /// live in an app's scope, and previously landed on a prefilled new-rule form.
    private func revealSnippetGroup(
        replacement: String,
        scope: String?,
        token: UUID,
        proxy: ScrollViewProxy
    ) {
        searchQuery = ""
        activeRevealScope = scope
        switchScope(to: scope)
        withAnimation(.easeInOut(duration: 0.18)) {
            selectedSection = .snippets
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard activeNavigationToken == token else { return }
            guard selectedSection == .snippets,
                  selectedAppScope == scope,
                  displaySnippets.contains(where: { $0.replacement == replacement })
            else { return }

            if reduceMotion {
                proxy.scrollTo("snippet-\(replacement)", anchor: .center)
                highlightedGroup = replacement
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    if highlightedGroup == replacement {
                        highlightedGroup = nil
                    }
                }
            } else {
                withAnimation(.easeInOut(duration: 0.4), completionCriteria: .removed) {
                    proxy.scrollTo("snippet-\(replacement)", anchor: .center)
                } completion: {
                    guard activeNavigationToken == token else { return }
                    guard selectedSection == .snippets,
                          selectedAppScope == scope,
                          displaySnippets.contains(where: { $0.replacement == replacement })
                    else { return }
                    proxy.scrollTo("snippet-\(replacement)", anchor: .center)
                }
                withAnimation(.easeIn(duration: 0.3).delay(0.2)) {
                    highlightedGroup = replacement
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    if highlightedGroup == replacement {
                        withAnimation(.easeOut(duration: 0.8)) {
                            highlightedGroup = nil
                        }
                    }
                }
            }
        }
    }

    // MARK: - Actions

    private func applyNavigationRequest(_ request: VocabularyNavigationRequest) {
        if request.revealExisting, request.section == .snippets, let replacement = request.replacement {
            isSearchExpanded = false
            VocabularyNavigationCenter.shared.consume(request)
            pendingReveal = SnippetRevealTarget(replacement: replacement, scope: request.scopeBundleId)
            return
        }
        searchQuery = ""
        isSearchExpanded = false
        switchScope(to: nil)
        selectedSection = request.section

        switch request.section {
        case .hotwords:
            if let word = request.word { newHotword = word }
        case .snippets:
            newSnippetTriggers = []
            newTrigger = request.trigger ?? ""
            newValue = request.replacement ?? ""
        }

        VocabularyNavigationCenter.shared.consume(request)
        DispatchQueue.main.async {
            switch request.focus {
            case .hotword: focusedVocabularyInput = .hotword
            case .snippetTrigger: focusedVocabularyInput = .snippetTrigger
            case .snippetReplacement: focusedVocabularyInput = .snippetReplacement
            case nil: focusedVocabularyInput = nil
            }
        }
    }
    /// Edits debounce into a background upload to the table that is selected for
    /// the current provider; a provider without a selected table is left alone.
    private func scheduleCloudHotwordSync() {
        HotwordTableAutoSync.syncAfterEdit()
    }
    private func addHotword() {
        let word = newHotword.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty, !hotwords.contains(word) else {
            newHotword = ""
            return
        }
        hotwords.append(word)
        HotwordStorage.save(hotwords)
        recomputeDisplayHotwords()
        scheduleCloudHotwordSync()
        newHotword = ""
    }

    private func removeHotword(_ word: String) {
        hotwords.removeAll { $0 == word }
        HotwordStorage.save(hotwords)
        HotwordMemoryStore.shared.dismissAcrossScopes(word: word)
        recomputeDisplayHotwords()
        scheduleCloudHotwordSync()
        if editingHotword == word {
            cancelHotwordEdit()
        }
    }

    private func removeSelectedHotwords() {
        guard !selectedHotwords.isEmpty else { return }
        let toRemove = selectedHotwords
        hotwords.removeAll { toRemove.contains($0) }
        HotwordStorage.save(hotwords)
        for word in toRemove {
            HotwordMemoryStore.shared.dismissAcrossScopes(word: word)
        }
        selectedHotwords.removeAll()
        confirmBulkDeleteArmed = false
        isSelectionMode = false
        recomputeDisplayHotwords()
        scheduleCloudHotwordSync()
    }

    private func applyAnomalyCleanup() {
        let partitioned = HotwordHealthAnalyzer.partitionAnomalies(in: hotwords)
        let memoryAnomalies = HotwordMemoryStore.shared.activePromotedEntries()
            .map(\.word)
            .filter { HotwordHealthAnalyzer.isAnomaly($0) }
        guard !partitioned.anomalies.isEmpty || !memoryAnomalies.isEmpty else { return }
        if !partitioned.anomalies.isEmpty {
            hotwords = partitioned.clean
            HotwordStorage.save(hotwords)
        }
        for word in Set(partitioned.anomalies + memoryAnomalies) {
            HotwordMemoryStore.shared.dismissAcrossScopes(word: word)
        }
        if selectedBucket == .anomalies {
            selectedBucket = .all
        }
        recomputeDisplayHotwords()
        scheduleCloudHotwordSync()
    }

    private func convertHotwordToSnippet(_ word: String) {
        newValue = word
        newTrigger = ""
        newSnippetTriggers = []
        newSnippetMatch = Pinyin.Options(precision: .near, wholeWord: true).spec
        selectedSection = .snippets
        DispatchQueue.main.async {
            focusedVocabularyInput = .snippetTrigger
        }
    }

    private func startHotwordEdit(_ word: String) {
        editingHotword = word
        editingHotwordText = word
    }

    private func cancelHotwordEdit() {
        editingHotword = nil
        editingHotwordText = ""
    }

    private func commitHotwordEdit(original: String) {
        let updated = editingHotwordText.trimmingCharacters(in: .whitespaces)
        guard !updated.isEmpty else {
            cancelHotwordEdit()
            return
        }
        guard !hotwords.contains(where: {
            $0 != original && $0.localizedCaseInsensitiveCompare(updated) == .orderedSame
        }) else {
            return
        }
        if let index = hotwords.firstIndex(of: original) {
            hotwords[index] = updated
        } else {
            // Secondary replacement of an auto-promoted memory word promotes it to manual hotwords.
            hotwords.append(updated)
        }
        HotwordMemoryStore.shared.replaceAcrossScopes(originalWord: original, with: updated)
        HotwordStorage.save(hotwords)
        recomputeDisplayHotwords()
        scheduleCloudHotwordSync()
        cancelHotwordEdit()
    }

    private func addSnippet() {
        let value = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }

        let candidates = newSnippetTriggers + parsedNewSnippetTriggers(from: newTrigger)
        var accepted: [String] = []
        for trigger in candidates {
            let isDuplicate = accepted.contains {
                $0.localizedCaseInsensitiveCompare(trigger) == .orderedSame
            } || snippets.contains {
                $0.trigger.localizedCaseInsensitiveCompare(trigger) == .orderedSame
            }
            if !isDuplicate {
                accepted.append(trigger)
            }
        }
        guard !accepted.isEmpty else { return }

        // A pinyin match only applies to triggers that parse as Chinese or pinyin.
        let match = newSnippetMatch.flatMap { spec -> String? in
            accepted.allSatisfy { Pinyin.triggerSyllables($0) != nil } ? spec : nil
        }
        for trigger in accepted {
            snippets.append(SnippetRule(trigger: trigger, replacement: value, match: match))
        }
        saveCurrentSnippets()
        newTrigger = ""
        newSnippetTriggers = []
        newValue = ""
        newSnippetMatch = nil
    }

    private func stageNewSnippetTrigger() {
        let candidates = parsedNewSnippetTriggers(from: newTrigger)
        for trigger in candidates {
            let isDuplicate = newSnippetTriggers.contains {
                $0.localizedCaseInsensitiveCompare(trigger) == .orderedSame
            } || snippets.contains {
                $0.trigger.localizedCaseInsensitiveCompare(trigger) == .orderedSame
            }
            if !isDuplicate {
                newSnippetTriggers.append(trigger)
            }
        }
        newTrigger = ""
    }

    private func parsedNewSnippetTriggers(from input: String) -> [String] {
        input
            .components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Bulk Hotwords Sheet

    private var bulkHotwordsSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(L("批量管理热词", "Bulk Edit Hotwords"))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(TF.settingsText)
                Spacer()
                TFCloseButton { showBulkHotwordsSheet = false }
            }

            Text(L("每行一个热词，保存后将覆盖所有自定义热词。", "One hotword per line. Saving will replace all custom hotwords."))
                .font(.system(size: 12))
                .foregroundStyle(TF.settingsTextTertiary)

            TextEditor(text: $bulkHotwordsText)
                .font(.system(size: 13))
                .foregroundStyle(TF.settingsText)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                        .fill(TF.settingsControl)
                )
                .frame(minHeight: 300, maxHeight: 400)
                .overlay(
                    RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                        .stroke(TF.settingsBorder, lineWidth: 1)
                )

            HStack {
                Text(L("\(bulkHotwordsLines.count) 条热词", "\(bulkHotwordsLines.count) hotwords"))
                    .font(.system(size: 11))
                    .foregroundStyle(TF.settingsTextTertiary)
                Spacer()
            }

            HStack(spacing: 8) {
                Spacer()
                Button {
                    showBulkHotwordsSheet = false
                } label: {
                    Text(L("取消", "Cancel"))
                }
                .buttonStyle(.tf(.secondary))

                Button {
                    saveBulkHotwords()
                } label: {
                    Text(L("保存", "Save"))
                }
                .buttonStyle(.tf(.primary))
                .disabled(bulkHotwordsLines.isEmpty && hotwords.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 500)
        .background(TF.settingsWindowBackground)
    }

    private var bulkHotwordsLines: [String] {
        bulkHotwordsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func saveBulkHotwords() {
        var seen = Set<String>()
        let newWords = bulkHotwordsLines.filter { word in
            let identity = word.folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: .current
            )
            return seen.insert(identity).inserted
        }
        hotwords = newWords
        HotwordStorage.save(newWords)
        scheduleCloudHotwordSync()
        showBulkHotwordsSheet = false
    }

    // MARK: - Bulk Snippets Sheet

    private func snippetsToBulkText(_ snippets: [SnippetRule]) -> String {
        // Group by replacement value, then format: "replacement, trigger1, trigger2"
        var groups: [(value: String, triggers: [String])] = []
        var valueIndex: [String: Int] = [:]
        for snippet in snippets {
            if let idx = valueIndex[snippet.value] {
                groups[idx].triggers.append(snippet.trigger)
            } else {
                valueIndex[snippet.value] = groups.count
                groups.append((value: snippet.value, triggers: [snippet.trigger]))
            }
        }
        return groups.map { group in
            ([group.value] + group.triggers).joined(separator: ", ")
        }.joined(separator: "\n")
    }

    private func bulkTextToSnippets(_ text: String) -> [SnippetRule] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .flatMap { line -> [SnippetRule] in
                let parts = line.components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                guard parts.count >= 2 else { return [] }
                let value = parts[0]
                return parts.dropFirst().map { SnippetRule(trigger: $0, replacement: value) }
            }
    }

    private var bulkSnippetsLineCount: Int {
        bulkSnippetsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .count
    }

    private var bulkSnippetsSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(L("批量编辑片段替换", "Bulk Edit Snippets"))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(TF.settingsText)
                Spacer()
                TFCloseButton { showBulkSnippetsSheet = false }
            }

            Text(L("每行一组: 替换词, 触发词1, 触发词2, ...", "One group per line: replacement, trigger1, trigger2, ..."))
                .font(.system(size: 12))
                .foregroundStyle(TF.settingsTextTertiary)

            TextEditor(text: $bulkSnippetsText)
                .font(.system(size: 13))
                .foregroundStyle(TF.settingsText)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                        .fill(TF.settingsControl)
                )
                .frame(minHeight: 300, maxHeight: 400)
                .overlay(
                    RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                        .stroke(TF.settingsBorder, lineWidth: 1)
                )

            HStack {
                Text(L("\(bulkSnippetsLineCount) 组替换规则", "\(bulkSnippetsLineCount) replacement groups"))
                    .font(.system(size: 11))
                    .foregroundStyle(TF.settingsTextTertiary)
                Spacer()
            }

            HStack(spacing: 8) {
                Spacer()
                Button {
                    showBulkSnippetsSheet = false
                } label: {
                    Text(L("取消", "Cancel"))
                }
                .buttonStyle(.tf(.secondary))

                Button {
                    let parsed = bulkTextToSnippets(bulkSnippetsText)
                    snippets = parsed
                    saveCurrentSnippets()
                    showBulkSnippetsSheet = false
                } label: {
                    Text(L("保存", "Save"))
                }
                .buttonStyle(.tf(.primary))
            }
        }
        .padding(24)
        .frame(width: 540)
        .background(TF.settingsWindowBackground)
    }

}

@MainActor
@Observable
fileprivate final class SnippetReplacementDraft {
    let replacement: String
    var text: String

    init(replacement: String) {
        self.replacement = replacement
        self.text = replacement
    }
}

// MARK: - Snippet Group Row

private struct SnippetGroup: Identifiable, Equatable {
    var id: String { replacement }
    let replacement: String
    let triggers: [String]
    /// nil for a literal group; the pinyin spec when its triggers match by pinyin.
    let match: String?
}

/// One row of the snippet replacement list.
///
/// Hover state and the "add trigger" draft deliberately live here instead of on
/// `VocabularyTab`: while they sat on the parent, moving the mouse across a row
/// — or typing a single character into one row's trigger field — invalidated the
/// parent body and rebuilt every row in the list. The view is `Equatable` so
/// `ForEach` can skip rows whose inputs did not change.
private struct SnippetGroupRow: View, Equatable {
    let group: SnippetGroup
    let isExample: Bool
    let replacementDraft: SnippetReplacementDraft?
    let isHighlighted: Bool
    let onStartEdit: () -> Void
    let onCommitEdit: (String) -> Void
    let onCancelEdit: () -> Void
    let onDeleteGroup: () -> Void
    let onRemoveTrigger: (String) -> Void
    let onAddTrigger: (String) -> Void

    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @State private var isHovered = false
    @State private var newTriggerText = ""
    /// Whether the real "add trigger" text field has been swapped in for its
    /// placeholder. See `addTriggerControl`.
    @State private var isAddingTrigger = false
    @FocusState private var isTriggerFieldFocused: Bool
    @FocusState private var isAddTriggerButtonFocused: Bool

    private var isEditing: Bool { replacementDraft != nil }
    private func pinyinBadgeLabel(_ options: Pinyin.Options) -> String {
        switch options.precision {
        case .tone: return L("拼音·同调", "PINYIN·TONE")
        case .sound: return L("拼音·同音", "PINYIN·SOUND")
        case .initial: return L("拼音·声母", "PINYIN·I")
        case .final: return L("拼音·韵母", "PINYIN·F")
        case .near: return L("拼音·近音", "PINYIN·NEAR")
        }
    }

    /// Closures are recreated on every parent render and carry no state of their
    /// own, so only the rendered inputs take part in equality.
    static func == (lhs: SnippetGroupRow, rhs: SnippetGroupRow) -> Bool {
        lhs.group == rhs.group
            && lhs.isExample == rhs.isExample
            && lhs.replacementDraft === rhs.replacementDraft
            && lhs.isHighlighted == rhs.isHighlighted
            && lhs.language == rhs.language
    }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let draft = replacementDraft {
                    @Bindable var draft = draft
                    TextField("", text: $draft.text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TF.settingsText)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                                .fill(TF.settingsBg)
                        )
                        .onSubmit { onCommitEdit(draft.text) }
                } else {
                    HStack(spacing: 6) {
                        Text(group.replacement)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TF.settingsText)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if isExample {
                            Text(L("示例", "Example"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(TF.settingsTextTertiary)
                                .padding(.horizontal, TF.spacingSM)
                                .frame(height: 18)
                                .background(Capsule().fill(TF.settingsCardAlt))
                        }
                        if let options = group.match.flatMap({ Pinyin.Options(spec: $0) }) {
                            Text(pinyinBadgeLabel(options))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(TF.settingsAccentBlue)
                                .padding(.horizontal, TF.spacingSM)
                                .frame(height: 18)
                                .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.10)))
                                .settingsTooltip(L("按拼音匹配触发词", "Matches the trigger by pinyin"))
                        }
                    }
                }
            }
            .frame(width: 180, alignment: .leading)

            Image(systemName: "arrow.left")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(TF.settingsTextTertiary)

            triggerStrip
                .frame(maxWidth: .infinity)
                .frame(height: 28)

            if let draft = replacementDraft {
                actionButton(
                    icon: "checkmark",
                    color: TF.settingsAccentGreen,
                    tooltip: L("保存", "Save")
                ) { onCommitEdit(draft.text) }
                actionButton(
                    icon: "xmark",
                    color: TF.settingsTextTertiary,
                    tooltip: L("取消", "Cancel")
                ) { onCancelEdit() }
            } else if isHovered {
                actionButton(
                    icon: "pencil",
                    color: TF.settingsTextSecondary,
                    tooltip: L("编辑替换内容", "Edit replacement")
                ) { onStartEdit() }
                actionButton(
                    icon: "trash",
                    color: TF.settingsAccentRed,
                    tooltip: L("删除整组", "Delete group")
                ) { onDeleteGroup() }
            }
        }
        .padding(.horizontal, TF.spacingMD)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                .fill(isHighlighted
                      ? TF.settingsAccentGreen.opacity(0.10)
                      : (isHovered || isEditing
                         ? TF.settingsRowHover
                         : TF.settingsCard))
                .animation(.easeOut(duration: 0.1), value: isHovered)
        )
        .overlay(
            RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                .stroke(
                    isHighlighted
                        ? TF.settingsAccentGreen.opacity(0.32)
                        : (isHovered || isEditing ? TF.settingsInk.opacity(0.11) : TF.settingsBorder),
                    lineWidth: 1
                )
                .animation(.easeOut(duration: 0.1), value: isHovered)
        )
        .contentShape(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
    }

    /// The trigger tags plus the "add trigger" control.
    ///
    /// A resting row lays the strip out in a plain, clipped `HStack`. The
    /// horizontal `ScrollView` — an NSScrollView — is only built while the row
    /// is hovered or being edited, which is also the only time the overflowing
    /// triggers need to be reachable.
    @ViewBuilder
    private var triggerStrip: some View {
        let isActive = isHovered || isEditing || isAddingTrigger || isAddTriggerButtonFocused
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(group.triggers, id: \.self) { trigger in
                    triggerTag(trigger: trigger, showsRemove: isHovered || isEditing)
                }
                addTriggerControl
            }
        }
        .scrollDisabled(!isActive)
    }

    /// The dashed "add trigger" pill.
    ///
    /// Rendered as a keyboard-accessible button until it is actually used. A live `TextField` is
    /// an NSTextField, and one per row is the single most expensive thing in a
    /// list this long, so the real field is only built once the row is engaged.
    @ViewBuilder
    private var addTriggerControl: some View {
        if isAddingTrigger {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(TF.settingsTextTertiary)

                TextField(L("添加触发词", "Add trigger"), text: $newTriggerText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(TF.settingsTextSecondary)
                    .frame(width: 82)
                    .focused($isTriggerFieldFocused)
                    .onSubmit {
                        onAddTrigger(newTriggerText)
                        newTriggerText = ""
                    }
                    .onAppear {
                        DispatchQueue.main.async { isTriggerFieldFocused = true }
                    }
                    .onChange(of: isTriggerFieldFocused) { _, focused in
                        // Collapse back to the placeholder once the field is
                        // done with, but never discard text in progress.
                        if !focused && newTriggerText.isEmpty { isAddingTrigger = false }
                    }
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(
                Capsule()
                    .stroke(
                        TF.settingsTextTertiary.opacity(0.28),
                        style: StrokeStyle(lineWidth: 1, dash: [4])
                    )
            )
            .contentShape(Capsule())
            .onTapGesture {
                isTriggerFieldFocused = true
            }
        } else {
            Button {
                isAddingTrigger = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(TF.settingsTextTertiary)
                        .accessibilityHidden(true)

                    Text(L("添加触发词", "Add trigger"))
                        .font(.system(size: 11))
                        .foregroundStyle(TF.settingsTextTertiary)
                        .frame(width: 82, alignment: .leading)
                }
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(
                    Capsule()
                        .stroke(
                            TF.settingsTextTertiary.opacity(0.28),
                            style: StrokeStyle(lineWidth: 1, dash: [4])
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .focusable()
            .focused($isAddTriggerButtonFocused)
            .accessibilityLabel(L("添加触发词", "Add trigger"))
        }
    }

    private func actionButton(
        icon: String,
        color: Color,
        tooltip: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
        }
        .buttonStyle(.tfIcon(.control, tint: color))
        .settingsTooltip(tooltip)
    }

    private func triggerTag(trigger: String, showsRemove: Bool) -> some View {
        HStack(spacing: 6) {
            Text(trigger)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(TF.settingsTextSecondary)

            if showsRemove {
                Button {
                    onRemoveTrigger(trigger)
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.tfIcon(.chipRemove))
                .settingsTooltip(L("删除触发词", "Remove trigger"))
            }
        }
        .padding(.leading, TF.spacingMD)
        .padding(.trailing, showsRemove ? 6 : 10)
        .frame(height: 26)
        .background(Capsule().fill(TF.settingsControl))
        .overlay(Capsule().stroke(TF.settingsInk.opacity(0.045), lineWidth: 1))
    }
}

/// An existing replacement rule to scroll to, in the scope it lives in.
private struct SnippetRevealTarget: Equatable {
    let id = UUID()
    let replacement: String
    let scope: String?
}

/// One hotword chip. Its hover state lives here rather than in the page: a
/// shared flag re-rendered every chip when the pointer moved over one of them.
private struct HotwordTagView: View {
    let word: String
    let isEditing: Bool
    let isSelectionMode: Bool
    let isSelected: Bool
    let isAutoOrigin: Bool
    let isFromMemory: Bool
    let isAnomaly: Bool
    @Binding var editingText: String
    let onToggleSelect: () -> Void
    let onStartEdit: () -> Void
    let onCommitEdit: () -> Void
    let onCancelEdit: () -> Void
    let onConvertToSnippet: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            if isSelectionMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSelected ? TF.settingsAccentBlue : TF.settingsTextTertiary)
            }

            if isEditing {
                TextField("", text: $editingText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(TF.settingsText)
                    .onSubmit(onCommitEdit)

                Spacer(minLength: 4)
                actionButton(icon: "checkmark", color: TF.settingsAccentGreen, help: L("保存", "Save"), action: onCommitEdit)
                actionButton(icon: "xmark", color: TF.settingsTextTertiary, help: L("取消", "Cancel"), action: onCancelEdit)
            } else {
                Text(word)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(TF.settingsText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if isAutoOrigin {
                    Text(L("自动", "Auto"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(TF.settingsAccentBlue)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.11)))
                        .settingsTooltip(L("系统自动晋升热词（双击或点编辑可二次替换）", "Auto-promoted hotword (edit to replace)"))
                } else if isAnomaly {
                    Circle()
                        .fill(TF.settingsAccentAmber)
                        .frame(width: 5, height: 5)
                        .settingsTooltip(L("建议清理的异常词", "Suggested cleanup"))
                } else {
                    Text(L("手工", "Manual"))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(TF.settingsTextTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(TF.settingsControl))
                        .settingsTooltip(L("手工添加或已手工替换的热词", "Manually added or replaced hotword"))
                }

                Spacer(minLength: 4)

                // Fixed trailing slot: opacity-only hover prevents layout reflow storms.
                if !isSelectionMode {
                    HStack(spacing: 3) {
                        actionButton(icon: "arrow.right.square", color: TF.settingsAccentBlue, help: L("转为拼音片段", "Convert to snippet"), action: onConvertToSnippet)
                        actionButton(icon: "pencil", color: TF.settingsTextSecondary, help: L("编辑", "Edit"), action: onStartEdit)
                        actionButton(icon: "trash", color: TF.settingsAccentRed, help: L("删除", "Delete"), action: onDelete)
                    }
                    .opacity(isHovered ? 1 : 0)
                    .allowsHitTesting(isHovered)
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                .fill(isSelected ? TF.settingsAccentBlue.opacity(0.10) : TF.settingsCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                .strokeBorder(
                    isEditing || isSelected
                        ? TF.settingsAccentBlue.opacity(0.45)
                        : (isHovered ? TF.settingsInk.opacity(0.14) : TF.settingsBorder),
                    lineWidth: 0.75
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous))
        .onTapGesture {
            if isSelectionMode {
                onToggleSelect()
            }
        }
        .onTapGesture(count: 2) {
            if !isSelectionMode && !isEditing {
                onStartEdit()
            }
        }
        .contextMenu {
            Button(L("编辑", "Edit"), action: onStartEdit)
            Button(L("转为拼音片段替换…", "Convert to Pinyin Snippet…"), action: onConvertToSnippet)
            Divider()
            Button(L("删除", "Delete"), role: .destructive, action: onDelete)
        }
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private func actionButton(icon: String, color: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 21, height: 21)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(TF.settingsControl))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .settingsTooltip(help)
    }
}
