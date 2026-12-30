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
            ensurePanelVisible()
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

    private func ensurePanelVisible() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        if panel == nil {
            let p = NSPanel(
                contentRect: screen.frame,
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
            let hosting = NSHostingView(rootView: DesktopOverlayCanvasView(state: state, screenFrame: screen.frame))
            hosting.frame = CGRect(origin: .zero, size: screen.frame.size)
            p.contentView = hosting
            panel = p
        }
        panel?.setFrame(screen.frame, display: true)
        panel?.orderFrontRegardless()
    }

    private func hidePanel() {
        panel?.orderOut(nil)
    }
}

private struct DesktopOverlayCanvasView: View {
    let state: DesktopOverlayState
    let screenFrame: CGRect

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear

            ForEach(state.annotations) { annotation in
                annotationView(annotation)
            }

            if let banner = state.statusBanner, !banner.isEmpty {
                HStack(spacing: 8) {
                    Circle()
                        .fill(state.mode == .act ? Color(red: 0.24, green: 0.62, blue: 1.0) : Color(red: 0.20, green: 0.80, blue: 0.55))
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

    @ViewBuilder
    private func annotationView(_ annotation: OverlayAnnotation) -> some View {
        let localX = annotation.rect.x - screenFrame.minX
        let localY = annotation.rect.y - screenFrame.minY
        let w = max(16, annotation.rect.width)
        let h = max(16, annotation.rect.height)

        ZStack(alignment: .topLeading) {
            if annotation.kind == .windowBorder {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color(red: 0.22, green: 0.58, blue: 1.0).opacity(0.75), lineWidth: 2.5)
                    .shadow(color: Color(red: 0.22, green: 0.58, blue: 1.0).opacity(0.45), radius: 8)
                    .frame(width: w, height: h)
            } else {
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
                HStack(spacing: 5) {
                    if let step = annotation.stepNumber {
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
                .offset(x: 0, y: max(-34, -(h * 0.0) - 34))
            }
        }
        .position(x: localX + w * 0.5, y: localY + h * 0.5)
    }
}
