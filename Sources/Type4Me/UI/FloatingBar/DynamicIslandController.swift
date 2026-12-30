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

/// Pure geometry helper computing physical MacBook notch metrics and Dynamic Island
/// panel frames across notched built-in displays and external monitors.
enum DynamicIslandGeometry {
    struct NotchMetrics: Equatable, Sendable {
        let hasPhysicalNotch: Bool
        let notchWidth: CGFloat
        let notchHeight: CGFloat
        let screenFrame: CGRect
        let visibleFrame: CGRect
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
            notchWidth: 180,
            notchHeight: 34,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        )
    }

    /// Computes the window frame for the Dynamic Island anchored top-center.
    /// On a notched MacBook display it fuses flush against `screenFrame.maxY`;
    /// on external monitors it floats cleanly below the menu bar.
    static func panelFrame(
        for metrics: NotchMetrics,
        islandWidth: CGFloat,
        islandHeight: CGFloat,
        shadowInset: CGFloat = 16
    ) -> CGRect {
        let totalW = islandWidth + shadowInset * 2
        let totalH = islandHeight + shadowInset
        let x = round(metrics.screenFrame.midX - totalW * 0.5)
        let y: CGFloat
        if metrics.hasPhysicalNotch {
            // Flush to physical top screen edge so the island seamlessly extends the hardware notch.
            y = round(metrics.screenFrame.maxY - totalH)
        } else {
            // External monitor: tuck cleanly 6pt beneath the menu bar.
            y = round(metrics.visibleFrame.maxY - 6 - totalH)
        }
        return CGRect(x: x, y: y, width: totalW, height: totalH)
    }
}

/// Non-activating top-notch NSPanel that fuses with the MacBook camera notch and
/// dynamically enables pointer hit-testing only when interactive Skydive controls
/// (Stop / Confirm) or hover buttons are shown.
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

/// Coordinates the macOS Dynamic Island HUD across both live voice dictation and
/// Skydive Desktop Agent sessions.
@MainActor
final class DynamicIslandController {
    static let shared = DynamicIslandController()

    private var panel: DynamicIslandPanel?
    private weak var appState: AppState?
    private var activeScreenMetrics: DynamicIslandGeometry.NotchMetrics?
    private var hideWorkItem: DispatchWorkItem?
    private var isVisibleState = false

    private init() {}

    func attach(appState: AppState) {
        self.appState = appState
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
        let islandSize = targetIslandSize(
            metrics: metrics,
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

        if panel == nil {
            let p = DynamicIslandPanel(contentRect: frame)
            let view = DynamicIslandContentView(
                appState: appState,
                skydive: skydive,
                hasPhysicalNotch: metrics.hasPhysicalNotch,
                notchWidth: metrics.notchWidth,
                notchHeight: metrics.notchHeight
            )
            let hosting = NSHostingView(rootView: view)
            hosting.frame = CGRect(origin: .zero, size: frame.size)
            p.contentView = hosting
            panel = p
        } else if let hosting = panel?.contentView as? NSHostingView<DynamicIslandContentView> {
            hosting.rootView = DynamicIslandContentView(
                appState: appState,
                skydive: skydive,
                hasPhysicalNotch: metrics.hasPhysicalNotch,
                notchWidth: metrics.notchWidth,
                notchHeight: metrics.notchHeight
            )
        }

        // Allow direct clicks when Skydive Stop/Confirm buttons are active, otherwise pass through.
        panel?.ignoresMouseEvents = !skydive.isRunning
        panel?.setFrame(frame, display: true)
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

    private func targetIslandSize(
        metrics: DynamicIslandGeometry.NotchMetrics,
        phase: FloatingBarPhase,
        showsLiveTranscript: Bool,
        skydiveRunning: Bool,
        hasPendingConfirm: Bool
    ) -> CGSize {
        let baseH = metrics.hasPhysicalNotch ? metrics.notchHeight : 36
        if skydiveRunning {
            let width = max(metrics.notchWidth + 240, hasPendingConfirm ? 520 : 460)
            let height: CGFloat = hasPendingConfirm ? (baseH + 44) : (baseH + 34)
            return CGSize(width: width, height: height)
        }
        switch phase {
        case .preparing, .recording, .finishing:
            let width = max(metrics.notchWidth + 168, 388)
            let height: CGFloat = showsLiveTranscript ? (baseH + 32) : max(baseH, 38)
            return CGSize(width: width, height: height)
        case .processing, .recovering:
            return CGSize(width: max(metrics.notchWidth + 132, 330), height: max(baseH, 36))
        case .done, .error:
            return CGSize(width: max(metrics.notchWidth + 120, 310), height: max(baseH, 36))
        case .hidden:
            return CGSize(width: metrics.notchWidth, height: baseH)
        }
    }

    private func preferredScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let underMouse = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return underMouse
        }
        return NSScreen.main ?? NSScreen.screens.first!
    }
}

/// Obsidian macOS Dynamic Island view fusing seamlessly with the physical notch
/// and hosting both the 3D waveform + Skydive Agent live controls.
private struct DynamicIslandContentView: View {
    let appState: AppState
    let skydive: SkydiveDesktopPlugin
    let hasPhysicalNotch: Bool
    let notchWidth: CGFloat
    let notchHeight: CGFloat

    private var isRecordingActive: Bool {
        appState.barPhase == .preparing || appState.barPhase == .recording || appState.barPhase == .finishing
    }

    private var liveTranscriptText: String {
        appState.transcriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var islandShape: UnevenRoundedRectangle {
        let topR: CGFloat = hasPhysicalNotch ? 0 : 18
        let botR: CGFloat = 18
        return UnevenRoundedRectangle(
            topLeadingRadius: topR,
            bottomLeadingRadius: botR,
            bottomTrailingRadius: botR,
            topTrailingRadius: topR,
            style: .continuous
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                topWingRow
                    .frame(height: max(34, notchHeight))

                if skydive.isRunning {
                    skydiveShelf
                } else if isRecordingActive && LiveTranscriptDisplayPreference.isEnabled() && !liveTranscriptText.isEmpty {
                    Text(liveTranscriptText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            }
            .frame(maxWidth: .infinity)
            .background(
                islandShape
                    .fill(Color.black)
                    .overlay(
                        islandShape
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(hasPhysicalNotch ? 0.04 : 0.16),
                                        Color(red: 0.28, green: 0.64, blue: 1.0).opacity(isRecordingActive || skydive.isRunning ? 0.34 : 0.14),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                    )
                    .shadow(color: Color.black.opacity(0.45), radius: 12, x: 0, y: 6)
            )
            .padding(.horizontal, 16)

            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: appState.barPhase)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: skydive.isRunning)
    }

    private var topWingRow: some View {
        HStack(spacing: 10) {
            // Left wing: status dot + mode or Skydive indicator
            HStack(spacing: 6) {
                Circle()
                    .fill(leftAccentColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: leftAccentColor.opacity(0.75), radius: 4)
                Text(leftLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .padding(.leading, 14)

            if hasPhysicalNotch {
                Spacer(minLength: max(12, notchWidth * 0.45))
            } else {
                Spacer(minLength: 8)
            }

            // Right wing: 3D waveform during recording, or compact status badge
            if isRecordingActive {
                CompactAudioIndicator(
                    meter: appState.audioLevel,
                    theme: .dark,
                    isSettling: appState.barPhase == .finishing,
                    leadingInset: 4,
                    trailingInset: 4,
                    verticalBaselineRatio: 0.5,
                    waveLaneHeight: 24
                )
                .frame(width: 118, height: 24)
                .padding(.trailing, 12)
            } else if appState.barPhase == .processing || appState.barPhase == .recovering {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                    Text(appState.effectiveProcessingLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.84))
                        .lineLimit(1)
                }
                .padding(.trailing, 14)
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
                .padding(.trailing, 14)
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
                .padding(.trailing, 14)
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
                .padding(.trailing, 12)
            }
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
        if isRecordingActive { return Color(red: 0.28, green: 0.68, blue: 1.0) }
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
