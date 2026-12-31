import AppKit
import SwiftUI
import Type4UPluginCore

/// UserDefaults settings for macOS Dynamic Island mode.
enum DynamicIslandSettings {
    static let enabledKey = "tf_dynamicIslandEnabled"

    static func registerDefaults(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [enabledKey: false])
    }

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey)
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledKey)
    }
}

/// Hardware-aware Dynamic Island visual profile distinguishing a MacBook's
/// physical camera notch from a flat external monitor.
enum DynamicIslandDisplayProfile: Equatable, Sendable {
    /// MacBook display with a real camera notch (`safeAreaInsets.top > 0`):
    /// fuses flush to the top edge in pure black with symmetrical left/right wings.
    case physicalNotch
    /// Flat external display (`safeAreaInsets.top == 0`):
    /// floats below the menu bar as a sleek full-capsule obsidian glass pill with
    /// an unobstructed wide 3D twisted-ribbon waveform.
    case externalFloatingPill
}

/// Pure geometry helper computing physical MacBook notch metrics and Dynamic Island
/// panel frames across notched built-in displays and external monitors.
enum DynamicIslandGeometry {
    struct NotchMetrics: Equatable, Sendable {
        let hasPhysicalNotch: Bool
        let notchWidth: CGFloat
        let notchHeight: CGFloat
        let screenFrame: CGRect
        let visibleFrame: CGRect

        var displayProfile: DynamicIslandDisplayProfile {
            hasPhysicalNotch ? .physicalNotch : .externalFloatingPill
        }

        var waveformStyle: WaveformPresentationStyle {
            hasPhysicalNotch ? .notchWing : .externalFloatingWide
        }
    }

    static func metrics(for screen: NSScreen) -> NotchMetrics {
        let safeTop = screen.safeAreaInsets.top
        if safeTop > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let gap = max(140, screen.frame.width - left.width - right.width)
            return NotchMetrics(
                hasPhysicalNotch: true,
                notchWidth: gap,
                notchHeight: max(32, safeTop),
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
        }
        return NotchMetrics(
            hasPhysicalNotch: false,
            notchWidth: 0,
            notchHeight: 38,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        )
    }

    /// Padding reserved around the visible island capsule inside the transparent `NSPanel`
    /// so Gaussian drop shadows decay completely to `0.000` alpha before the window bounds
    /// (preventing any visible rectangular clipping box on bright/white backgrounds).
    struct ShadowInsets: Equatable, Sendable {
        let top: CGFloat
        let horizontal: CGFloat
        let bottom: CGFloat
    }

    static func shadowInsets(for metrics: NotchMetrics) -> ShadowInsets {
        if metrics.hasPhysicalNotch {
            // Flush to physical screen top edge; generous side/bottom fade for 8pt shadow.
            return ShadowInsets(top: 0, horizontal: 28, bottom: 30)
        }
        // Detached external-monitor pill: full 4-sided fade clearance for 10pt ambient shadow.
        return ShadowInsets(top: 16, horizontal: 34, bottom: 38)
    }

    /// Computes the window frame for the Dynamic Island anchored top-center.
    /// On a notched MacBook display the visible capsule fuses flush against `screenFrame.maxY`;
    /// on external monitors the visible capsule top floats cleanly 6pt beneath `visibleFrame.maxY`
    /// while transparent shadow padding extends smoothly around all four sides.
    static func panelFrame(
        for metrics: NotchMetrics,
        islandWidth: CGFloat,
        islandHeight: CGFloat,
        shadowInsets: ShadowInsets? = nil
    ) -> CGRect {
        let insets = shadowInsets ?? self.shadowInsets(for: metrics)
        let totalW = islandWidth + insets.horizontal * 2
        let totalH = insets.top + islandHeight + insets.bottom
        let x = round(metrics.screenFrame.midX - totalW * 0.5)
        let y: CGFloat
        if metrics.hasPhysicalNotch {
            // Flush to physical top screen edge so the island seamlessly extends the hardware notch.
            y = round(metrics.screenFrame.maxY - totalH)
        } else {
            // Position the visible capsule top 6pt below the menu bar, expanding upward by `insets.top`
            // so the subtle top ambient shadow is never sliced by the window edge.
            let visibleTopY = metrics.visibleFrame.maxY - 6
            let panelMaxY = visibleTopY + insets.top
            y = round(panelMaxY - totalH)
        }
        return CGRect(x: x, y: y, width: totalW, height: totalH)
    }

    /// Resolves balanced target island dimensions per hardware display profile.
    static func targetSize(
        for metrics: NotchMetrics,
        phase: FloatingBarPhase,
        showsLiveTranscript: Bool,
        skydiveRunning: Bool,
        hasPendingConfirm: Bool
    ) -> CGSize {
        if metrics.hasPhysicalNotch {
            let baseH = max(34, metrics.notchHeight)
            if skydiveRunning {
                let width = max(metrics.notchWidth + 240, hasPendingConfirm ? 520 : 468)
                let height: CGFloat = hasPendingConfirm ? (baseH + 44) : (baseH + 34)
                return CGSize(width: width, height: height)
            }
            switch phase {
            case .preparing, .recording, .finishing:
                // Symmetrical left/right wings flanking the hardware camera notch (~116pt each side).
                let width = max(metrics.notchWidth + 232, 444)
                let height: CGFloat = showsLiveTranscript ? (baseH + 32) : baseH
                return CGSize(width: width, height: height)
            case .processing, .recovering:
                return CGSize(width: max(metrics.notchWidth + 196, 408), height: baseH)
            case .done, .error:
                return CGSize(width: max(metrics.notchWidth + 184, 396), height: baseH)
            case .hidden:
                return CGSize(width: metrics.notchWidth, height: baseH)
            }
        } else {
            // External non-notched monitor: detached full-capsule floating pill with no fake notch gap.
            let baseH: CGFloat = 38
            if skydiveRunning {
                let width: CGFloat = hasPendingConfirm ? 480 : 430
                let height: CGFloat = hasPendingConfirm ? 80 : 70
                return CGSize(width: width, height: height)
            }
            switch phase {
            case .preparing, .recording, .finishing:
                let width: CGFloat = showsLiveTranscript ? 364 : 332
                let height: CGFloat = showsLiveTranscript ? 68 : baseH
                return CGSize(width: width, height: height)
            case .processing, .recovering:
                return CGSize(width: 248, height: 34)
            case .done, .error:
                return CGSize(width: 236, height: 34)
            case .hidden:
                return CGSize(width: 180, height: 34)
            }
        }
    }
}

/// Non-activating top-notch NSPanel that fuses with the MacBook camera notch and
/// dynamically enables pointer hit-testing only when interactive Skydive controls
/// (Stop / Confirm) are shown.
final class DynamicIslandPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        // Sit directly over the menu bar / hardware notch without stealing focus.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Coordinates the macOS Dynamic Island HUD across notched MacBooks (symmetrical
/// pure-black notch wings + pulse filaments) and flat external monitors (detached
/// obsidian glass capsule + full-width 3D twisted-ribbon waveform).
@MainActor
final class DynamicIslandController {
    static let shared = DynamicIslandController()

    private var panel: DynamicIslandPanel?
    private weak var appState: AppState?
    private var isVisibleState = false
    private var hideWorkItem: DispatchWorkItem?
    private(set) var activeScreenMetrics: DynamicIslandGeometry.NotchMetrics?

    private init() {}

    func attach(appState: AppState) {
        self.appState = appState
    }

    /// Reports the display profile of the screen currently under the user's pointer.
    static func currentPointerDisplayProfile() -> DynamicIslandDisplayProfile {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return .externalFloatingPill }
        return DynamicIslandGeometry.metrics(for: screen).displayProfile
    }

    func showOrUpdate(for phase: FloatingBarPhase, skydive: SkydiveDesktopPlugin = .shared) {
        guard !AppDataLocation.isRunningTests else { return }
        guard DynamicIslandSettings.isEnabled() else {
            hideImmediately()
            return
        }
        let shouldShow = (phase != .hidden) || skydive.isRunning
        guard shouldShow else {
            scheduleHide()
            return
        }

        hideWorkItem?.cancel()
        hideWorkItem = nil

        guard let appState else { return }
        let screen = preferredScreen()
        let metrics = DynamicIslandGeometry.metrics(for: screen)
        activeScreenMetrics = metrics

        let showsLive = LiveTranscriptDisplayPreference.isEnabled()
            && !appState.transcriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (phase == .recording || phase == .finishing)
        let islandSize = DynamicIslandGeometry.targetSize(
            for: metrics,
            phase: phase,
            showsLiveTranscript: showsLive,
            skydiveRunning: skydive.isRunning,
            hasPendingConfirm: skydive.pendingConfirmation != nil
        )
        let frame = DynamicIslandGeometry.panelFrame(
            for: metrics,
            islandWidth: islandSize.width,
            islandHeight: islandSize.height
        )

        let view = DynamicIslandContentView(
            appState: appState,
            skydive: skydive,
            metrics: metrics
        )
        if panel == nil {
            let p = DynamicIslandPanel(contentRect: frame)
            let hosting = NSHostingView(rootView: view)
            hosting.autoresizingMask = [.width, .height]
            hosting.frame = CGRect(origin: .zero, size: frame.size)
            p.contentView = hosting
            panel = p
        } else if let hosting = panel?.contentView as? NSHostingView<DynamicIslandContentView> {
            hosting.rootView = view
        }

        // Allow direct clicks when Skydive Stop/Confirm buttons are active, otherwise pass through.
        panel?.ignoresMouseEvents = !skydive.isRunning
        panel?.setFrame(frame, display: true)
        panel?.contentView?.frame = CGRect(origin: .zero, size: frame.size)
        if !isVisibleState {
            panel?.alphaValue = 0
            panel?.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel?.animator().alphaValue = 1
            }
            isVisibleState = true
        }
    }

    func hideImmediately() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        isVisibleState = false
        panel?.orderOut(nil)
    }

    private func scheduleHide() {
        guard isVisibleState else { return }
        hideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                self.panel?.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    self?.panel?.orderOut(nil)
                    self?.isVisibleState = false
                }
            })
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func preferredScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let underMouse = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return underMouse
        }
        return NSScreen.main ?? NSScreen.screens.first!
    }
}

/// Hardware-adaptive Dynamic Island view:
/// - **Physical Notch (MacBook)**: pure `#000000` top-fused twin-wing island flanking
///   the hardware camera notch with crisp `.notchWing` symmetrical pulse filaments.
/// - **External Monitor**: detached obsidian glass capsule floating below the menu bar
///   with an unobstructed full-width `.externalFloatingWide` 3D Möbius ribbon waveform.
private struct DynamicIslandContentView: View {
    let appState: AppState
    let skydive: SkydiveDesktopPlugin
    let metrics: DynamicIslandGeometry.NotchMetrics

    private var hasPhysicalNotch: Bool { metrics.hasPhysicalNotch }

    private var isRecordingActive: Bool {
        appState.barPhase == .preparing || appState.barPhase == .recording || appState.barPhase == .finishing
    }

    private var liveTranscriptText: String {
        appState.transcriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var showsLiveTranscriptShelf: Bool {
        isRecordingActive && LiveTranscriptDisplayPreference.isEnabled() && !liveTranscriptText.isEmpty
    }

    private var islandShape: UnevenRoundedRectangle {
        if hasPhysicalNotch {
            return UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 19,
                bottomTrailingRadius: 19,
                topTrailingRadius: 0,
                style: .continuous
            )
        }
        let r: CGFloat = (showsLiveTranscriptShelf || skydive.isRunning) ? 18 : 19
        return UnevenRoundedRectangle(
            topLeadingRadius: r,
            bottomLeadingRadius: r,
            bottomTrailingRadius: r,
            topTrailingRadius: r,
            style: .continuous
        )
    }

    var body: some View {
        let insets = DynamicIslandGeometry.shadowInsets(for: metrics)
        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                if hasPhysicalNotch {
                    physicalNotchTopRow
                        .frame(height: max(34, metrics.notchHeight))
                } else {
                    externalFloatingTopRow
                        .frame(height: (isRecordingActive || skydive.isRunning) ? 38 : 34)
                }

                if skydive.isRunning {
                    skydiveShelf
                } else if showsLiveTranscriptShelf {
                    Text(liveTranscriptText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 9)
                }
            }
            .frame(maxWidth: .infinity)
            .clipShape(islandShape)
            .background(islandBackground)
            .padding(.top, insets.top)
            .padding(.horizontal, insets.horizontal)

            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: appState.barPhase)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: skydive.isRunning)
    }

    @ViewBuilder
    private var islandBackground: some View {
        if hasPhysicalNotch {
            // Pure hardware-black body so there is zero visible seam against the MacBook notch.
            islandShape
                .fill(Color.black)
                .shadow(color: Color.black.opacity(0.22), radius: 8, x: 0, y: 3)
                .overlay(
                    islandShape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.clear,
                                    Color(red: 0.24, green: 0.62, blue: 1.0).opacity(isRecordingActive || skydive.isRunning ? 0.24 : 0.08),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.6
                        )
                )
        } else {
            // External monitor: refined obsidian glass capsule with Apple dual-layer shadow
            // (crisp contact shadow + soft unclipped ambient elevation) so black-to-white
            // transitions stay silky and never show a dark box edge on white windows.
            islandShape
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.105, blue: 0.15),
                            Color(red: 0.04, green: 0.055, blue: 0.085),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: Color.black.opacity(0.15), radius: 2.5, x: 0, y: 1)
                .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 5)
                .overlay(
                    islandShape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.20),
                                    Color.white.opacity(0.06),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                )
        }
    }

    // MARK: - Profile A: Physical MacBook Notch (Symmetrical Twin Wings)

    private var physicalNotchTopRow: some View {
        let wingWidth: CGFloat = 112
        return HStack(spacing: 0) {
            // Left wing: status dot + mode + whisper badge
            HStack(spacing: 6) {
                Circle()
                    .fill(leftAccentColor)
                    .frame(width: 6.5, height: 6.5)
                    .shadow(color: leftAccentColor.opacity(0.8), radius: 3.5)
                Text(leftLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if isRecordingActive && AdaptiveWhisperGainController.shared.isCurrentlyBoosting {
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color(red: 0.24, green: 0.90, blue: 0.86))
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .frame(width: wingWidth, alignment: .leading)

            // Center hardware camera notch clearance
            Spacer(minLength: max(120, metrics.notchWidth))

            // Right wing: crisp zero-haze notch pulse filaments or status
            Group {
                if isRecordingActive {
                    CompactAudioIndicator(
                        meter: appState.audioLevel,
                        theme: .dark,
                        isSettling: appState.barPhase == .finishing,
                        leadingInset: 2,
                        trailingInset: 2,
                        verticalBaselineRatio: 0.5,
                        waveLaneHeight: 24,
                        presentationStyle: .notchWing
                    )
                    .frame(height: 24)
                    .padding(.leading, 4)
                    .padding(.trailing, 14)
                } else {
                    rightStatusBadge
                        .padding(.trailing, 14)
                }
            }
            .frame(width: wingWidth, alignment: .trailing)
        }
    }

    // MARK: - Profile B: External Non-Notched Monitor (Full-Width 3D Floating Pill)

    private var externalFloatingTopRow: some View {
        ZStack {
            if isRecordingActive {
                // Full-capsule canvas: wide 3D Möbius ribbon runs uninterrupted across the pill
                // while ambient cobalt glow fills the glass seamlessly edge-to-edge.
                CompactAudioIndicator(
                    meter: appState.audioLevel,
                    theme: .dark,
                    isSettling: appState.barPhase == .finishing,
                    leadingInset: 92,
                    trailingInset: 14,
                    verticalBaselineRatio: 0.5,
                    waveLaneHeight: 30,
                    presentationStyle: .externalFloatingWide
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack(spacing: 8) {
                // Left luminous studio dot + compact mode tag (echoing the hero capsule)
                HStack(spacing: 6) {
                    Circle()
                        .fill(leftAccentColor)
                        .frame(width: 8, height: 8)
                        .shadow(color: leftAccentColor.opacity(0.9), radius: 5)
                    Text(leftLabel)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.94))
                        .lineLimit(1)
                }
                .padding(.leading, 14)

                Spacer(minLength: 6)

                if !isRecordingActive {
                    rightStatusBadge
                        .padding(.trailing, 14)
                }
            }
        }
    }

    @ViewBuilder
    private var rightStatusBadge: some View {
        if appState.barPhase == .processing || appState.barPhase == .recovering {
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                    .tint(.white)
                Text(appState.effectiveProcessingLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.84))
                    .lineLimit(1)
            }
        } else if appState.barPhase == .done {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.22, green: 0.85, blue: 0.52))
                Text(appState.feedbackMessage.isEmpty ? L("已完成", "Done") : appState.feedbackMessage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(1)
            }
        } else if appState.barPhase == .error {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.36, blue: 0.36))
                Text(appState.feedbackMessage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(1)
            }
        } else if skydive.isRunning {
            Button {
                skydive.stop(clearOverlay: true)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text(L("急停", "Stop"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Color(red: 0.90, green: 0.24, blue: 0.24)))
            }
            .buttonStyle(.plain)
        }
    }

    private var skydiveShelf: some View {
        HStack(spacing: 10) {
            Image(systemName: skydive.activeMode == .guide ? "scope" : "cursorarrow.rays")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color(red: 0.36, green: 0.74, blue: 1.0))

            Text(skydive.pendingConfirmation?.reason ?? (skydive.lastSummary.isEmpty ? skydive.currentGoal : skydive.lastSummary))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if skydive.pendingConfirmation != nil {
                Button(L("放行", "Allow")) {
                    skydive.resolveConfirmation(approved: true)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Color(red: 0.16, green: 0.74, blue: 0.44)))

                Button(L("拒绝", "Deny")) {
                    skydive.resolveConfirmation(approved: false)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Color.white.opacity(0.16)))
            } else {
                Text(L("按 Fn 插话 · Esc 停止", "Fn to steer · Esc stop"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.white.opacity(0.56))
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 9)
    }

    private var leftAccentColor: Color {
        if isRecordingActive {
            return AdaptiveWhisperGainController.shared.isCurrentlyBoosting
                ? Color(red: 0.20, green: 0.90, blue: 0.86)
                : Color(red: 0.24, green: 0.66, blue: 1.0)
        }
        if skydive.isRunning { return Color(red: 0.20, green: 0.82, blue: 0.62) }
        if appState.barPhase == .error { return Color(red: 1.0, green: 0.36, blue: 0.36) }
        return Color(red: 0.40, green: 0.72, blue: 1.0)
    }

    private var leftLabel: String {
        if skydive.isRunning && !isRecordingActive {
            return skydive.activeMode == .guide ? "Skydive Guide" : "Skydive Act"
        }
        return appState.currentMode.localizedDisplayName
    }
}
