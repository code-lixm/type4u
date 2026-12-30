import SwiftUI
import Type4MeReviseCore

/// Compact single-layer banner for hotword memory inside VocabularyTab, keeping
/// vertical space free for the hotword list while moving rules into a sheet.
struct HotwordMemorySettingsCard: View {
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @AppStorage(HotwordMemorySettings.enabledKey) private var enabled = true
    @AppStorage(HotwordMemorySettings.halfLifeDaysKey) private var halfLifeDays = HotwordMemorySettings.defaultHalfLifeDays
    @AppStorage(HotwordMemorySettings.sceneScopedKey) private var sceneScoped = true

    @State private var pending: [HotwordMemoryEntry] = []
    @State private var showRulesSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "brain")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(enabled ? TF.settingsAccentBlue : TF.settingsTextTertiary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: TF.radiusSM, style: .continuous)
                            .fill((enabled ? TF.settingsAccentBlue : TF.settingsTextTertiary).opacity(0.11))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(L("热词记忆", "Hotword Memory"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TF.settingsText)
                        if enabled {
                            Text(summaryBadge)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(TF.settingsAccentBlue)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.11)))
                        }
                    }
                    Text(pending.isEmpty
                         ? L("按遗忘曲线自动记住高频纠错词，长期不用自动淘汰",
                             "Remembers frequently corrected words and decays unused ones automatically")
                         : L("有 \(pending.count) 个新热词等待你确认晋升",
                             "\(pending.count) new hotwords waiting for confirmation"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(TF.settingsTextTertiary)
                }

                Spacer(minLength: 8)

                Button(L("记忆规则…", "Rules…")) {
                    showRulesSheet = true
                }
                .buttonStyle(.tf(.secondary, size: .small))

                Toggle("", isOn: $enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if enabled && !pending.isEmpty {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("待确认晋升", "Pending Promotions"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TF.settingsTextTertiary)
                    ForEach(pending, id: \.compositeID) { entry in
                        HStack(spacing: 8) {
                            Text(entry.word)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(TF.settingsText)
                            if entry.scope != HotwordMemoryEngine.globalScope {
                                Text(scopeLabel(entry.scope))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(TF.settingsAccentBlue)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.10)))
                            }
                            Spacer()
                            Button(L("确认", "Confirm")) {
                                HotwordMemoryStore.shared.confirm(word: entry.word, scope: entry.scope)
                                reloadPending()
                            }
                            .buttonStyle(.tf(.primary, size: .small))
                            Button(L("忽略", "Ignore")) {
                                HotwordMemoryStore.shared.dismiss(word: entry.word, scope: entry.scope)
                                reloadPending()
                            }
                            .buttonStyle(.tf(.ghost, size: .small))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                .fill(TF.settingsCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                .strokeBorder(TF.settingsBorder, lineWidth: 1)
        )
        .id(language)
        .onAppear { reloadPending() }
        .onReceive(NotificationCenter.default.publisher(for: HotwordMemoryStore.didChangeNotification)) { _ in
            reloadPending()
        }
        .sheet(isPresented: $showRulesSheet) {
            HotwordMemoryRulesSheet(onDismiss: { showRulesSheet = false })
        }
    }

    private var summaryBadge: String {
        let daysValue = halfLifeDays == halfLifeDays.rounded()
            ? String(Int(halfLifeDays))
            : String(format: "%.1f", halfLifeDays)
        let decayPart = L("半衰期 \(daysValue) 天", "\(daysValue)d half-life")
        return sceneScoped
            ? L("\(decayPart) · 按 App 分层", "\(decayPart) · Per-app")
            : decayPart
    }

    private func reloadPending() {
        pending = HotwordMemoryStore.shared.pendingPromotions()
    }

    private func scopeLabel(_ bundleId: String) -> String {
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleId }),
           let name = app.localizedName {
            return name
        }
        return bundleId
    }
}

private extension HotwordMemoryEntry {
    /// Composite identity prevents SwiftUI duplicate-ID collisions when the
    /// same word appears under multiple app scopes.
    var compositeID: String { "\(scope)|\(word)" }
}

private struct HotwordMemoryRulesSheet: View {
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @AppStorage(HotwordMemorySettings.enabledKey) private var enabled = true
    @AppStorage(HotwordMemorySettings.halfLifeDaysKey) private var halfLifeDays = HotwordMemorySettings.defaultHalfLifeDays
    @AppStorage(HotwordMemorySettings.intervalMinutesKey) private var intervalMinutes = HotwordMemorySettings.defaultIntervalMinutes
    @AppStorage(HotwordMemorySettings.sceneScopedKey) private var sceneScoped = true
    @AppStorage(HotwordMemorySettings.providerKey) private var providerRaw = ""
    @AppStorage(HotwordMemorySettings.modelKey) private var modelOverride = ""

    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("热词记忆规则", "Hotword Memory Rules"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(TF.settingsText)
                Spacer()
                TFCloseButton(action: onDismiss)
            }

            VStack(spacing: 0) {
                ruleRow(
                    title: L("启用遗忘曲线记忆", "Enable Forgetting-Curve Memory"),
                    subtitle: L("自动强化常用词，淘汰长期未用词", "Boosts active terms and fades unused ones")
                ) {
                    Toggle("", isOn: $enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                SettingsDivider()
                ruleRow(
                    title: L("遗忘半衰期", "Half-Life"),
                    subtitle: L("未出现词权重衰减一半的周期", "Days before an unused word halves in weight")
                ) {
                    Picker("", selection: $halfLifeDays) {
                        ForEach(HotwordMemorySettings.halfLifeOptions, id: \.self) { days in
                            Text(daysText(days)).tag(days)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
                SettingsDivider()
                ruleRow(
                    title: L("整理频率", "Consolidation Interval"),
                    subtitle: L("仅在有新增纠错记录时触发整理", "Runs only when new unrefined corrections exist")
                ) {
                    Picker("", selection: $intervalMinutes) {
                        ForEach(HotwordMemorySettings.intervalOptions, id: \.self) { minutes in
                            Text(intervalText(minutes)).tag(minutes)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
                SettingsDivider()
                ruleRow(
                    title: L("按应用场景分层", "Layer by App"),
                    subtitle: L("区分终端、微信等不同应用的专属热词", "Keep app-specific hotwords separate from global terms")
                ) {
                    Toggle("", isOn: $sceneScoped)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                SettingsDivider()
                ruleRow(
                    title: L("提炼模型", "Curator Provider"),
                    subtitle: L("可选用于归纳纠错变体的模型", "Optional model for consolidating misrecognitions")
                ) {
                    Picker("", selection: $providerRaw) {
                        Text(L("跟随默认模型", "Follow Default")).tag("")
                        ForEach(LLMProvider.allCases, id: \.rawValue) { provider in
                            Text(provider.displayName).tag(provider.rawValue)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 160)
                }
                SettingsDivider()
                ruleRow(
                    title: L("模型名称", "Model Override"),
                    subtitle: L("留空则使用所选供应商的默认模型", "Leave empty to use the provider's default model")
                ) {
                    TextField(L("留空使用默认", "Empty = default"), text: $modelOverride)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .frame(width: 160)
                }
            }
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                    .fill(TF.settingsCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                    .strokeBorder(TF.settingsBorder, lineWidth: 1)
            )

            HStack {
                Text(L("新热词晋升前始终需要你确认一次", "Promotions always ask for your confirmation once"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TF.settingsTextTertiary)
                Spacer()
                Button(L("完成", "Done"), action: onDismiss)
                    .buttonStyle(.tf(.primary, size: .small))
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(TF.settingsWindowBackground)
        .id(language)
    }

    private func ruleRow<Control: View>(
        title: String,
        subtitle: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TF.settingsText)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(TF.settingsTextTertiary)
            }
            Spacer(minLength: 10)
            control()
        }
        .padding(.vertical, 10)
    }

    private func daysText(_ days: Double) -> String {
        let value = days == days.rounded() ? String(Int(days)) : String(format: "%.1f", days)
        return L("\(value) 天", "\(value) days")
    }

    private func intervalText(_ minutes: Int) -> String {
        if minutes >= 60 && minutes % 60 == 0 {
            return L("\(minutes / 60) 小时", "\(minutes / 60) h")
        }
        return L("\(minutes) 分钟", "\(minutes) min")
    }
}
