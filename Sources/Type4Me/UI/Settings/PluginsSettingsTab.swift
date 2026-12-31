import AppKit
import SwiftUI
import Type4UPluginCore

/// Unified Plugin Center managing Type4U's builtin plugins, external out-of-process
/// plugins (`stdio` JSON-RPC 2.0), and the Skydive-grade macOS Desktop Control console.
struct PluginsSettingsTab: View, SettingsCardHelpers {
    private enum Section: String, CaseIterable, Identifiable, Hashable {
        case builtin
        case personaScenes
        case external
        case skydive

        var id: String { rawValue }

        var label: String {
            switch self {
            case .builtin:       return L("内置插件", "Built-in")
            case .personaScenes: return L("画像与场景", "MBTI & Scenes")
            case .external:      return L("外部插件与源", "External & Catalog")
            case .skydive:       return L("Skydive 桌面操控", "Skydive Desktop")
            }
        }

        var icon: String {
            switch self {
            case .builtin:       return "puzzlepiece.extension"
            case .personaScenes: return "person.crop.circle.badge.sparkles"
            case .external:      return "shippingbox"
            case .skydive:       return "cursorarrow.rays"
            }
        }
    }

    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @AppStorage(SkydiveSettings.defaultModeKey) private var skydiveModeRaw = SkydiveExecutionMode.guide.rawValue
    @AppStorage(SkydiveSettings.requireConfirmKey) private var skydiveRequireConfirm = true
    @AppStorage(SkydiveSettings.alwaysUseVisionKey) private var skydiveAlwaysVision = false
    @AppStorage(SkydiveSettings.llmProviderKey) private var skydiveLLMProviderRaw = ""
    @AppStorage(SkydiveSettings.llmModelKey) private var skydiveLLMModel = ""

    @State private var host = PluginHost.shared
    @State private var skydive = SkydiveDesktopPlugin.shared
    @State private var selectedSection: Section = .builtin
    @State private var goalDraft: String = ""
    @State private var installFeedback: String? = nil
    @State private var installError: String? = nil
    @State private var confirmUninstallID: String? = nil
    @State private var hasScreenPermission = HostScreenCaptureProvider.hasScreenRecordingPermission
    @State private var hasAXPermission = PermissionManager.hasAccessibilityPermission
    @State private var magpieModels: [String] = []

    private var selectedSkydiveMode: SkydiveExecutionMode {
        SkydiveExecutionMode(rawValue: skydiveModeRaw) ?? .guide
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            kernelOverviewStrip

            HStack {
                LiquidGlassTabPicker(
                    items: Section.allCases,
                    selection: selectedSection,
                    onSelectionChange: { selectedSection = $0 }
                ) { section, isSelected, _ in
                    HStack(spacing: 6) {
                        Image(systemName: section.icon)
                            .font(.system(size: 11, weight: .semibold))
                        Text(section.label)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? TF.settingsAccentBlue : TF.settingsTextSecondary)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                }
                .fixedSize()

                Spacer()

                if selectedSection == .external {
                    Button {
                        pickLocalPluginFolder()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 11, weight: .semibold))
                            Text(L("导入本地插件目录…", "Install Folder…"))
                        }
                    }
                    .buttonStyle(.tf(.secondary, size: .small))

                    Button {
                        NSWorkspace.shared.open(PluginInstallManager.sdkDocumentationURL)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "book.closed")
                                .font(.system(size: 11, weight: .semibold))
                            Text(L("SDK 文档", "SDK Docs"))
                        }
                    }
                    .buttonStyle(.tf(.secondary, size: .small))
                    .settingsTooltip(L("查看外部插件开发文档（manifest.json & stdio JSON-RPC 2.0）", "Open Plugin SDK documentation"))
                    Button {
                        NSWorkspace.shared.open(PluginInstallManager.pluginsDirectory)
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.tf(.ghost, size: .small))
                    .settingsTooltip(L("打开插件目录", "Open plugins folder"))
                }
            }

            if let msg = installFeedback {
                feedbackBanner(text: msg, isError: false)
            } else if let err = installError {
                feedbackBanner(text: err, isError: true)
            }

            switch selectedSection {
            case .builtin:
                builtinPluginsSection
            case .personaScenes:
                VoiceMBTIAndScenesView()
            case .external:
                externalPluginsSection
            case .skydive:
                skydiveControlSection
            }
        }
        .id(language)
        .onAppear {
            host.reloadAll()
            refreshPermissions()
            Task { await refreshMagpieModels() }
        }
    }

    // MARK: - Kernel Ceiling Capability Strip

    private var kernelOverviewStrip: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(L("微内核插件底座", "Microkernel Plugin Host"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(TF.settingsText)
                    Text(L("API v\(PluginManifest.currentAPIVersion)", "API v\(PluginManifest.currentAPIVersion)"))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(TF.settingsAccentBlue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.11)))
                }
                Text(L(
                    "已启用 \(host.enabledCount) / \(host.plugins.count) 个插件 · 支持 5 大扩展槽与 6 组 Skydive 级内核原语（含 Esc/移鼠硬急停）",
                    "\(host.enabledCount) of \(host.plugins.count) active · 5 extension slots & 6 Skydive-ceiling kernel primitives"
                ))
                .font(.system(size: 11.5))
                .foregroundStyle(TF.settingsTextTertiary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                capabilityPill(
                    label: L("辅助功能", "AX"),
                    granted: hasAXPermission,
                    action: {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                )
                capabilityPill(
                    label: L("屏幕感知", "Screen"),
                    granted: hasScreenPermission,
                    action: {
                        _ = HostScreenCaptureProvider.requestScreenRecordingPermission()
                        refreshPermissions()
                    }
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                .fill(TF.settingsCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous)
                .strokeBorder(TF.settingsBorder, lineWidth: 0.75)
        )
    }

    private func capabilityPill(label: String, granted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(granted ? TF.settingsAccentGreen : TF.settingsAccentAmber)
                    .frame(width: 6.5, height: 6.5)
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(TF.settingsTextSecondary)
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Capsule().fill(TF.settingsControl))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Built-in Plugins

    private var builtinPluginsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(host.builtinPlugins) { plugin in
                pluginRowCard(plugin, canUninstall: false)
            }
        }
    }

    // MARK: - External Plugins & Catalog

    private var visibleExternalPlugins: [RegisteredPlugin] {
        // Pure local ASR and voiceprint engines belong under Models / Voiceprint, not here.
        host.externalPlugins.filter { plugin in
            let slots = Set(plugin.manifest.slots)
            return slots != [.asr] && slots != [.audioGate]
        }
    }

    private var externalPluginsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !visibleExternalPlugins.isEmpty {
                settingsGroupCard(L("已安装的外部插件", "Installed External Plugins"), icon: "terminal") {
                    VStack(spacing: 0) {
                        ForEach(Array(visibleExternalPlugins.enumerated()), id: \.element.id) { idx, plugin in
                            if idx > 0 { SettingsDivider() }
                            pluginRowInline(plugin, canUninstall: true)
                        }
                    }
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 18))
                        .foregroundStyle(TF.settingsAccentBlue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("尚未安装外部生态插件", "No External Ecosystem Plugins Installed"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TF.settingsText)
                        Text(L(
                            "任何包含 manifest.json 与可执行文件的目录（Rust / Swift / Python / Go，走 stdio JSON-RPC 2.0）均可直接导入，零耦合运行于主进程之外。本地语音模型（TinyASR / blood-stt）请前往「引擎 → 模型」，声纹权重（CAM++）请前往「设置 → 声纹过滤」。",
                            "Drop any folder with manifest.json + executable (Rust / Swift / Python / Go via stdio JSON-RPC 2.0) to run out-of-process. Local ASR models (TinyASR / blood-stt) live under Engines → Models, and CAM++ weights under Voiceprint."
                        ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(TF.settingsTextTertiary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).fill(TF.settingsCard))
                .overlay(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).strokeBorder(TF.settingsBorder, lineWidth: 0.75))
            }

            settingsGroupCard(L("外部生态插件与工具源", "External Ecosystem & Tool Plugins"), icon: "arrow.down.circle") {
                VStack(spacing: 0) {
                    ForEach(Array(PluginInstallManager.externalCatalog.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { SettingsDivider() }
                        HStack(alignment: .center, spacing: 12) {
                            Image(systemName: item.iconSymbol)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(TF.settingsAccentBlue)
                                .frame(width: 30, height: 30)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(TF.settingsAccentBlue.opacity(0.10)))

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(AppLanguage.current == .zh ? item.localizedNameZH : item.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(TF.settingsText)
                                    ForEach(item.slots, id: \.self) { slot in
                                        slotBadge(slot)
                                    }
                                }
                                Text(AppLanguage.current == .zh ? item.localizedSummaryZH : item.summary)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(TF.settingsTextTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Spacer(minLength: 8)

                            Button(L("查看来源", "Source")) {
                                if let url = URL(string: item.homepageURL) {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.tf(.secondary, size: .small))
                        }
                        .padding(.vertical, 10)
                    }
                }
            }

            settingsGroupCard(L("开发者 · 编写自己的外部插件", "Developers · Build Your Own Plugin"), icon: "doc.text.magnifyingglass") {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Type4U Plugin SDK（stdio JSON-RPC 2.0）", "Type4U Plugin SDK (stdio JSON-RPC 2.0)"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TF.settingsText)
                        Text(L(
                            "支持 Rust / Swift / Python / Go / Blood 等任意语言：编写 manifest.json 与标准输入输出进程即可接入 5 大槽位并安全调用内核原语。",
                            "Build in Rust, Swift, Python, Go, or Blood: ship manifest.json + a stdio process to plug into all 5 slots and call kernel primitives."
                        ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(TF.settingsTextTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        Button {
                            NSWorkspace.shared.open(PluginInstallManager.tinyASRReferenceURL)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left.forwardslash.chevron.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(L("参考实现", "Example"))
                            }
                        }
                        .buttonStyle(.tf(.secondary, size: .small))

                        Button {
                            NSWorkspace.shared.open(PluginInstallManager.sdkDocumentationURL)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "book.closed")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(L("阅读 SDK 文档", "Read SDK Docs"))
                            }
                        }
                        .buttonStyle(.tf(.primary, size: .small))
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    // MARK: - Skydive Desktop Control Console

    private var skydiveControlSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsGroupCard(L("Skydive 桌面引导与操控控制台", "Skydive Desktop Guide & Control"), icon: "cursorarrow.rays") {
                VStack(alignment: .leading, spacing: 12) {
                    settingsOptionRow(
                        L("默认执行模式", "Default Execution Mode"),
                        subtitle: L(
                            "Guide 模式仅在屏幕画穿透高亮框与步骤指引（零鼠标接管）；Act 模式启用受护栏保护的多步实操",
                            "Guide draws click-through highlights without moving the mouse; Act runs guarded multi-step control"
                        )
                    ) {
                        Picker("", selection: $skydiveModeRaw) {
                            Text(L("指路引导 (Guide)", "Guide Only")).tag(SkydiveExecutionMode.guide.rawValue)
                            Text(L("受控实操 (Act)", "Guarded Act")).tag(SkydiveExecutionMode.act.rawValue)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 220)
                    }

                    SettingsDivider()

                    settingsToggleRow(
                        L("高危动作内核确认门禁", "Kernel Confirmation Gate"),
                        subtitle: L(
                            "命中删除、支付、发送、终端回车时暂停并等待语音说「确认」或点击放行；密码框与钥匙串由内核永久拦截",
                            "Pauses on destructive, payment, or terminal Enter actions for confirmation; password fields are always blocked"
                        ),
                        isOn: $skydiveRequireConfirm
                    )
                    SettingsDivider()

                    settingsToggleRow(
                        L("始终附带窗口视觉截图（VLM 定位）", "Always Attach Window Screenshot (VLM)"),
                        subtitle: L(
                            "关闭时仅在 AX 控件树稀疏（Electron / 画布 / WebView）时按需截屏；开启后每步均结合视觉模型精确定位",
                            "When off, screenshots attach on demand for sparse AX trees (Electron/Canvas); when on, every step uses VLM vision grounding"
                        ),
                        isOn: $skydiveAlwaysVision
                    )
                    SettingsDivider()

                    skydiveModelConfigRows

                    SettingsDivider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("快速测试桌面指令（也可用「Mac 操作」模式直接语音触发）", "Quick Desktop Test (also voice-triggerable via Mac Actions)"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(TF.settingsTextSecondary)

                        HStack(spacing: 8) {
                            TextField(
                                L("例如：指给我看当前窗口的搜索框在哪里 / 帮我向下滚动页面", "e.g. Highlight the search box in this window"),
                                text: $goalDraft
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).fill(TF.settingsControl))
                            .onSubmit { triggerSkydive(mode: selectedSkydiveMode) }

                            if skydive.isRunning {
                                Button(L("急停 (Esc)", "Stop (Esc)")) {
                                    skydive.stop(clearOverlay: true)
                                }
                                .buttonStyle(.tf(.destructive, size: .small))
                            } else {
                                Button(L("指路", "Guide")) {
                                    triggerSkydive(mode: .guide)
                                }
                                .buttonStyle(.tf(.secondary, size: .small))
                                .disabled(goalDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                Button(L("执行", "Act")) {
                                    triggerSkydive(mode: .act)
                                }
                                .buttonStyle(.tf(.primary, size: .small))
                                .disabled(goalDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }

            if let pending = skydive.pendingConfirmation {
                HStack(spacing: 12) {
                    Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(TF.settingsAccentAmber)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("内核高危确认等待中", "Kernel Confirmation Required"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(TF.settingsText)
                        Text(pending.reason)
                            .font(.system(size: 11.5))
                            .foregroundStyle(TF.settingsTextSecondary)
                    }
                    Spacer()
                    Button(L("拒绝", "Deny")) { skydive.resolveConfirmation(approved: false) }
                        .buttonStyle(.tf(.secondary, size: .small))
                    Button(L("确认放行", "Approve")) { skydive.resolveConfirmation(approved: true) }
                        .buttonStyle(.tf(.primary, size: .small))
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).fill(TF.settingsAccentAmber.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).strokeBorder(TF.settingsAccentAmber.opacity(0.35), lineWidth: 0.75))
            }

            if !skydive.steps.isEmpty || !skydive.lastSummary.isEmpty {
                settingsGroupCard(L("最近执行轨迹", "Recent Session Trace"), icon: "list.bullet.rectangle") {
                    VStack(alignment: .leading, spacing: 8) {
                        if !skydive.lastSummary.isEmpty {
                            Text(skydive.lastSummary)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(TF.settingsText)
                        }
                        ForEach(skydive.steps) { step in
                            HStack(spacing: 8) {
                                Text("#\(step.stepIndex)")
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(TF.settingsAccentBlue)
                                Text(step.status.rawValue.uppercased())
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(TF.settingsTextTertiary)
                                Text(step.message)
                                    .font(.system(size: 12))
                                    .foregroundStyle(TF.settingsTextSecondary)
                                Spacer()
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - Shared Plugin Row Card

    private func pluginRowCard(_ plugin: RegisteredPlugin, canUninstall: Bool) -> some View {
        pluginRowInline(plugin, canUninstall: canUninstall)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).fill(TF.settingsCard))
            .overlay(RoundedRectangle(cornerRadius: TF.radiusLG, style: .continuous).strokeBorder(TF.settingsBorder, lineWidth: 0.75))
    }

    private func pluginRowInline(_ plugin: RegisteredPlugin, canUninstall: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: plugin.manifest.iconSymbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(plugin.isEnabled ? TF.settingsAccentBlue : TF.settingsTextTertiary)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(plugin.isEnabled ? TF.settingsAccentBlue.opacity(0.11) : TF.settingsControl)
                )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plugin.localizedName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TF.settingsText)
                    ForEach(plugin.manifest.slots, id: \.self) { slot in
                        slotBadge(slot)
                    }
                    Text(plugin.manifest.runtime.isExternal ? L("外部进程", "Process") : L("内置", "Built-in"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(TF.settingsTextTertiary)
                }

                Text(plugin.localizedSummary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(TF.settingsTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 5) {
                    ForEach(plugin.manifest.permissions, id: \.self) { perm in
                        Text(perm.rawValue)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(perm.isHighImpact ? TF.settingsAccentAmber : TF.settingsTextTertiary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(perm.isHighImpact ? TF.settingsAccentAmber.opacity(0.10) : TF.settingsControl)
                            )
                    }
                }
            }

            Spacer(minLength: 10)

            if canUninstall {
                let armed = confirmUninstallID == plugin.id
                Button(armed ? L("确认卸载", "Confirm") : L("卸载", "Remove")) {
                    if armed {
                        try? host.uninstallExternal(pluginID: plugin.id)
                        confirmUninstallID = nil
                    } else {
                        confirmUninstallID = plugin.id
                    }
                }
                .buttonStyle(.tf(armed ? .destructive : .ghost, size: .small))
            }

            Toggle("", isOn: Binding(
                get: { plugin.isEnabled },
                set: { host.setEnabled($0, for: plugin.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    private func slotBadge(_ slot: PluginSlot) -> some View {
        Text(slot.rawValue)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(TF.settingsAccentBlue)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.10)))
    }

    private func feedbackBanner(text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? TF.settingsAccentRed : TF.settingsAccentGreen)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(TF.settingsText)
            Spacer()
            Button {
                installFeedback = nil
                installError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(TF.settingsTextTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous)
                .fill((isError ? TF.settingsAccentRed : TF.settingsAccentGreen).opacity(0.10))
        )
    }

    // MARK: - Actions

    private func triggerSkydive(mode: SkydiveExecutionMode) {
        let goal = goalDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.isEmpty else { return }
        skydive.start(goal: goal, mode: mode)
    }

    private func pickLocalPluginFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("安装插件", "Install Plugin")
        panel.message = L("选择包含 manifest.json 的外部插件文件夹", "Select an external plugin directory containing manifest.json")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try host.installExternalFromDirectory(url)
            installError = nil
            installFeedback = L("已成功安装外部插件：\(url.lastPathComponent)", "Installed external plugin: \(url.lastPathComponent)")
        } catch {
            installFeedback = nil
            installError = error.localizedDescription
        }
    }

    private func refreshPermissions() {
        hasAXPermission = PermissionManager.hasAccessibilityPermission
        hasScreenPermission = HostScreenCaptureProvider.hasScreenRecordingPermission
    }

    // MARK: - Skydive Independent Planner & Vision Model

    @ViewBuilder
    private var skydiveModelConfigRows: some View {
        let effectiveProvider: LLMProvider = LLMProvider(rawValue: skydiveLLMProviderRaw)
            ?? KeychainService.selectedLLMProvider
        let quickModels = recommendedSkydiveModels(for: effectiveProvider)

        settingsOptionRow(
            L("规划与视觉模型供应商", "Planner & Vision Provider"),
            subtitle: L(
                "可单独为 Skydive 指定支持看图的强模型，避免与日常听写使用的极速文本模型互相冲突",
                "Optionally pin a vision-capable provider for Skydive so daily dictation stays on your fast text model"
            ),
            controlWidth: 200
        ) {
            Picker("", selection: $skydiveLLMProviderRaw) {
                Text(L("跟随文本处理模型", "Follow Text Model")).tag("")
                Divider()
                ForEach(LLMProvider.allCases, id: \.rawValue) { provider in
                    Text(provider.displayName).tag(provider.rawValue)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 200)
        }

        SettingsDivider()

        settingsOptionRow(
            L("规划与视觉模型名称", "Planner & Vision Model"),
            subtitle: L(
                "留空则沿用所选供应商默认模型；开启视觉截图定位时建议选 Claude / Gemini / GPT-4o 等多模态模型",
                "Leave blank to use the provider default; pick a multimodal model (Claude / Gemini / GPT-4o) when using visual screenshots"
            ),
            controlWidth: 250
        ) {
            HStack(spacing: 6) {
                TextField(
                    L("留空跟随默认", "Default"),
                    text: $skydiveLLMModel
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: TF.radiusSM, style: .continuous).fill(TF.settingsControl))

                if !quickModels.isEmpty {
                    Menu {
                        Button(L("留空（跟随供应商默认）", "Empty (Follow Default)")) {
                            skydiveLLMModel = ""
                        }
                        Divider()
                        ForEach(quickModels, id: \.self) { modelID in
                            Button(modelID) {
                                skydiveLLMModel = modelID
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(TF.settingsTextSecondary)
                            .frame(width: 26, height: 28)
                            .background(RoundedRectangle(cornerRadius: TF.radiusSM, style: .continuous).fill(TF.settingsControl))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .settingsTooltip(L("快速选择可用模型", "Quick-pick available model"))
                }
            }
            .frame(width: 250)
        }
    }

    private func recommendedSkydiveModels(for provider: LLMProvider) -> [String] {
        switch provider {
        case .magpie:
            if !magpieModels.isEmpty {
                let visionFirst = magpieModels.filter { id in
                    let lower = id.lowercased()
                    return lower.contains("claude") || lower.contains("gemini") || lower.contains("gpt") || lower.contains("vl") || lower.contains("vision")
                }
                return visionFirst.isEmpty ? magpieModels : visionFirst
            }
            return []
        case .claude:
            return ["claude-sonnet-4-5", "claude-opus-4-5", "claude-haiku-4-5"]
        case .gemini:
            return ["gemini-2.5-flash", "gemini-2.5-pro"]
        case .openai:
            return ["gpt-4o", "gpt-4.1", "gpt-4o-mini"]
        default:
            return []
        }
    }

    private func refreshMagpieModels() async {
        guard let config = KeychainService.loadLLMProviderConfig(for: .magpie)?.toLLMConfig(),
              let baseURL = URL(string: config.baseURL) else {
            return
        }
        if let entries = try? await MagpieModelCatalog.shared.models(baseURL: baseURL, forceRefresh: false) {
            await MainActor.run {
                magpieModels = entries.map(\.id)
            }
        }
    }
}
