import SwiftUI

/// Rolling high-frequency acoustic energy field for the immersive 3D right-to-left waveform.
///
/// Tracks sub-pixel scrolling speech energy so sound enters immediately at the
/// right edge with bright luminance and full height, while pauses drop crisply
/// back to a dark, ultra-thin resting state.
@MainActor
private final class CompactAudioHistoryModel {
    var energies: [CGFloat] = []
    var lastSampleTime: TimeInterval = 0
    var smoothedLevel: CGFloat = 0
    var activePresence: CGFloat = 0

    /// ~28 samples/sec for silky right-to-left acoustic travel.
    let sampleInterval: TimeInterval = 0.036
    let maxSamples: Int = 110

    func update(currentTime: TimeInterval, level: Float) -> CGFloat {
        if lastSampleTime == 0 {
            lastSampleTime = currentTime
        }

        let raw = max(0.0, min(1.0, CGFloat(level)))
        let silenceThreshold: CGFloat = WhisperBoostSettings.isEnabled() ? 0.022 : 0.042
        let normalizedVoice: CGFloat
        if raw <= silenceThreshold {
            normalizedVoice = 0
        } else {
            let effective = (raw - silenceThreshold) / (1.0 - silenceThreshold)
            // Snappy curve for vivid speech dynamics while keeping silence strictly 0.
            normalizedVoice = min(1.0, pow(effective, 0.65) * 1.15)
        }

        // Fast attack catches consonants immediately; prompt release returns cleanly to dark rest.
        let levelAlpha: CGFloat = normalizedVoice > smoothedLevel ? 0.80 : 0.30
        smoothedLevel += (normalizedVoice - smoothedLevel) * levelAlpha
        if smoothedLevel < 0.012 { smoothedLevel = 0 }

        // Smooth ambient glow envelope for the whole-capsule immersion wash.
        let presenceAlpha: CGFloat = smoothedLevel > activePresence ? 0.32 : 0.12
        activePresence += (smoothedLevel - activePresence) * presenceAlpha
        if activePresence < 0.008 { activePresence = 0 }

        let elapsed = currentTime - lastSampleTime
        if elapsed >= sampleInterval {
            let steps = Int(elapsed / sampleInterval)
            let clampedSteps = min(steps, 14)
            for step in 0..<clampedSteps {
                let sampleVal = step == 0 ? smoothedLevel : smoothedLevel * pow(0.78, CGFloat(step))
                energies.insert(sampleVal < 0.012 ? 0 : sampleVal, at: 0)
                if energies.count > maxSamples {
                    energies.removeLast()
                }
            }
            lastSampleTime += Double(steps) * sampleInterval
        }

        return max(0.0, min(1.0, CGFloat((currentTime - lastSampleTime) / sampleInterval)))
    }

    /// Sub-pixel linearly interpolated local voice energy at normalized position
    /// `u` (`0` = left edge of wave lane, `1` = right edge where new speech enters).
    nonisolated static func energy(
        in energies: [CGFloat],
        liveLevel: CGFloat,
        at u: CGFloat,
        fraction: CGFloat,
        spanSamples: CGFloat
    ) -> CGFloat {
        let pos = (1.0 - u) * spanSamples - fraction
        if pos <= 0 {
            guard let newest = energies.first else { return liveLevel }
            let t = max(0, min(1, 1.0 + pos))
            return newest + (liveLevel - newest) * t
        }
        guard !energies.isEmpty else { return 0 }
        let idx0 = Int(floor(pos))
        let frac = pos - CGFloat(idx0)
        let e0 = idx0 < energies.count ? energies[idx0] : 0
        let e1 = (idx0 + 1) < energies.count ? energies[idx0 + 1] : 0
        return e0 + (e1 - e0) * frac
    }

    func reset() {
        energies.removeAll()
        lastSampleTime = 0
        smoothedLevel = 0
        activePresence = 0
    }
}

/// Immersive full-capsule 3D luminous ribbon & crystal filament audio waveform.
///
/// Key refinements:
/// - **Edge-to-edge capsule immersion**: ambient diffuse light fills the entire
///   capsule glass seamlessly (clipped only by the outer pill), eliminating any
///   inner rectangular seam between dark glass and light bloom.
/// - **High dark-vs-bright contrast**: silent segments stay razor-thin (`1.2pt`),
///   dark, and bloom-free; speaking segments ignite from deep sapphire → electric
///   cobalt → crystal ice-white with clear 3D foreground/background separation.
/// - **True right-to-left transport**: audio enters at full amplitude and brightness
///   from the right edge and scrolls smoothly leftward with crisp 3pt filament pitch.
struct CompactAudioIndicator: View {

    let meter: AudioLevelMeter
    var theme: RecordingTheme = .dark
    /// Recording has ended: feed silence so active packets scroll off cleanly.
    var isSettling: Bool = false
    /// Horizontal safe insets kept clear for floating finish/cancel controls while
    /// the ambient diffuse glow still spans the full capsule edge-to-edge.
    var leadingInset: CGFloat = 10
    var trailingInset: CGFloat = 10
    /// Vertical center of the wave lane within the canvas (`0.5` for 24pt pill,
    /// `0.75` for 48pt expanded live-transcript pill so diffuse light bleeds seamlessly).
    var verticalBaselineRatio: CGFloat = 0.5
    var waveLaneHeight: CGFloat = TF.compactIndicatorHeight

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var history = CompactAudioHistoryModel()

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                let fraction = history.update(currentTime: time, level: isSettling ? 0 : meter.current)

                guard size.width >= 20, size.height >= 8 else { return }

                let midY = size.height * verticalBaselineRatio
                // Keep peaks slightly inside the wave lane so glow never clips flat at edges.
                let effectiveLaneHeight = min(size.height, waveLaneHeight)
                let maxHalfH = max(3.5, (effectiveLaneHeight - 5.0) * 0.5)
                let energies = history.energies
                let liveLevel = history.smoothedLevel
                let presence = history.activePresence
                let phaseTime = reduceMotion ? 0.0 : time
                let isLight = (theme == .light)

                let laneStart = min(size.width * 0.35, max(4, leadingInset))
                let laneEnd = max(laneStart + 12, size.width - min(size.width * 0.35, max(4, trailingInset)))
                let laneWidth = laneEnd - laneStart

                // Crisper 3.0pt filament spacing gives clear dark negative space so
                // foreground crystal needles pop with strong 3D sculptural relief.
                let barWidth: CGFloat = 1.25
                let pitch: CGFloat = 3.0
                let spanSamples: CGFloat = max(14, laneWidth / pitch)

                // Flat-plateau horizontal fade: 1.0 across the middle 88%, gentle 6% fade
                // only at the very ends of the wave lane so sound enters full-size on the right.
                func laneFade(_ u: CGFloat) -> CGFloat {
                    let margin: CGFloat = 0.06
                    if u < margin {
                        let t = max(0, u / margin)
                        return t * t * (3.0 - 2.0 * t)
                    }
                    if u > 1.0 - margin {
                        let t = max(0, (1.0 - u) / margin)
                        return t * t * (3.0 - 2.0 * t)
                    }
                    return 1.0
                }

                func localEnergy(_ u: CGFloat) -> CGFloat {
                    CompactAudioHistoryModel.energy(
                        in: energies,
                        liveLevel: liveLevel,
                        at: u,
                        fraction: fraction,
                        spanSamples: spanSamples
                    )
                }

                // ── LAYER 0: Full-Capsule Immersive Ambient Wash (Zero Box Seam) ──
                // Illuminates the entire capsule interior from within when speaking,
                // fading completely to calm obsidian dark during silence.
                if presence > 0.015 {
                    let washStrength = Double(min(1.0, pow(presence, 0.85)))
                    let fullRect = CGRect(origin: .zero, size: size)
                    let center = CGPoint(x: size.width * 0.56, y: midY)
                    let washShading = GraphicsContext.Shading.radialGradient(
                        Gradient(colors: isLight ? [
                            Color(red: 0.08, green: 0.48, blue: 1.00).opacity(0.16 * washStrength),
                            Color(red: 0.05, green: 0.36, blue: 0.94).opacity(0.07 * washStrength),
                            Color.clear,
                        ] : [
                            Color(red: 0.14, green: 0.50, blue: 1.00).opacity(0.28 * washStrength),
                            Color(red: 0.06, green: 0.28, blue: 0.86).opacity(0.13 * washStrength),
                            Color.clear,
                        ]),
                        center: center,
                        startRadius: 0,
                        endRadius: size.width * 0.62
                    )
                    context.fill(Path(fullRect), with: washShading)
                }

                // Pre-sample the wave lane for depth ribbons and localized packet glow.
                let ribbonSteps = 48
                var frontTop: [CGPoint] = []
                var frontBot: [CGPoint] = []
                var backTop: [CGPoint] = []
                var backBot: [CGPoint] = []
                var stepEnergies: [CGFloat] = []
                frontTop.reserveCapacity(ribbonSteps + 1)
                frontBot.reserveCapacity(ribbonSteps + 1)
                backTop.reserveCapacity(ribbonSteps + 1)
                backBot.reserveCapacity(ribbonSteps + 1)
                stepEnergies.reserveCapacity(ribbonSteps + 1)

                func spineOffset(_ u: CGFloat, energy e: CGFloat) -> CGFloat {
                    guard !reduceMotion, e > 0.03 else { return 0 }
                    let w1 = sin(Double(u) * 3.0 * .pi + phaseTime * 3.6)
                    let w2 = cos(Double(u) * 5.2 * .pi - phaseTime * 2.1)
                    return CGFloat(w1 * 0.65 + w2 * 0.35) * maxHalfH * 0.18 * e * laneFade(u)
                }

                func frontHalfHeight(_ u: CGFloat, energy e: CGFloat) -> CGFloat {
                    guard e > 0.025 else { return 0 }
                    let organic = reduceMotion
                        ? 1.0
                        : CGFloat(0.78 + 0.22 * sin(Double(u) * 5.4 * .pi + phaseTime * 5.0))
                    return min(maxHalfH, (1.0 + (maxHalfH - 1.0) * pow(e, 0.88) * organic) * laneFade(u))
                }

                func backHalfHeight(_ u: CGFloat, energy e: CGFloat) -> CGFloat {
                    guard e > 0.025 else { return 0 }
                    let counter = reduceMotion
                        ? 0.72
                        : CGFloat(0.58 + 0.42 * sin(Double(u) * 4.4 * .pi - phaseTime * 3.3 + 1.4))
                    return min(maxHalfH * 0.82, (0.8 + (maxHalfH * 0.78) * pow(e, 0.92) * counter) * laneFade(u))
                }

                for s in 0...ribbonSteps {
                    let u = CGFloat(s) / CGFloat(ribbonSteps)
                    let x = laneStart + u * laneWidth
                    let e = localEnergy(u)
                    let eBack = localEnergy(min(1.0, u + 0.032))
                    stepEnergies.append(e)

                    let spine = spineOffset(u, energy: e)
                    let fH = frontHalfHeight(u, energy: e)
                    let bH = backHalfHeight(u, energy: eBack)

                    frontTop.append(CGPoint(x: x, y: midY + spine - fH))
                    frontBot.append(CGPoint(x: x, y: midY + spine + fH))
                    backTop.append(CGPoint(x: x, y: midY - spine * 0.85 - bH))
                    backBot.append(CGPoint(x: x, y: midY - spine * 0.85 + bH))
                }

                // ── LAYER 1: Traveling Packet Volumetric Glow (Active Speech Only) ──
                // Soft elliptical glow blobs riding each active voice packet — zero blur
                // clipping against edges and completely dark during silence.
                for s in stride(from: 1, to: ribbonSteps, by: 3) {
                    let e = stepEnergies[s]
                    guard e > 0.06 else { continue }
                    let u = CGFloat(s) / CGFloat(ribbonSteps)
                    let x = laneStart + u * laneWidth
                    let strength = Double(laneFade(u) * pow(e, 1.25))
                    let glowRadius = max(10, maxHalfH * (1.2 + 0.8 * e))
                    let center = CGPoint(x: x, y: midY + spineOffset(u, energy: e) * 0.5)
                    let blobRect = CGRect(
                        x: center.x - glowRadius,
                        y: center.y - glowRadius,
                        width: glowRadius * 2,
                        height: glowRadius * 2
                    )
                    let blobShading = GraphicsContext.Shading.radialGradient(
                        Gradient(colors: isLight ? [
                            Color(red: 0.06, green: 0.46, blue: 0.98).opacity(0.24 * strength),
                            Color.clear,
                        ] : [
                            Color(red: 0.22, green: 0.64, blue: 1.00).opacity(0.36 * strength),
                            Color(red: 0.08, green: 0.34, blue: 0.94).opacity(0.14 * strength),
                            Color.clear,
                        ]),
                        center: center,
                        startRadius: 0,
                        endRadius: glowRadius
                    )
                    context.fill(Path(ellipseIn: blobRect), with: blobShading)
                }

                // ── LAYER 2: Deep Background 3D Parallax Ribbon (Darker Indigo Depth) ──
                // Intentionally darker & deeper than foreground filaments to create true
                // 3D depth separation rather than washing out contrast.
                for s in 0..<ribbonSteps {
                    let e = max(stepEnergies[s], stepEnergies[s + 1])
                    guard e > 0.04 else { continue }
                    let uMid = (CGFloat(s) + 0.5) / CGFloat(ribbonSteps)
                    let fade = laneFade(uMid)
                    let depthAlpha = Double(fade * pow(e, 1.15))

                    var backQuad = Path()
                    backQuad.move(to: backTop[s])
                    backQuad.addLine(to: backTop[s + 1])
                    backQuad.addLine(to: backBot[s + 1])
                    backQuad.addLine(to: backBot[s])
                    backQuad.closeSubpath()

                    let backColor = isLight
                        ? Color(red: 0.06, green: 0.32, blue: 0.86).opacity(0.18 * depthAlpha)
                        : Color(red: 0.09, green: 0.32, blue: 0.92).opacity(0.34 * depthAlpha)
                    context.fill(backQuad, with: .color(backColor))

                    var frontQuad = Path()
                    frontQuad.move(to: frontTop[s])
                    frontQuad.addLine(to: frontTop[s + 1])
                    frontQuad.addLine(to: frontBot[s + 1])
                    frontQuad.addLine(to: frontBot[s])
                    frontQuad.closeSubpath()

                    let frontColor = isLight
                        ? Color(red: 0.14, green: 0.52, blue: 1.00).opacity(0.14 * depthAlpha)
                        : Color(red: 0.24, green: 0.62, blue: 1.00).opacity(0.22 * depthAlpha)
                    context.fill(frontQuad, with: .color(frontColor))
                }

                // ── LAYER 3: Sculpted 3D Crystal Filaments (Sharp Dark ↔ Bright Contrast) ──
                let columnCount = Int(ceil((laneWidth + pitch) / pitch)) + 1
                let rightOrigin = laneEnd - barWidth - fraction * pitch

                for i in 0..<columnCount {
                    let x = rightOrigin - CGFloat(i) * pitch
                    guard x >= laneStart - barWidth && x <= laneEnd else { continue }

                    let u = max(0, min(1, (x + barWidth * 0.5 - laneStart) / laneWidth))
                    let fade = laneFade(u)
                    guard fade > 0.02 else { continue }

                    let e = localEnergy(u)

                    if e <= 0.03 {
                        // Silent rest: ultra-thin, dark, calm micro-dot — zero heaviness.
                        let restSize: CGFloat = 1.25
                        let rect = CGRect(
                            x: x,
                            y: midY - restSize * 0.5,
                            width: barWidth,
                            height: restSize
                        )
                        let quietAlpha = Double(fade) * (isLight ? 0.16 : 0.13)
                        let quietColor = isLight
                            ? Color.black.opacity(quietAlpha)
                            : Color(red: 0.55, green: 0.72, blue: 0.96).opacity(quietAlpha)
                        context.fill(Path(roundedRect: rect, cornerRadius: barWidth * 0.5), with: .color(quietColor))
                        continue
                    }

                    // Active speech filament: tall, vivid, cylindrical 3D specular shading
                    // (bright ice-white center core tapering to electric cobalt tips).
                    let eBack = localEnergy(min(1.0, u + 0.032))
                    let cy = midY + spineOffset(u, energy: e)
                    let fH = frontHalfHeight(u, energy: e)
                    let bH = backHalfHeight(u, energy: eBack) * 0.70
                    let halfH = max(1.6, max(fH, bH))

                    let asym: CGFloat = reduceMotion
                        ? 1.0
                        : CGFloat(1.0 + 0.14 * sin(Double(u) * 6.8 * .pi + phaseTime * 5.2))
                    let laneMinY = max(1.5, midY - effectiveLaneHeight * 0.5 + 1.5)
                    let laneMaxY = min(size.height - 1.5, midY + effectiveLaneHeight * 0.5 - 1.5)
                    let topY = max(laneMinY, cy - halfH * asym)
                    let botY = min(laneMaxY, cy + halfH * (2.0 - asym))
                    let barHeight = max(2.2, botY - topY)

                    // Dramatic brightness ramp: soft voice is deep sapphire, loud voice flashes crystal white.
                    let lum = Double(min(1.0, pow(e, 0.78)))
                    let alpha = Double(fade) * (0.28 + 0.72 * lum)
                    let tipAlpha = alpha * (0.45 + 0.45 * lum)

                    let barRect = CGRect(x: x, y: topY, width: barWidth, height: barHeight)
                    let barPath = Path(roundedRect: barRect, cornerRadius: barWidth * 0.5)

                    let filamentShading = GraphicsContext.Shading.linearGradient(
                        Gradient(colors: isLight ? [
                            Color(red: 0.02, green: 0.30, blue: 0.86).opacity(tipAlpha),
                            Color(red: 0.10, green: 0.56, blue: 1.00).opacity(alpha),
                            Color(red: 0.02, green: 0.30, blue: 0.86).opacity(tipAlpha),
                        ] : [
                            Color(red: 0.24, green: 0.60, blue: 1.00).opacity(tipAlpha),
                            Color(
                                red: 0.55 + 0.45 * lum,
                                green: 0.82 + 0.18 * lum,
                                blue: 1.00
                            ).opacity(alpha),
                            Color(red: 0.24, green: 0.60, blue: 1.00).opacity(tipAlpha),
                        ]),
                        startPoint: CGPoint(x: x, y: topY),
                        endPoint: CGPoint(x: x, y: botY)
                    )
                    context.fill(barPath, with: filamentShading)
                }

                // ── LAYER 4: Specular 3D Crest Thread (Ignites Only on Active Peaks) ──
                for s in 0..<ribbonSteps {
                    let e = max(stepEnergies[s], stepEnergies[s + 1])
                    guard e > 0.08 else { continue }
                    let uMid = (CGFloat(s) + 0.5) / CGFloat(ribbonSteps)
                    let fade = laneFade(uMid)
                    let crestAlpha = Double(fade * pow(e, 1.35))

                    var segTop = Path()
                    segTop.move(to: frontTop[s])
                    segTop.addLine(to: frontTop[s + 1])

                    var segBack = Path()
                    segBack.move(to: backBot[s])
                    segBack.addLine(to: backBot[s + 1])

                    let topColor = isLight
                        ? Color(red: 0.02, green: 0.44, blue: 1.00).opacity(0.75 * crestAlpha)
                        : Color.white.opacity(0.88 * crestAlpha)
                    let backColor = isLight
                        ? Color(red: 0.06, green: 0.36, blue: 0.92).opacity(0.38 * crestAlpha)
                        : Color(red: 0.36, green: 0.74, blue: 1.00).opacity(0.55 * crestAlpha)

                    context.stroke(segTop, with: .color(topColor), style: StrokeStyle(lineWidth: 0.85, lineCap: .round))
                    context.stroke(segBack, with: .color(backColor), style: StrokeStyle(lineWidth: 0.60, lineCap: .round))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear {
            history.reset()
        }
    }
}
