import AppKit
import SwiftUI
import Type4MeIntelliSenseCore

/// Single-layer Settings card for per-App automatic processing mode switching.
/// Keeps the main Recording tab compact by placing rule management in a sheet.
struct AppAutoModeSettingsCard: View, SettingsCardHelpers {
    @Environment(AppState.self) private var appState
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @AppStorage(AppAutoModeSettings.enabledKey) private var enabled = false

    @State private var rules: [AppAutoModeRule] = []
    @State private var showRulesSheet = false

    var body: some View {
        settingsGroupCard(L("按应用自动切模式", "Auto Mode by App"), icon: "app.badge.checkmark") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(L("根据前台应用自动切换处理模式", "Switch Processing Mode by Active App"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(TF.settingsText)
                        if !rules.isEmpty {
                            Text(L("\(rules.count) 条规则", "\(rules.count) rules"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(TF.settingsAccentBlue)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.11)))
                        }
                    }
                    Text(L(
                        "始终只按同一个录音键，在终端、聊天软件或文档里自动套用对应模式",
                        "Keep one dictation hotkey and let Type4U pick the matching mode for terminals, chat, or documents"
                    ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TF.settingsTextTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button(L("管理规则…", "Rules…")) {
                    showRulesSheet = true
                }
                .buttonStyle(.tf(.secondary, size: .small))
                Toggle("", isOn: $enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.vertical, 6)
        }
        .id(language)
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: AppAutoModeStore.didChangeNotification)) { _ in
            reload()
        }
        .sheet(isPresented: $showRulesSheet) {
            AppAutoModeRulesSheet(
                modes: appState.availableModes.filter { $0.executionKind == .recording },
                onDismiss: { showRulesSheet = false }
            )
        }
    }

    private func reload() {
        rules = AppAutoModeStore.shared.allRules()
    }
}

private struct AppAutoModeRulesSheet: View {
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @AppStorage(AppAutoModeSettings.enabledKey) private var enabled = false

    let modes: [ProcessingMode]
    let onDismiss: () -> Void

    @State private var rules: [AppAutoModeRule] = []
    @State private var matchKind: AppAutoModeRule.MatchKind = .category
    @State private var selectedCategory: ApplicationCategory = .terminal
    @State private var selectedBundleID: String = ""
    @State private var selectedModeID: UUID = ProcessingMode.intelliSenseId
    @State private var runningApps: [(bundleID: String, name: String)] = []

    private let selectableCategories: [ApplicationCategory] = [
        .terminal, .development, .messaging, .email, .document, .browser,
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("按应用自动切模式规则", "Auto-Mode Rules"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(TF.settingsText)
                Spacer()
                TFCloseButton(action: onDismiss)
            }

            Text(L(
                "指定应用规则优先于场景分类规则。仅对普通录音听写生效，不影响「随便问」或手动模式。",
                "Specific-app rules take precedence over category rules. Applies to dictation hotkeys only."
            ))
            .font(.system(size: 12))
            .foregroundStyle(TF.settingsTextSecondary)

            // Rule builder bar
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Picker("", selection: $matchKind) {
                        ForEach(AppAutoModeRule.MatchKind.allCases, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)

                    if matchKind == .category {
                        Picker("", selection: $selectedCategory) {
                            ForEach(selectableCategories, id: \.self) { cat in
                                Text(categoryLabel(cat)).tag(cat)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                    } else {
                        Picker("", selection: $selectedBundleID) {
                            ForEach(runningApps, id: \.bundleID) { app in
                                Text(app.name).tag(app.bundleID)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                    }

                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TF.settingsTextTertiary)

                    Picker("", selection: $selectedModeID) {
                        ForEach(modes) { mode in
                            Text(mode.localizedDisplayName).tag(mode.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)

                    Button(L("添加", "Add")) {
                        addRule()
                    }
                    .buttonStyle(.tf(.primary, size: .small))
                    .disabled(matchKind == .bundleIdentifier && selectedBundleID.isEmpty)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).fill(TF.settingsCard))
            .overlay(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).strokeBorder(TF.settingsBorder, lineWidth: 0.75))

            // Existing rules list
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 6) {
                    if rules.isEmpty {
                        Text(L("还没有规则。可以在上方选择「开发工具 / 聊天软件」或某个运行中的应用快速添加。",
                               "No rules yet. Pick a category or running app above to add one."))
                            .font(.system(size: 12))
                            .foregroundStyle(TF.settingsTextTertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                    } else {
                        ForEach(rules) { rule in
                            HStack(spacing: 10) {
                                Image(systemName: rule.matchKind == .category ? "square.grid.2x2" : "app")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(TF.settingsAccentBlue)
                                    .frame(width: 24, height: 24)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(TF.settingsAccentBlue.opacity(0.10)))

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(rule.displayName.isEmpty ? rule.matcher : rule.displayName)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(TF.settingsText)
                                    Text(rule.matchKind == .category ? L("应用场景", "Category") : rule.matcher)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(TF.settingsTextTertiary)
                                }

                                Spacer()

                                Text(modeName(for: rule.modeID))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(TF.settingsAccentBlue)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.10)))

                                Button {
                                    AppAutoModeStore.shared.remove(id: rule.id)
                                    reload()
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(TF.settingsAccentRed)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L("删除规则", "Delete rule"))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).fill(TF.settingsCard))
                            .overlay(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).strokeBorder(TF.settingsBorder, lineWidth: 0.75))
                        }
                    }
                }
            }
            .frame(maxHeight: 220)

            HStack {
                Toggle(L("启用自动切模式", "Enable Auto Mode"), isOn: $enabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))
                Spacer()
                Button(L("完成", "Done"), action: onDismiss)
                    .buttonStyle(.tf(.primary, size: .small))
            }
        }
        .padding(22)
        .frame(width: 540)
        .background(TF.settingsBg)
        .id(language)
        .onAppear {
            reload()
            loadRunningApps()
            if let first = modes.first(where: { $0.id == ProcessingMode.intelliSenseId }) ?? modes.first {
                selectedModeID = first.id
            }
        }
    }

    private func reload() {
        rules = AppAutoModeStore.shared.allRules()
    }

    private func loadRunningApps() {
        let ownBundle = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        var list: [(String, String)] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier, bid != ownBundle, seen.insert(bid).inserted else { continue }
            list.append((bid, app.localizedName ?? bid))
        }
        list.sort { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
        runningApps = list
        if selectedBundleID.isEmpty, let first = list.first {
            selectedBundleID = first.0
        }
    }

    private func addRule() {
        let rule: AppAutoModeRule
        if matchKind == .category {
            rule = AppAutoModeRule(
                matchKind: .category,
                matcher: selectedCategory.rawValue,
                displayName: categoryLabel(selectedCategory),
                modeID: selectedModeID
            )
        } else {
            let name = runningApps.first(where: { $0.bundleID == selectedBundleID })?.name ?? selectedBundleID
            rule = AppAutoModeRule(
                matchKind: .bundleIdentifier,
                matcher: selectedBundleID,
                displayName: name,
                modeID: selectedModeID
            )
        }
        AppAutoModeStore.shared.upsert(rule)
        if !enabled { enabled = true }
        reload()
    }

    private func modeName(for id: UUID) -> String {
        modes.first(where: { $0.id == id })?.localizedDisplayName ?? L("未知模式", "Unknown Mode")
    }

    private func categoryLabel(_ category: ApplicationCategory) -> String {
        switch category {
        case .terminal:    return L("终端工具", "Terminal")
        case .development: return L("开发与 IDE", "Development & IDE")
        case .messaging:   return L("聊天与社交", "Messaging")
        case .email:       return L("邮件", "Email")
        case .document:    return L("文档与笔记", "Documents & Notes")
        case .browser:     return L("浏览器", "Browser")
        case .other:       return L("其他应用", "Other Apps")
        }
    }
}
