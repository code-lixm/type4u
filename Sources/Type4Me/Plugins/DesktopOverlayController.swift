import AppKit
import SwiftUI
import Type4UPluginCore

/// Observable state backing the full-screen click-through Skydive overlay canvas.
@MainActor
@Observable
final class DesktopOverlayState {
    var annotations: [OverlayAnnotation] = []
    var statusBanner: String? = nil
    var mode: SkydiveExecutionMode = .guide
    var isActive: Bool = false
    /// Target display's bounding rect in CoreGraphics global top-left coordinates
    /// (matching `AXUIElement` and `CGWindowList` coordinates across multi-monitor setups).
    var targetScreenCGFrame: CGRect = CGRect(x: 0, y: 0, width: 1440, height: 900)
}

/// Full-screen mouse-transparent `NSPanel` that renders live highlights,
/// step callouts, and an AI control indicator directly above macOS windows
/// without ever stealing keyboard focus or intercepting clicks.
@MainActor
final class DesktopOverlayController {
    static let shared = DesktopOverlayController()

    let state = DesktopOverlayState()
    private var panel: NSPanel?
    private var autoDismissTask: Task<Void, Never>?

    private init() {}

    /// Converts an AppKit `NSScreen.frame` (primary display bottom-left origin, Y up)
    /// into CoreGraphics global screen coordinates (primary display top-left origin, Y down).
    nonisolated static func cgFrame(
        forAppKitFrame appKitFrame: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: appKitFrame.minX,
            y: primaryScreenHeight - appKitFrame.maxY,
            width: appKitFrame.width,
            height: appKitFrame.height
        )
    }

    func show(
        annotations: [OverlayAnnotation],
        statusBanner: String? = nil,
        mode: SkydiveExecutionMode = .guide,
        autoDismissAfter: Duration? = nil
    ) {
        autoDismissTask?.cancel()
        autoDismissTask = nil

        state.annotations = annotations
        state.statusBanner = statusBanner
        state.mode = mode
        state.isActive = !annotations.isEmpty || statusBanner != nil

        // Never pop real overlay windows during unattended tests.
        guard !AppDataLocation.isRunningTests else { return }

        if state.isActive {
            ensurePanelVisible(for: annotations)
            if let autoDismissAfter {
                autoDismissTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: autoDismissAfter)
                    guard !Task.isCancelled else { return }
                    self?.clear()
                }
            }
        } else {
            hidePanel()
        }
    }

    func clear() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        state.annotations = []
        state.statusBanner = nil
        state.isActive = false
        hidePanel()
    }

    private func resolveTargetScreen(for annotations: [OverlayAnnotation]) -> (screen: NSScreen, cgFrame: CGRect)? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }
        let primaryHeight = primary.frame.height

        if let first = annotations.first {
            let probe = CGPoint(x: first.rect.centerX, y: first.rect.centerY)
            for screen in screens {
                let cg = Self.cgFrame(forAppKitFrame: screen.frame, primaryScreenHeight: primaryHeight)
                if cg.contains(probe) {
                    return (screen, cg)
                }
            }
        }

        let mouse = NSEvent.mouseLocation
        if let underMouse = screens.first(where: { $0.frame.contains(mouse) }) {
            return (underMouse, Self.cgFrame(forAppKitFrame: underMouse.frame, primaryScreenHeight: primaryHeight))
        }
        let fallback = NSScreen.main ?? primary
        return (fallback, Self.cgFrame(forAppKitFrame: fallback.frame, primaryScreenHeight: primaryHeight))
    }

    private func ensurePanelVisible(for annotations: [OverlayAnnotation]) {
        guard let target = resolveTargetScreen(for: annotations) else { return }
        state.targetScreenCGFrame = target.cgFrame

        if panel == nil {
            let p = NSPanel(
                contentRect: target.screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .screenSaver
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let hosting = NSHostingView(rootView: DesktopOverlayCanvasView(state: state))
            hosting.sizingOptions = []
            hosting.autoresizingMask = [.width, .height]
            hosting.frame = CGRect(origin: .zero, size: target.screen.frame.size)
            p.contentView = hosting
            panel = p
        }
        panel?.setFrame(target.screen.frame, display: true)
        panel?.contentView?.frame = CGRect(origin: .zero, size: target.screen.frame.size)
        panel?.orderFrontRegardless()
    }

    private func hidePanel() {
        panel?.orderOut(nil)
    }
}

private struct DesktopOverlayCanvasView: View {
    let state: DesktopOverlayState
    private var screenFrame: CGRect { state.targetScreenCGFrame }
    var body: some View {
        ZStack(alignment: .top) {
            Color.clear

            ForEach(state.annotations) { annotation in
                annotationView(annotation)
            }

            if let banner = state.statusBanner, !banner.isEmpty {
                HStack(spacing: 8) {
                    Circle()
                        .fill(bannerDotColor)
                        .frame(width: 8, height: 8)
                    Text(banner)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(L("· 按 Esc 退出", "· Press Esc to stop"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.68))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(Color(red: 0.05, green: 0.08, blue: 0.14).opacity(0.92))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color(red: 0.34, green: 0.68, blue: 1.0).opacity(0.45), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.32), radius: 12, x: 0, y: 4)
                .padding(.top, 46)
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height)
        .allowsHitTesting(false)
    }

    private var bannerDotColor: Color {
        switch state.mode {
        case .guide:      return Color(red: 0.20, green: 0.80, blue: 0.55)
        case .background: return Color(red: 0.55, green: 0.45, blue: 1.0)
        case .act:        return Color(red: 0.24, green: 0.62, blue: 1.0)
        case .dryRun:     return Color(red: 0.96, green: 0.66, blue: 0.20)
        }
    }

    @ViewBuilder
    private func annotationView(_ annotation: OverlayAnnotation) -> some View {
        if annotation.kind == .arrow, let end = annotation.endPoint {
            arrowAnnotationView(annotation, endPoint: end)
        } else {
            let localX = annotation.rect.x - screenFrame.minX
            let localY = annotation.rect.y - screenFrame.minY
            let w = max(16, annotation.rect.width)
            let h = max(16, annotation.rect.height)

            ZStack(alignment: .topLeading) {
                switch annotation.kind {
                case .windowBorder:
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color(red: 0.22, green: 0.58, blue: 1.0).opacity(0.75), lineWidth: 2.5)
                        .shadow(color: Color(red: 0.22, green: 0.58, blue: 1.0).opacity(0.45), radius: 8)
                        .frame(width: w, height: h)
                case .circle:
                    let diameter = max(24, max(w, h))
                    Circle()
                        .fill(Color(red: 0.16, green: 0.78, blue: 0.60).opacity(0.12))
                        .overlay(
                            Circle()
                                .stroke(Color(red: 0.22, green: 0.86, blue: 0.66), lineWidth: 2.5)
                        )
                        .shadow(color: Color(red: 0.18, green: 0.82, blue: 0.62).opacity(0.55), radius: 10)
                        .frame(width: diameter, height: diameter)
                case .callout:
                    Circle()
                        .fill(Color(red: 0.18, green: 0.56, blue: 1.0))
                        .frame(width: 12, height: 12)
                        .shadow(color: Color(red: 0.20, green: 0.60, blue: 1.0).opacity(0.75), radius: 6)
                case .highlightRect, .arrow:
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(red: 0.18, green: 0.52, blue: 1.0).opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color(red: 0.32, green: 0.72, blue: 1.0), lineWidth: 2)
                        )
                        .shadow(color: Color(red: 0.20, green: 0.58, blue: 1.0).opacity(0.55), radius: 8)
                        .frame(width: w, height: h)
                }

                if let label = annotation.label, !label.isEmpty {
                    labelPill(label: label, stepNumber: annotation.stepNumber)
                        .offset(x: 0, y: -34)
                }
            }
            .position(x: localX + w * 0.5, y: localY + h * 0.5)
        }
    }

    private func arrowAnnotationView(_ annotation: OverlayAnnotation, endPoint: ScreenPoint) -> some View {
        let start = CGPoint(x: annotation.rect.x - screenFrame.minX, y: annotation.rect.y - screenFrame.minY)
        let end = CGPoint(x: endPoint.x - screenFrame.minX, y: endPoint.y - screenFrame.minY)
        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength: CGFloat = 13
        let headAngle: CGFloat = .pi / 6
        let leftWing = CGPoint(
            x: end.x - headLength * cos(angle - headAngle),
            y: end.y - headLength * sin(angle - headAngle)
        )
        let rightWing = CGPoint(
            x: end.x - headLength * cos(angle + headAngle),
            y: end.y - headLength * sin(angle + headAngle)
        )

        return ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: start)
                path.addLine(to: end)
                path.move(to: end)
                path.addLine(to: leftWing)
                path.move(to: end)
                path.addLine(to: rightWing)
            }
            .stroke(
                Color(red: 0.26, green: 0.78, blue: 1.0),
                style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round)
            )
            .shadow(color: Color(red: 0.20, green: 0.65, blue: 1.0).opacity(0.65), radius: 8)

            if let label = annotation.label, !label.isEmpty {
                labelPill(label: label, stepNumber: annotation.stepNumber)
                    .position(x: (start.x + end.x) * 0.5, y: min(start.y, end.y) - 18)
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height)
    }

    private func labelPill(label: String, stepNumber: Int?) -> some View {
        HStack(spacing: 5) {
            if let step = stepNumber {
                Text("\(step)")
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 17, height: 17)
                    .background(Circle().fill(Color(red: 0.12, green: 0.46, blue: 1.0)))
            }
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(red: 0.06, green: 0.10, blue: 0.18).opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(red: 0.38, green: 0.74, blue: 1.0).opacity(0.5), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.35), radius: 8, x: 0, y: 3)
    }
}
