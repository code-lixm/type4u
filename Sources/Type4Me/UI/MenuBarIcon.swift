import AppKit
import SwiftUI

/// Menu bar status icon drawn from the Type4U waveform mark (`Assets/type4me-mark-mono.svg`).
/// Idle is a template image tinted by the system; while recording the mark turns red.
@MainActor
enum MenuBarIcon {

    /// Status item image size in points; the waveform mark is square.
    private static let size = NSSize(width: 17, height: 17)

    private static let recordingRed = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1.0, green: 0.29, blue: 0.12, alpha: 1)   // #FF4A1F
            : NSColor(srgbRed: 0.91, green: 0.22, blue: 0.05, alpha: 1)  // #E8380D
    }

    private static let mark: NSImage? = Bundle.main
        .url(forResource: "type4me-mark-mono", withExtension: "svg", subdirectory: "Assets")
        .flatMap(NSImage.init(contentsOf:))

    private static let idleImage: NSImage? = mark.map { mark in
        let image = NSImage(size: size, flipped: true) { rect in
            drawMark(mark, in: rect)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Not a template, so the mark keeps the recording color.
    private static let recordingImage: NSImage? = mark.map { mark in
        NSImage(size: size, flipped: true) { rect in
            drawMark(mark, in: rect)
            recordingRed.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    /// Draws the square mark at full height, centered and clipped to the narrower image.
    private static func drawMark(_ mark: NSImage, in rect: NSRect) {
        let side = rect.height
        mark.draw(
            in: NSRect(x: (rect.width - side) / 2, y: 0, width: side, height: side),
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
    }

    @ViewBuilder
    static func label(isRecording: Bool) -> some View {
        if let image = isRecording ? recordingImage : idleImage {
            Image(nsImage: image)
                .accessibilityLabel("Type4U")
        } else {
            // Unbundled builds (plain `swift build`) have no Assets directory.
            Image(systemName: isRecording ? "mic.fill" : "mic")
                .accessibilityLabel("Type4U")
        }
    }
}
