import AppKit
import SwiftUI
import Type4MeIntelliSenseCore

/// Settings console inside Plugin Center for:
/// 1. Voice MBTI Habit Persona & Dynamic Prompt Optimization
/// 2. Multi-Mac Synced Scene Presets & Hardware-Keyboard Auto-Sensing
struct VoiceMBTIAndScenesView: View, SettingsCardHelpers {
    @Environment(AppState.self) private var appState
    @AppStorage("tf_language") private var language = AppLanguage.systemDefault
    @AppStorage(VoiceMBTISettings.enabledKey) private var mbtiEnabled = true
    @AppStorage(VoiceMBTISettings.injectPromptKey) private var mbtiInjectPrompt = true
    @AppStorage(ScenePresetSettings.focusAutoSwitchKey) private var focusAutoSwitch = true
    @AppStorage(ScenePresetSettings.keyboardAutoSwitchKey) private var keyboardAutoSwitch = true
    @AppStorage(ScenePresetSettings.activePresetIDKey) private var activePresetIDRaw = ""

    @State private var profile = VoiceMBTIStore.shared.currentProfile
    @State private var presets = ScenePresetStore.shared.allPresets()
    @State private var focusMonitor = SystemFocusMonitor.shared
    @State private var keyboardMonitor = KeyboardHardwareMonitor.shared
    @State private var newPresetName = ""
    @State private var newPresetLocation = ""
    @State private var confirmResetMBTI = false
    @State private var confirmDeletePresetID: UUID? = nil

    private var isChinese: Bool { AppLanguage.current == .zh }

    private var activePresetID: UUID? {
        UUID(uuidString: activePresetIDRaw) ?? presets.first?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            mbtiPersonaCard
            scenePresetsCard
        }
        .id(language)
        .onAppear {
            refreshAll()
        }
        .onReceive(NotificationCenter.default.publisher(for: VoiceMBTIStore.didChangeNotification)) { _ in
            profile = VoiceMBTIStore.shared.currentProfile
        }
        .onReceive(NotificationCenter.default.publisher(for: ScenePresetStore.didChangeNotification)) { _ in
            presets = ScenePresetStore.shared.allPresets()
        }
        .onReceive(NotificationCenter.default.publisher(for: ScenePresetStore.activeDidChangeNotification)) { _ in
            activePresetIDRaw = UserDefaults.standard.string(forKey: ScenePresetSettings.activePresetIDKey) ?? ""
            presets = ScenePresetStore.shared.allPresets()
        }
        .onReceive(NotificationCenter.default.publisher(for: KeyboardHardwareMonitor.didChangeNotification)) { _ in
            presets = ScenePresetStore.shared.allPresets()
        }
        .onReceive(NotificationCenter.default.publisher(for: SystemFocusMonitor.didChangeNotification)) { _ in
            presets = ScenePresetStore.shared.allPresets()
        }
    }

    // MARK: - Card 1: Voice MBTI Habit Persona

    private var mbtiPersonaCard: some View {
        settingsGroupCard(
            L("MBTI 输入性格与动态 Prompt 画像", "Voice MBTI Habit Persona"),
            icon: "person.crop.circle.badge.sparkles"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(spacing: 2) {
                        Text(profile.sampleCount >= 3 ? profile.mbtiCode : "----")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(profile.sampleCount >= 3
                             ? profile.archetypeTitle(isChinese: isChinese)
                             : L("学习习惯中", "Learning"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .lineLimit(1)
                    }
                    .frame(width: 96, height: 64)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.16, green: 0.56, blue: 1.0), Color(red: 0.04, green: 0.36, blue: 0.90)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(L("已学习 \(profile.sampleCount) 次口述 · 改口 \(profile.reviseCount) 次 · 切配置 \(profile.configSwitchCount) 次",
                                   "\(profile.sampleCount) dictations · \(profile.reviseCount) revisions · \(profile.configSwitchCount) switches"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(TF.settingsText)
                            Spacer()
                            Text(L("置信度 \(Int(profile.confidence * 100))%", "Confidence \(Int(profile.confidence * 100))%"))
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(TF.settingsAccentBlue)
                        }

                        HStack(spacing: 12) {
                            Label(profile.peakTimeWindow(isChinese: isChinese), systemImage: "clock")
                                .font(.system(size: 11.5))
                                .foregroundStyle(TF.settingsTextSecondary)
                            Label(
                                profile.topLocationTag ?? keyboardMonitor.inferredHardwareLocationTag,
                                systemImage: "location.circle"
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(TF.settingsTextSecondary)
                        }
                    }
                }
                .padding(.vertical, 4)

                VStack(spacing: 8) {
                    axisRow(
                        leftCode: "I", leftLabel: L("凝练克制", "Concise"),
                        rightCode: "E", rightLabel: L("鲜活表达", "Expressive"),
                        value: profile.scores.extraversion
                    )
                    axisRow(
                        leftCode: "S", leftLabel: L("事实细节", "Concrete"),
                        rightCode: "N", rightLabel: L("概念术语", "Conceptual"),
                        value: profile.scores.intuition
                    )
                    axisRow(
                        leftCode: "F", leftLabel: L("温和共情", "Warm"),
                        rightCode: "T", rightLabel: L("直给果断", "Direct"),
                        value: profile.scores.thinking
                    )
                    axisRow(
                        leftCode: "P", leftLabel: L("随性发散", "Flexible"),
                        rightCode: "J", rightLabel: L("结构分点", "Structured"),
                        value: profile.scores.judging
                    )
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).fill(TF.settingsControl.opacity(0.65)))

                let directives = VoiceMBTIEngine.promptDirectives(
                    for: profile,
                    toneOverride: ScenePresetStore.shared.activePreset?.toneOverride ?? .followMBTI,
                    locationTag: ScenePresetStore.shared.currentInferredLocationTag(),
                    useChinese: isChinese
                )
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("当前动态融入提示词的习惯指令（不影响上游 Prefix Cache）", "Active Dynamic Prompt Directives (Prefix-Cache Safe)"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(TF.settingsTextSecondary)
                    if directives.isEmpty {
                        Text(L("再说满 3 句后自动提炼你的专属表达偏好，并随日常使用持续动态进化。",
                               "Speak 3+ utterances to automatically distill personalized prompt directives."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(TF.settingsTextTertiary)
                    } else {
                        ForEach(directives, id: \.self) { item in
                            HStack(alignment: .top, spacing: 6) {
                                Text("•")
                                    .foregroundStyle(TF.settingsAccentBlue)
                                Text(item)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(TF.settingsText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)

                SettingsDivider()

                settingsToggleRow(
                    L("持续学习输入习惯与 MBTI 画像", "Learn Voice MBTI Habit Persona"),
                    subtitle: L("仅统计本地表达特征、活跃时段、零权限环境标签与切配置偏好，不保存原文，支持多 Mac 同步",
                                "Tracks aggregate style, active hours, zero-permission environment tags & switches (synced across Macs)"),
                    isOn: $mbtiEnabled
                )

                SettingsDivider()

                settingsToggleRow(
                    L("将 MBTI 习惯动态融入大模型 Prompt", "Inject Persona into Dynamic Prompt"),
                    subtitle: L("在智能感知、语音润色、直接交付中动态优化语气、术语保留与分点结构，越用越顺手",
                                "Adapts tone, technical term retention, and structure dynamically inside LLM prompts"),
                    isOn: $mbtiInjectPrompt
                )
                .disabled(!mbtiEnabled)
                .opacity(mbtiEnabled ? 1 : 0.45)

                HStack {
                    Spacer()
                    Button(confirmResetMBTI ? L("再次点击确认重置", "Click Again to Reset") : L("重置习惯画像", "Reset Persona")) {
                        if confirmResetMBTI {
                            VoiceMBTIStore.shared.reset()
                            confirmResetMBTI = false
                        } else {
                            confirmResetMBTI = true
                        }
                    }
                    .buttonStyle(.tf(confirmResetMBTI ? .destructive : .ghost, size: .small))
                }
            }
        }
    }

    private func axisRow(
        leftCode: String,
        leftLabel: String,
        rightCode: String,
        rightLabel: String,
        value: Double
    ) -> some View {
        let clamped = max(0.05, min(0.95, value))
        let pctRight = Int(round(clamped * 100))
        let pctLeft = 100 - pctRight
        let prefersRight = clamped >= 0.5

        return HStack(spacing: 8) {
            HStack(spacing: 3) {
                Text(leftCode)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(!prefersRight ? TF.settingsAccentBlue : TF.settingsTextTertiary)
                Text("\(leftLabel) \(pctLeft)%")
                    .font(.system(size: 11, weight: !prefersRight ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(!prefersRight ? TF.settingsText : TF.settingsTextTertiary)
            }
            .frame(width: 96, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(TF.settingsBorder.opacity(0.6))
                        .frame(height: 5)
                    let center = geo.size.width * 0.5
                    let xPos = geo.size.width * CGFloat(clamped)
                    let barStart = min(center, xPos)
                    let barWidth = max(4, abs(xPos - center))
                    Capsule()
                        .fill(TF.settingsAccentBlue)
                        .frame(width: barWidth, height: 5)
                        .offset(x: barStart)
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().strokeBorder(TF.settingsAccentBlue, lineWidth: 1.5))
                        .frame(width: 9, height: 9)
                        .offset(x: max(0, min(geo.size.width - 9, xPos - 4.5)))
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 14)

            HStack(spacing: 3) {
                Text("\(pctRight)% \(rightLabel)")
                    .font(.system(size: 11, weight: prefersRight ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(prefersRight ? TF.settingsText : TF.settingsTextTertiary)
                Text(rightCode)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(prefersRight ? TF.settingsAccentBlue : TF.settingsTextTertiary)
            }
            .frame(width: 96, alignment: .trailing)
        }
    }

    // MARK: - Card 2: macOS Focus & Synced Scene Presets

    private var scenePresetsCard: some View {
        settingsGroupCard(
            L("系统专注模式与多 Mac 场景预设", "macOS Focus & Synced Scene Presets"),
            icon: "moon.circle.fill"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                // Live macOS Focus Mode strip (system-native signal)
                HStack(spacing: 10) {
                    Image(systemName: focusMonitor.activeMode?.symbolName ?? "moon.stars")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(focusMonitor.activeMode != nil ? Color.indigo : TF.settingsTextTertiary)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill((focusMonitor.activeMode != nil ? Color.indigo : TF.settingsTextTertiary).opacity(0.12))
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(L("当前 macOS 专注模式", "Active macOS Focus"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(TF.settingsText)
                            Text(focusMonitor.activeMode?.name ?? L("未开启", "None"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(focusMonitor.activeMode != nil ? Color.indigo : TF.settingsTextSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(
                                        (focusMonitor.activeMode != nil ? Color.indigo : TF.settingsTextTertiary).opacity(0.12)
                                    )
                                )
                        }
                        let focusNames = focusMonitor.configuredModes.map(\.name)
                        Text(focusNames.isEmpty
                             ? L("可在系统「专注模式」中新建自定义模式（如：公司工作 / 家里工作），或直接添加 Type4U 专注过滤条件",
                                 "Create custom Focus modes in macOS System Settings (e.g. Office / Home Work) or attach a Type4U Focus Filter")
                             : L("已同步读取系统专注模式：\(focusNames.joined(separator: " · "))",
                                 "System Focus modes: \(focusNames.joined(separator: " · "))"))
                            .font(.system(size: 11))
                            .foregroundStyle(TF.settingsTextSecondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    Button(L("系统专注设置…", "Focus Settings…")) {
                        SystemFocusMonitor.openSystemFocusSettings()
                    }
                    .buttonStyle(.tf(.secondary, size: .small))

                    Button(L("刷新", "Refresh")) {
                        focusMonitor.refreshSynchronously()
                        keyboardMonitor.refreshSynchronously()
                        ScenePresetStore.shared.evaluateAutoSwitch(appState: appState)
                    }
                    .buttonStyle(.tf(.ghost, size: .small))
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).fill(TF.settingsControl.opacity(0.65)))

                settingsToggleRow(
                    L("跟随 macOS 专注模式自动切换（推荐）", "Follow macOS Focus Modes Automatically"),
                    subtitle: L("直接复用系统「专注模式」（支持按地点/时间/iPhone 同步，以及「公司工作 / 家里工作」等自定义模式）和官方专注过滤条件；预设库跨 Mac 同步，当前激活项每台电脑独立保留",
                                "Follows macOS Focus Modes (location/schedule/iCloud-synced, including custom modes) and native Focus Filters; presets sync across Macs while active choice stays per-Mac"),
                    isOn: $focusAutoSwitch
                )

                SettingsDivider()

                let kbNames = keyboardMonitor.connectedKeyboards
                    .filter { !KeyboardHardwareMonitor.isLikelyNonTypingHID($0.name) }
                    .map { $0.isBuiltIn ? L("内建键盘", "Built-in") : $0.name }
                settingsToggleRow(
                    L("未命中专注模式时按物理键盘兜底", "Fallback to Physical Keyboard When No Focus Matches"),
                    subtitle: L("当前键盘：\(kbNames.isEmpty ? "无" : kbNames.joined(separator: " · "))；也支持 Fn + Tab 随时循环切换",
                                "Detected keyboards: \(kbNames.isEmpty ? "None" : kbNames.joined(separator: " · ")); Fn + Tab also cycles manually"),
                    isOn: $keyboardAutoSwitch
                )
                SettingsDivider()

                VStack(spacing: 0) {
                    ForEach(Array(presets.enumerated()), id: \.element.id) { idx, preset in
                        if idx > 0 { SettingsDivider() }
                        presetRow(preset)
                    }
                }

                SettingsDivider()

                // Create new preset from current live habits
                HStack(spacing: 8) {
                    TextField(L("新场景名称（如：出差酒店 / 实验室）", "New scene name (e.g. Lab / Studio)"), text: $newPresetName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).fill(TF.settingsControl))

                    TextField(L("地点标签（可选）", "Location tag (opt)"), text: $newPresetLocation)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .frame(width: 140, height: 30)
                        .background(RoundedRectangle(cornerRadius: TF.radiusMD, style: .continuous).fill(TF.settingsControl))

                    Button(L("保存当前习惯为场景", "Save Current Habits")) {
                        let name = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        let loc = newPresetLocation.trimmingCharacters(in: .whitespacesAndNewlines)
                        let created = ScenePresetStore.shared.captureCurrentHabits(
                            name: name,
                            locationTag: loc.isEmpty ? name : loc,
                            currentModeID: appState.currentMode.id
                        )
                        ScenePresetStore.shared.activate(presetID: created.id, appState: appState)
                        newPresetName = ""
                        newPresetLocation = ""
                    }
                    .buttonStyle(.tf(.primary, size: .small))
                    .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.top, 2)
            }
        }
    }

    private func presetRow(_ preset: ScenePreset) -> some View {
        let isActive = preset.id == activePresetID
        let externalKB = keyboardMonitor.primaryExternalKeyboard
        let armedDelete = confirmDeletePresetID == preset.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: preset.icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isActive ? .white : TF.settingsAccentBlue)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isActive ? TF.settingsAccentBlue : TF.settingsAccentBlue.opacity(0.11))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(preset.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TF.settingsText)
                        if isActive {
                            Text(L("本机生效中", "Active Here"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(TF.settingsAccentBlue)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(TF.settingsAccentBlue.opacity(0.12)))
                        }
                        if !preset.triggerFocusModeNames.isEmpty {
                            Label(preset.triggerFocusModeNames.joined(separator: " / "), systemImage: "moon.fill")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.indigo)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.indigo.opacity(0.11)))
                        }
                        if !preset.triggerKeyboardNames.isEmpty {
                            Label(preset.triggerKeyboardNames.joined(separator: ", "), systemImage: "keyboard")
                                .font(.system(size: 10.5))
                                .foregroundStyle(TF.settingsTextSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(TF.settingsControl))
                        } else if preset.matchesBuiltInOnly {
                            Label(L("内建键盘兜底", "Built-in fallback"), systemImage: "laptopcomputer")
                                .font(.system(size: 10.5))
                                .foregroundStyle(TF.settingsTextSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(TF.settingsControl))
                        }
                    }

                    Text(presetSummaryLine(preset))
                        .font(.system(size: 11))
                        .foregroundStyle(TF.settingsTextTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 6) {
                    Menu {
                        Section(L("绑定 macOS 专注模式（优先）", "Bind macOS Focus Mode (Primary)")) {
                            if focusMonitor.configuredModes.isEmpty {
                                Text(L("未读取到系统专注模式", "No Focus modes detected"))
                            } else {
                                ForEach(focusMonitor.configuredModes) { mode in
                                    let isBound = preset.triggerFocusModeIDs.contains(mode.identifier)
                                        || preset.triggerFocusModeNames.contains(where: {
                                            $0.caseInsensitiveCompare(mode.name) == .orderedSame
                                        })
                                    Button {
                                        if isBound {
                                            ScenePresetStore.shared.unbindFocusMode(
                                                identifier: mode.identifier,
                                                name: mode.name,
                                                fromPresetID: preset.id
                                            )
                                        } else {
                                            ScenePresetStore.shared.bindFocusMode(mode, toPresetID: preset.id)
                                            ScenePresetStore.shared.evaluateAutoSwitch(appState: appState)
                                        }
                                    } label: {
                                        Label(
                                            isBound ? "✓ \(mode.name)" : mode.name,
                                            systemImage: mode.symbolName
                                        )
                                    }
                                }
                            }
                            Divider()
                            Button(L("去系统设置新增自定义专注模式…", "Create Custom Focus in System Settings…")) {
                                SystemFocusMonitor.openSystemFocusSettings()
                            }
                        }

                        Section(L("物理键盘兜底（可选）", "Keyboard Fallback (Optional)")) {
                            if let externalKB {
                                Button(L("绑定当前外接键盘「\(externalKB.name)」", "Bind External Keyboard (\(externalKB.name))")) {
                                    ScenePresetStore.shared.bindKeyboard(externalKB, toPresetID: preset.id)
                                }
                            }
                            Button(L("设为「仅内建键盘」时触发", "Trigger on Built-in Keyboard Only")) {
                                ScenePresetStore.shared.bindKeyboard(nil, builtInOnly: true, toPresetID: preset.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "moon.circle")
                                .font(.system(size: 11, weight: .medium))
                            Text(L("关联触发", "Triggers"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(TF.settingsTextSecondary)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(TF.settingsControl))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .settingsTooltip(L("绑定 macOS 专注模式（如工作 / 家里工作 / 个人）或物理键盘兜底",
                                       "Bind macOS Focus Modes or optional keyboard fallback"))
                    Button(L("更新习惯", "Update")) {
                        _ = ScenePresetStore.shared.captureCurrentHabits(
                            into: preset.id,
                            currentModeID: appState.currentMode.id
                        )
                    }
                    .buttonStyle(.tf(.ghost, size: .small))
                    .settingsTooltip(L("把本机当前设置保存到此预设并同步到其他 Mac", "Save current Mac habits into this preset"))

                    if presets.count > 1 {
                        Button(armedDelete ? L("确认删", "Confirm") : L("删除", "Delete")) {
                            if armedDelete {
                                ScenePresetStore.shared.remove(id: preset.id)
                                confirmDeletePresetID = nil
                            } else {
                                confirmDeletePresetID = preset.id
                            }
                        }
                        .buttonStyle(.tf(armedDelete ? .destructive : .ghost, size: .small))
                    }

                    Button(isActive ? L("已激活", "Active") : L("切换", "Use")) {
                        ScenePresetStore.shared.activate(presetID: preset.id, appState: appState)
                    }
                    .buttonStyle(.tf(isActive ? .secondary : .primary, size: .small))
                    .disabled(isActive)
                }
            }
        }
        .padding(.vertical, 9)
    }

    private func presetSummaryLine(_ preset: ScenePreset) -> String {
        var parts: [String] = []
        parts.append(preset.voiceprintEnabled ? L("声纹开", "VP On") : L("声纹关", "VP Off"))
        parts.append(L("轻声:\(preset.whisperBoostMode.displayName)", "Whisper:\(preset.whisperBoostMode.displayName)"))
        parts.append(preset.dynamicIslandEnabled ? L("灵动岛", "Island") : L("底部条", "Bar"))
        parts.append(toneLabel(preset.toneOverride))
        return parts.joined(separator: " · ")
    }

    private func toneLabel(_ tone: ScenePresetToneOverride) -> String {
        switch tone {
        case .followMBTI:    return L("风格:跟随MBTI", "Tone:MBTI")
        case .conciseDirect: return L("风格:高效直给", "Tone:Direct")
        case .warmNatural:   return L("风格:自然温和", "Tone:Warm")
        case .structured:    return L("风格:结构分点", "Tone:Structured")
        }
    }

    private func refreshAll() {
        profile = VoiceMBTIStore.shared.currentProfile
        presets = ScenePresetStore.shared.allPresets()
        activePresetIDRaw = UserDefaults.standard.string(forKey: ScenePresetSettings.activePresetIDKey) ?? ""
        focusMonitor.refreshSynchronously()
        keyboardMonitor.refreshSynchronously()
    }
}
