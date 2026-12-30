import SwiftUI

/// One acoustic energy sample in the high-density scrolling waveform history.
private struct CompactWaveSample {
    let height: CGFloat
    let energy: CGFloat
    let isActive: Bool
}

/// Manages the rolling high-density waveform history with asymmetric
/// attack/release smoothing so syllables snap upward and glide down smoothly.
@MainActor
private final class CompactAudioHistoryModel {
    var samples: [CompactWaveSample] = []
    var lastSampleTime: TimeInterval = 0
    var smoothedLevel: CGFloat = 0

    /// ~19 samples/sec for silky fluid wave progression across the capsule.
    let sampleInterval: TimeInterval = 0.052
    let maxSamples: Int = 120

    func update(currentTime: TimeInterval, level: Float) -> CGFloat {
        if lastSampleTime == 0 {
            lastSampleTime = currentTime
        }

        let raw = max(0.0, min(1.0, CGFloat(level)))
        // Asymmetric envelope: fast attack captures plosives/consonants cleanly,
        // gentler release produces velvety decay instead of abrupt drops.
        let alpha: CGFloat = raw > smoothedLevel ? 0.68 : 0.22
        smoothedLevel += (raw - smoothedLevel) * alpha

        let elapsed = currentTime - lastSampleTime
        if elapsed >= sampleInterval {
            let steps = Int(elapsed / sampleInterval)
            let clampedSteps = min(steps, 12)
            for step in 0..<clampedSteps {
                // Gently decay intermediate steps when a frame was skipped.
                let stepLevel = step == 0 ? smoothedLevel : smoothedLevel * pow(0.86, CGFloat(step))
                samples.insert(makeSample(for: stepLevel), at: 0)
                if samples.count > maxSamples {
                    samples.removeLast()
                }
            }
            lastSampleTime += Double(steps) * sampleInterval
        }

        let fraction = max(0.0, min(1.0, (currentTime - lastSampleTime) / sampleInterval))
        return CGFloat(fraction)
    }

    private func makeSample(for normalized: CGFloat) -> CompactWaveSample {
        let silenceThreshold: CGFloat = WhisperBoostSettings.isEnabled() ? 0.022 : 0.038
        let minH: CGFloat = 2.2
        let maxH: CGFloat = TF.compactIndicatorWaveMaxHeight

        guard normalized > silenceThreshold else {
            return CompactWaveSample(height: minH, energy: 0, isActive: false)
        }
        let effective = (normalized - silenceThreshold) / (1.0 - silenceThreshold)
        // Compressively boost low-to-mid voice so natural speech looks lively and expressive.
        let dynamicGain = min(1.0, pow(effective, 0.72) * 1.05)
        let barHeight = minH + dynamicGain * (maxH - minH)
        return CompactWaveSample(
            height: min(maxH, max(minH + 0.8, barHeight)),
            energy: dynamicGain,
            isActive: true
        )
    }

    func reset() {
        samples.removeAll()
        lastSampleTime = 0
        smoothedLevel = 0
    }
}

/// High-density, silky macOS audio waveform indicator for the floating recording bar.
///
/// Renders fine `1.5pt` bars spaced `2.8pt` apart inside a `Canvas` driven at
/// display refresh rate (`60/120Hz`):
/// - Asymmetric attack/release + 3-point spatial ribbon smoothing for organic motion
/// - Subtle traveling harmonic wave during speech and soft breathing when idle
/// - Smooth alpha feathering at both edges so bars materialize and dissolve cleanly
struct CompactAudioIndicator: View {

    let meter: AudioLevelMeter
    var theme: RecordingTheme = .dark
    /// Recording has ended: keep the track scrolling with silence so the wave
    /// drains smoothly away instead of freezing mid-frame.
    var isSettling: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var history = CompactAudioHistoryModel()

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                let fraction = history.update(currentTime: time, level: isSettling ? 0 : meter.current)

                let barWidth: CGFloat = 1.5
                let minHeight: CGFloat = 2.2
                let maxHeight: CGFloat = TF.compactIndicatorWaveMaxHeight
                let pitch: CGFloat = 2.8 // 1.5pt crisp bar + 1.3pt breathing gap

                guard size.width >= barWidth else { return }

                let rightEdge = size.width - barWidth - fraction * pitch
                let totalColumns = Int(ceil((size.width + pitch) / pitch)) + 2
                let featherWidth = max(14.0, size.width * 0.14)

                let activeBaseColor = theme == .light ? TF.floatingTextLight : TF.compactIndicatorActive
                let inactiveBaseColor = theme == .light ? TF.compactIndicatorInactiveLight : TF.compactIndicatorInactive

                let samples = history.samples
                let sampleCount = samples.count

                for i in 0..<totalColumns {
                    let x = rightEdge - CGFloat(i) * pitch
                    guard x >= -barWidth && x <= size.width else { continue }

                    // Smooth cubic feathering near the left and right capsule boundaries.
                    let distFromLeft = max(0, x + barWidth * 0.5)
                    let distFromRight = max(0, size.width - (x + barWidth * 0.5))
                    let edgeFactor = min(1.0, min(distFromLeft, distFromRight) / featherWidth)
                    let edgeAlpha = edgeFactor * edgeFactor * (3.0 - 2.0 * edgeFactor)
                    guard edgeAlpha > 0.01 else { continue }

                    let barHeight: CGFloat
                    let barColor: Color

                    if i < sampleCount {
                        let current = samples[i]
                        // 3-point spatial ribbon smoothing keeps adjacent bars flowing organically.
                        let prevH = i > 0 ? samples[i - 1].height : current.height
                        let nextH = (i + 1) < sampleCount ? samples[i + 1].height : current.height
                        var blended = prevH * 0.20 + current.height * 0.60 + nextH * 0.20

                        if !reduceMotion {
                            if current.isActive {
                                let wave = CGFloat(sin(time * 8.5 - Double(i) * 0.52))
                                blended += wave * (0.9 + current.energy * 1.4)
                            } else {
                                // Gentle alive shimmer across the quiet track.
                                let breath = CGFloat(sin(time * 3.2 - Double(i) * 0.35)) * 0.45
                                blended = minHeight + max(0, breath)
                            }
                        }

                        barHeight = min(maxHeight, max(minHeight, blended))
                        if current.isActive {
                            let energyOpacity = 0.58 + 0.42 * current.energy
                            barColor = activeBaseColor.opacity(energyOpacity * edgeAlpha)
                        } else {
                            barColor = inactiveBaseColor.opacity(edgeAlpha)
                        }
                    } else {
                        let idleHeight: CGFloat
                        if reduceMotion {
                            idleHeight = minHeight
                        } else {
                            let breath = CGFloat(sin(time * 3.2 - Double(i) * 0.35)) * 0.45
                            idleHeight = minHeight + max(0, breath)
                        }
                        barHeight = idleHeight
                        barColor = inactiveBaseColor.opacity(edgeAlpha)
                    }

                    let y = (size.height - barHeight) / 2
                    let rect = CGRect(x: x, y: y, width: barWidth, height: barHeight)
                    let path = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                    context.fill(path, with: .color(barColor))
                }
            }
        }
        .frame(height: TF.compactIndicatorHeight)
        .onDisappear {
            history.reset()
        }
    }
}
