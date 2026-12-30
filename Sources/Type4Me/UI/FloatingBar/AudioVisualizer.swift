import SwiftUI

/// Fine, dense 9-bar audio visualizer with bell-curve envelope and 60fps
/// multi-harmonic organic motion. Uses `.primary` to integrate with vibrancy.
struct AudioVisualizer: View {

    let level: Float
    var isFrozen: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let barCount = 9
    private let barWidth: CGFloat = 1.75
    private let barSpacing: CGFloat = 1.8
    private let maxHeight: CGFloat = 20
    private let minHeight: CGFloat = 2.5

    /// Symmetric bell-curve weighting so center bars peak naturally higher.
    private let envelope: [CGFloat] = [0.36, 0.58, 0.78, 0.94, 1.0, 0.94, 0.78, 0.58, 0.36]
    private let phaseOffsets: [Double] = [0.0, 0.42, 0.85, 1.28, 1.70, 2.12, 2.55, 2.98, 3.40]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: isFrozen || reduceMotion)) { timeline in
            let time = (isFrozen || reduceMotion) ? 0 : timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: barSpacing) {
                ForEach(0..<barCount, id: \.self) { index in
                    singleBar(index: index, time: time)
                }
            }
            .frame(height: maxHeight)
        }
    }

    private func singleBar(index: Int, time: Double) -> some View {
        let phase = phaseOffsets[index]
        let weight = envelope[index]

        let wave = sin(time * 5.6 + phase * .pi) * 0.5 + 0.5
        let harmonic = sin(time * 9.4 - phase * 1.4) * 0.25 + 0.5
        let combined = CGFloat(wave * 0.68 + harmonic * 0.32)

        let effectiveLevel = CGFloat(isFrozen ? 0 : min(1.0, pow(max(0.0, Double(level)), 0.75)))
        let levelFactor = max(0.14, effectiveLevel)
        let height = isFrozen
            ? minHeight
            : minHeight + (maxHeight - minHeight) * combined * weight * levelFactor

        let opacity = 0.45 + Double(combined * weight) * 0.55
        return Capsule()
            .fill(
                LinearGradient(
                    colors: [
                        Color.white.opacity(opacity),
                        Color(red: 0.46, green: 0.78, blue: 1.0).opacity(opacity * 0.92),
                        Color.white.opacity(opacity),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .shadow(color: Color(red: 0.22, green: 0.56, blue: 1.0).opacity(0.45 * Double(levelFactor)), radius: 3, x: 0, y: 0)
            .frame(width: barWidth, height: max(minHeight, height))
    }
}

// MARK: - Preview

#if canImport(PreviewsMacros)
#Preview("AudioVisualizer") {
    VStack(spacing: 20) {
        AudioVisualizer(level: 0.8)
        AudioVisualizer(level: 0.3)
        AudioVisualizer(level: 0.1)
    }
    .padding()
    .frame(width: 100, height: 120)
}
#endif
