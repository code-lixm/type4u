import SwiftUI

/// Rolling high-frequency acoustic energy field for the 3D twisted-ribbon waveform.
///
/// Tracks sub-pixel scrolling speech energy right-to-left so active speech enters
/// brightly at full 3D amplitude on the right while silent gaps settle immediately
/// into a calm, dim, ultra-thin resting thread.
@MainActor
private final class CompactAudioHistoryModel {
    var energies: [CGFloat] = []
    var lastSampleTime: TimeInterval = 0
    var smoothedLevel: CGFloat = 0
    var activePresence: CGFloat = 0

    /// ~30 samples/sec for silky right-to-left wave transport at 60/120Hz.
    let sampleInterval: TimeInterval = 0.033
    let maxSamples: Int = 128

    func update(currentTime: TimeInterval, level: Float) -> CGFloat {
        if lastSampleTime == 0 {
            lastSampleTime = currentTime
        }

        let raw = max(0.0, min(1.0, CGFloat(level)))
        let silenceThreshold: CGFloat = WhisperBoostSettings.isEnabled() ? 0.022 : 0.040
        let normalizedVoice: CGFloat
        if raw <= silenceThreshold {
            normalizedVoice = 0
        } else {
            let effective = (raw - silenceThreshold) / (1.0 - silenceThreshold)
            // Responsive perceptual curve so natural voice reaches full 3D height cleanly.
            normalizedVoice = min(1.0, pow(effective, 0.62) * 1.18)
        }

        // Crisp attack captures plosives on arrival; smooth release returns cleanly to dark rest.
        let levelAlpha: CGFloat = normalizedVoice > smoothedLevel ? 0.82 : 0.28
        smoothedLevel += (normalizedVoice - smoothedLevel) * levelAlpha
        if smoothedLevel < 0.012 { smoothedLevel = 0 }

        let presenceAlpha: CGFloat = smoothedLevel > activePresence ? 0.36 : 0.14
        activePresence += (smoothedLevel - activePresence) * presenceAlpha
        if activePresence < 0.008 { activePresence = 0 }

        let elapsed = currentTime - lastSampleTime
        if elapsed >= sampleInterval {
            let steps = Int(elapsed / sampleInterval)
            let clampedSteps = min(steps, 14)
            for step in 0..<clampedSteps {
                let sampleVal = step == 0 ? smoothedLevel : smoothedLevel * pow(0.80, CGFloat(step))
                energies.insert(sampleVal < 0.012 ? 0 : sampleVal, at: 0)
                if energies.count > maxSamples {
                    energies.removeLast()
                }
            }
            lastSampleTime += Double(steps) * sampleInterval
        }

        return max(0.0, min(1.0, CGFloat((currentTime - lastSampleTime) / sampleInterval)))
    }

    /// Sub-pixel linearly interpolated local voice energy at normalized lane position
    /// `u` (`0` = left edge, `1` = right edge where new speech enters).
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

/// 3D Twisted-Ribbon Acoustic Waveform matching the Type4U Hero showcase.
///
/// Reconstructs genuine 3D helical depth using crossing wave surfaces:
/// 1. **Back Translucent Ribbon**: a phase-lagged cobalt-cyan translucent surface
///    with soft dimmer vertical depth filaments weaving behind the primary wave.
/// 2. **Concentrated Volumetric Bloom**: GPU-blurred electric-blue glow hugging
///    only active speech crests (zero rectangular box seam, zero glow in silence).
/// 3. **Front 3D Twisted Ribbon Filaments**: dense `1.05pt` vertical crystal needles
///    (`2.15pt` pitch) spanning **between two crossing curves `yLead(u)` and `yTrail(u)`**.
///    Where `yLead` and `yTrail` intersect, the ribbon pinches into a crisp 3D twist
///    node; between intersections, each needle lights up with a directional specular
///    gradient from radiant pure white at `yLead` to translucent sky-blue at `yTrail`,
///    naturally flipping top↔bottom across each twist!
/// 4. **Specular Leading-Edge Bead**: subtle luminous highlight accenting the bright
///    `yLead` crest tips so the twisted 3D contour pops off the dark glass.
/// Selects screen-aware waveform geometry & visual character so the physical
/// MacBook notch wing, external-monitor floating pill, and bottom compact bar
/// each match their hardware surroundings.
enum WaveformPresentationStyle: Equatable, Sendable {
    /// Bottom compact capsule: balanced right-to-left 3D twisted ribbon.
    case standardCapsule
    /// Physical MacBook notch right wing: crisp high-contrast zero-haze pulse
    /// filaments on pure black so the island fuses seamlessly with the hardware notch.
    case notchWing
    /// External non-notched monitor floating pill: wide cinematic 3D Möbius
    /// double-ribbon spanning the full unobstructed horizontal capsule.
    case externalFloatingWide
}

struct CompactAudioIndicator: View {

    let meter: AudioLevelMeter
    var theme: RecordingTheme = .dark
    /// Recording has ended: feed silence so active packets scroll cleanly off to the left.
    var isSettling: Bool = false
    /// Horizontal safe insets kept clear for floating finish/cancel buttons while
    /// the ambient glow still spans edge-to-edge inside the outer glass pill.
    var leadingInset: CGFloat = 10
    var trailingInset: CGFloat = 10
    /// Vertical center of the wave lane within the canvas (`0.5` for 24pt pill,
    /// `0.75` for 48pt expanded live-transcript pill).
    var verticalBaselineRatio: CGFloat = 0.5
    var waveLaneHeight: CGFloat = TF.compactIndicatorHeight
    /// Visual style adapted to the hosting surface (bottom capsule / notch wing / external pill).
    var presentationStyle: WaveformPresentationStyle = .standardCapsule

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var history = CompactAudioHistoryModel()

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                let fraction = history.update(currentTime: time, level: isSettling ? 0 : meter.current)

                guard size.width >= 20, size.height >= 8 else { return }

                let whisperBoosting = AdaptiveWhisperGainController.shared.isCurrentlyBoosting
                switch presentationStyle {
                case .notchWing:
                    Self.drawNotchWingWaveform(
                        in: &context,
                        size: size,
                        energies: history.energies,
                        liveLevel: history.smoothedLevel,
                        fraction: fraction,
                        time: reduceMotion ? 0 : time,
                        reduceMotion: reduceMotion,
                        leadingInset: leadingInset,
                        trailingInset: trailingInset,
                        verticalBaselineRatio: verticalBaselineRatio,
                        waveLaneHeight: waveLaneHeight,
                        whisperBoosting: whisperBoosting
                    )
                case .standardCapsule, .externalFloatingWide:
                    Self.drawTwisted3DWaveform(
                        in: &context,
                        size: size,
                        energies: history.energies,
                        liveLevel: history.smoothedLevel,
                        fraction: fraction,
                        time: reduceMotion ? 0 : time,
                        isLight: theme == .light,
                        reduceMotion: reduceMotion,
                        leadingInset: leadingInset,
                        trailingInset: trailingInset,
                        verticalBaselineRatio: verticalBaselineRatio,
                        waveLaneHeight: waveLaneHeight,
                        isWideExternal: presentationStyle == .externalFloatingWide,
                        whisperBoosting: whisperBoosting
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear {
            history.reset()
        }
    }

    /// Pure stateless renderer for the 3D twisted-ribbon waveform so both live
    /// `Canvas` playback and visual verification snapshots share identical math.
    /// Crisp zero-haze symmetrical pulse filaments engineered specifically for the
    /// pure-black physical MacBook notch wing (no grey ambient spill against the hardware notch).
    nonisolated static func drawNotchWingWaveform(
        in context: inout GraphicsContext,
        size: CGSize,
        energies: [CGFloat],
        liveLevel: CGFloat,
        fraction: CGFloat,
        time: TimeInterval,
        reduceMotion: Bool,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        verticalBaselineRatio: CGFloat,
        waveLaneHeight: CGFloat,
        whisperBoosting: Bool
    ) {
        let midY = size.height * verticalBaselineRatio
        let effectiveLaneH = min(size.height, waveLaneHeight)
        let maxHalfH = max(3.5, (effectiveLaneH - 4.0) * 0.5)

        let laneStart = max(2.0, leadingInset)
        let laneEnd = max(laneStart + 16.0, size.width - max(2.0, trailingInset))
        let laneWidth = laneEnd - laneStart

        let barWidth: CGFloat = 1.45
        let pitch: CGFloat = 3.05
        let count = max(10, Int(floor((laneWidth + pitch - barWidth) / pitch)))
        let totalW = CGFloat(count - 1) * pitch + barWidth
        let startX = laneStart + (laneWidth - totalW) * 0.5
        let spanSamples: CGFloat = CGFloat(max(14, count))

        for i in 0..<count {
            let u = count > 1 ? CGFloat(i) / CGFloat(count - 1) : 0.5
            let x = startX + CGFloat(i) * pitch

            // Smooth raised-edge taper so bars grow cleanly out from the notch edge
            // and taper gracefully toward the rounded outer wing corner.
            let edgeEnvelope = pow(sin(max(0, min(1, u)) * CGFloat.pi), 0.55)
            // Recent energy travels cleanly from left (notch side) outward or right-to-left;
            // blend local sample with crisp harmonic resonance for lively hardware-grade motion.
            let localE = CompactAudioHistoryModel.energy(
                in: energies,
                liveLevel: liveLevel,
                at: u,
                fraction: fraction,
                spanSamples: spanSamples
            )
            let harmonic: CGFloat = reduceMotion
                ? 0.85
                : CGFloat(0.68 + 0.32 * sin(Double(u) * 5.2 * .pi - time * 6.8))
            let e = min(1.0, localE * (0.72 + 0.28 * harmonic))

            if e <= 0.03 {
                let dotH: CGFloat = 1.6
                let dotRect = CGRect(x: x, y: midY - dotH * 0.5, width: barWidth, height: dotH)
                let quietAlpha = Double(edgeEnvelope) * 0.22
                context.fill(
                    Path(roundedRect: dotRect, cornerRadius: barWidth * 0.5),
                    with: .color(Color(red: 0.62, green: 0.80, blue: 1.0).opacity(quietAlpha))
                )
                continue
            }

            let halfH = max(1.8, maxHalfH * e * edgeEnvelope)
            let barRect = CGRect(x: x, y: midY - halfH, width: barWidth, height: halfH * 2.0)
            let barPath = Path(roundedRect: barRect, cornerRadius: barWidth * 0.5)
            let lum = Double(min(1.0, pow(e, 0.72)))
            let alpha = Double(edgeEnvelope) * (0.58 + 0.42 * lum)

            // Crisp specular core: bright pure-white center tapering to sky-blue (or aurora-cyan
            // when smart whisper boost is actively amplifying quiet speech).
            let tipColor = whisperBoosting
                ? Color(red: 0.20, green: 0.90, blue: 0.86).opacity(alpha * 0.82)
                : Color(red: 0.22, green: 0.64, blue: 1.00).opacity(alpha * 0.84)
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(stops: [
                    .init(color: tipColor, location: 0.0),
                    .init(color: Color.white.opacity(alpha), location: 0.5),
                    .init(color: tipColor, location: 1.0),
                ]),
                startPoint: CGPoint(x: x, y: midY - halfH),
                endPoint: CGPoint(x: x, y: midY + halfH)
            )
            context.fill(barPath, with: shading)
        }
    }

    /// Pure stateless renderer for the 3D twisted-ribbon waveform so both live
    /// `Canvas` playback and visual verification snapshots share identical math.
    nonisolated static func drawTwisted3DWaveform(
        in context: inout GraphicsContext,
        size: CGSize,
        energies: [CGFloat],
        liveLevel: CGFloat,
        fraction: CGFloat,
        time: TimeInterval,
        isLight: Bool,
        reduceMotion: Bool,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        verticalBaselineRatio: CGFloat,
        waveLaneHeight: CGFloat,
        isWideExternal: Bool = false,
        whisperBoosting: Bool = false
    ) {
        let midY = size.height * verticalBaselineRatio
        let effectiveLaneH = min(size.height, waveLaneHeight)
        let maxHalfH = max(4.0, (effectiveLaneH - (isWideExternal ? 2.0 : 2.6)) * 0.5)

        let maxInsetCap = isWideExternal ? size.width * 0.45 : size.width * 0.28
        let laneStart = max(4.0, min(maxInsetCap, leadingInset))
        let laneEnd = max(laneStart + 14.0, size.width - max(4.0, min(maxInsetCap, trailingInset)))
        let laneWidth = laneEnd - laneStart

        let barWidth: CGFloat = isWideExternal
            ? max(1.10, min(1.45, effectiveLaneH * 0.048))
            : max(0.95, min(1.35, effectiveLaneH * 0.044))
        let pitch: CGFloat = barWidth * (isWideExternal ? 2.02 : 2.08)
        let spanSamples: CGFloat = max(24, min(isWideExternal ? 96 : 72, laneWidth / pitch))

        // Smooth cubic edge feathering only over the outermost 9% on each end so
        // incoming speech blooms immediately on the right and tapers cleanly into fine dots.
        func laneFade(_ u: CGFloat) -> CGFloat {
            let margin: CGFloat = 0.09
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

        func rawLocalEnergy(_ u: CGFloat) -> CGFloat {
            CompactAudioHistoryModel.energy(
                in: energies,
                liveLevel: liveLevel,
                at: max(0, min(1, u)),
                fraction: fraction,
                spanSamples: spanSamples
            )
        }

        // 3-tap spatial ribbon smoothing turns abrupt speech/pause transitions into silky tapers.
        func localEnergy(_ u: CGFloat) -> CGFloat {
            let du: CGFloat = 0.022
            return rawLocalEnergy(u - du) * 0.22
                + rawLocalEnergy(u) * 0.56
                + rawLocalEnergy(u + du) * 0.22
        }

        // Spatial frequency creates sculptural 3D ribbon twists across the lane
        // (wider external-monitor floating pills unfold ~2.8–3.2 full helical twists).
        let cycles: Double = isWideExternal
            ? max(2.4, min(3.2, Double(laneWidth) / 64.0))
            : max(1.8, min(2.6, Double(laneWidth) / 68.0))
        let kFront = cycles * 2.0 * .pi
        let kBack = (cycles * 0.84) * 2.0 * .pi
        let phaseFront = time * 4.4
        let phaseBack = time * 3.1 + 1.15

        // Front twisted ribbon: two crossing curves `yLead` (bright pure-white spine)
        // and `yTrail` (softer translucent blue far edge). Because they are phase-offset
        // by ~1.55 rad, they intersect cleanly multiple times creating true 3D flips!
        func frontRibbonBounds(_ u: CGFloat, energy e: CGFloat) -> (leadY: CGFloat, trailY: CGFloat) {
            let fade = laneFade(u)
            let amp = maxHalfH * e * fade
            guard amp > 0.35 else { return (midY, midY) }

            let xPhase = Double(u) * kFront + phaseFront
            let leadWave = sin(xPhase) * 0.82 + sin(xPhase * 1.65 - 0.5) * 0.18
            let trailWave = sin(xPhase - 1.55) * 0.68 + cos(xPhase * 1.35 + 0.4) * 0.20

            let leadY = midY - amp * CGFloat(leadWave)
            let trailY = midY - amp * 0.86 * CGFloat(trailWave)
            return (leadY, trailY)
        }

        // Secondary background translucent cobalt ribbon weaving at a slightly slower harmonic
        // behind the primary white-crystal filaments for unmistakable 3D depth separation.
        func backRibbonBounds(_ u: CGFloat, energy e: CGFloat) -> (topY: CGFloat, botY: CGFloat) {
            let fade = laneFade(u)
            let amp = maxHalfH * 0.68 * e * fade
            guard amp > 0.35 else { return (midY, midY) }

            let xPhase = Double(u) * kBack + phaseBack
            let edgeA = sin(xPhase + 0.85) * 0.78 + cos(xPhase * 1.4) * 0.16
            let edgeB = sin(xPhase - 1.10) * 0.62 - sin(xPhase * 1.55) * 0.18

            let yA = midY - amp * CGFloat(edgeA)
            let yB = midY - amp * CGFloat(edgeB)
            return (yA, yB)
        }

        let steps = 72
        var frontLeadPts: [CGPoint] = []
        var frontTrailPts: [CGPoint] = []
        var backAPts: [CGPoint] = []
        var backBPts: [CGPoint] = []
        var stepEnergies: [CGFloat] = []
        frontLeadPts.reserveCapacity(steps + 1)
        frontTrailPts.reserveCapacity(steps + 1)
        backAPts.reserveCapacity(steps + 1)
        backBPts.reserveCapacity(steps + 1)
        stepEnergies.reserveCapacity(steps + 1)

        var peakEnergy: CGFloat = 0
        for s in 0...steps {
            let u = CGFloat(s) / CGFloat(steps)
            let x = laneStart + u * laneWidth
            let e = localEnergy(u)
            peakEnergy = max(peakEnergy, e)
            stepEnergies.append(e)

            let f = frontRibbonBounds(u, energy: e)
            let b = backRibbonBounds(u, energy: e)
            frontLeadPts.append(CGPoint(x: x, y: f.leadY))
            frontTrailPts.append(CGPoint(x: x, y: f.trailY))
            backAPts.append(CGPoint(x: x, y: b.topY))
            backBPts.append(CGPoint(x: x, y: b.botY))
        }

        // ── LAYER 1: Concentrated Volumetric Cobalt Glow (Active Speech Only) ──
        if peakEnergy > 0.03 {
            context.drawLayer { glowCtx in
                glowCtx.addFilter(.blur(radius: max(isWideExternal ? 4.2 : 3.2, effectiveLaneH * (isWideExternal ? 0.21 : 0.18))))
                for s in 0..<steps {
                    let e = max(stepEnergies[s], stepEnergies[s + 1])
                    guard e > 0.035 else { continue }
                    let uMid = (CGFloat(s) + 0.5) / CGFloat(steps)
                    let fade = laneFade(uMid)
                    let alpha = Double(fade * pow(e, 1.15))

                    var backQuad = Path()
                    backQuad.move(to: backAPts[s])
                    backQuad.addLine(to: backAPts[s + 1])
                    backQuad.addLine(to: backBPts[s + 1])
                    backQuad.addLine(to: backBPts[s])
                    backQuad.closeSubpath()

                    let backGlow = isLight
                        ? Color(red: 0.06, green: 0.44, blue: 0.98).opacity(0.28 * alpha)
                        : Color(red: 0.16, green: 0.56, blue: 1.00).opacity(0.48 * alpha)
                    glowCtx.fill(backQuad, with: .color(backGlow))

                    var frontQuad = Path()
                    frontQuad.move(to: frontLeadPts[s])
                    frontQuad.addLine(to: frontLeadPts[s + 1])
                    frontQuad.addLine(to: frontTrailPts[s + 1])
                    frontQuad.addLine(to: frontTrailPts[s])
                    frontQuad.closeSubpath()

                    let frontGlow = isLight
                        ? Color(red: 0.12, green: 0.52, blue: 1.00).opacity(0.32 * alpha)
                        : (whisperBoosting
                           ? Color(red: 0.22, green: 0.86, blue: 0.90).opacity(0.56 * alpha)
                           : Color(red: 0.34, green: 0.74, blue: 1.00).opacity((isWideExternal ? 0.60 : 0.54) * alpha))
                    glowCtx.fill(frontQuad, with: .color(frontGlow))
                }
            }
        }

        // ── LAYER 2: Translucent Secondary 3D Silk Ribbon Sheet + Soft Depth Needles ──
        if peakEnergy > 0.03 {
            for s in 0..<steps {
                let e = max(stepEnergies[s], stepEnergies[s + 1])
                guard e > 0.035 else { continue }
                let uMid = (CGFloat(s) + 0.5) / CGFloat(steps)
                let fade = laneFade(uMid)
                let alpha = Double(fade * pow(e, 1.05))

                var backQuad = Path()
                backQuad.move(to: backAPts[s])
                backQuad.addLine(to: backAPts[s + 1])
                backQuad.addLine(to: backBPts[s + 1])
                backQuad.addLine(to: backBPts[s])
                backQuad.closeSubpath()

                let sheetColor = isLight
                    ? Color(red: 0.08, green: 0.46, blue: 0.98).opacity(0.16 * alpha)
                    : Color(red: 0.22, green: 0.62, blue: 1.00).opacity(0.24 * alpha)
                context.fill(backQuad, with: .color(sheetColor))

                // Delicate glowing blue outline along the back translucent ribbon edge.
                var rim = Path()
                rim.move(to: backAPts[s])
                rim.addLine(to: backAPts[s + 1])
                let rimColor = isLight
                    ? Color(red: 0.10, green: 0.52, blue: 1.00).opacity(0.26 * alpha)
                    : Color(red: 0.42, green: 0.78, blue: 1.00).opacity(0.36 * alpha)
                context.stroke(rim, with: .color(rimColor), style: StrokeStyle(lineWidth: 0.75, lineCap: .round))
            }
        }

        // ── LAYER 3: Ultra-Fine 3D Twisted Vertical Crystal Needles ──
        // Both back depth filaments and front white-to-sky-blue specular filaments scroll
        // smoothly right-to-left in lockstep with the incoming audio energy.
        let columnCount = Int(ceil((laneWidth + pitch) / pitch)) + 1
        let rightOrigin = laneEnd - barWidth - fraction * pitch
        let laneMinY = max(1.0, midY - effectiveLaneH * 0.5 + 1.0)
        let laneMaxY = min(size.height - 1.0, midY + effectiveLaneH * 0.5 - 1.0)

        for i in 0..<columnCount {
            let x = rightOrigin - CGFloat(i) * pitch
            guard x >= laneStart - barWidth && x <= laneEnd else { continue }

            let u = max(0, min(1, (x + barWidth * 0.5 - laneStart) / laneWidth))
            let fade = laneFade(u)
            guard fade > 0.02 else { continue }

            let e = localEnergy(u)

            if e <= 0.03 {
                // Silent rest: ultra-fine, dim, calm micro-dot along center axis.
                let dotH = max(1.15, barWidth * 1.1)
                let dotRect = CGRect(x: x, y: midY - dotH * 0.5, width: barWidth, height: dotH)
                let quietAlpha = Double(fade) * (isLight ? 0.16 : 0.14)
                let quietColor = isLight
                    ? Color.black.opacity(quietAlpha)
                    : Color(red: 0.55, green: 0.74, blue: 0.98).opacity(quietAlpha)
                context.fill(Path(roundedRect: dotRect, cornerRadius: barWidth * 0.5), with: .color(quietColor))
                continue
            }

            // 3A. Soft background depth needle (subtle translucent blue layer behind front wave)
            let b = backRibbonBounds(u, energy: e)
            let bTop = max(laneMinY, min(b.topY, b.botY))
            let bBot = min(laneMaxY, max(b.topY, b.botY))
            let bH = bBot - bTop
            if bH > 1.2 {
                let backRect = CGRect(x: x, y: bTop, width: barWidth * 0.92, height: bH)
                let backAlpha = Double(fade) * (0.18 + 0.34 * Double(e))
                let backShading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: isLight ? [
                        Color(red: 0.06, green: 0.44, blue: 0.96).opacity(backAlpha),
                        Color(red: 0.14, green: 0.58, blue: 1.00).opacity(backAlpha * 0.25),
                    ] : [
                        Color(red: 0.36, green: 0.76, blue: 1.00).opacity(backAlpha),
                        Color(red: 0.18, green: 0.52, blue: 1.00).opacity(backAlpha * 0.18),
                    ]),
                    startPoint: CGPoint(x: x, y: max(laneMinY, min(laneMaxY, b.topY))),
                    endPoint: CGPoint(x: x, y: max(laneMinY, min(laneMaxY, b.botY)))
                )
                context.fill(Path(roundedRect: backRect, cornerRadius: barWidth * 0.5), with: backShading)
            }

            // 3B. Front Hero 3D Twisted Crystal Needle spanning strictly yLead -> yTrail!
            // Gradient runs from pure luminous white at `leadY` to soft translucent blue at `trailY`,
            // automatically flipping the white specular ridge top<->bottom at every 3D crossover node.
            let f = frontRibbonBounds(u, energy: e)
            let clampedLeadY = max(laneMinY, min(laneMaxY, f.leadY))
            let clampedTrailY = max(laneMinY, min(laneMaxY, f.trailY))
            let fTop = min(clampedLeadY, clampedTrailY)
            let fBot = max(clampedLeadY, clampedTrailY)
            let minPinchH = max(1.6, barWidth * 1.45)
            let drawTop: CGFloat
            let drawHeight: CGFloat
            if (fBot - fTop) < minPinchH {
                drawTop = (fTop + fBot) * 0.5 - minPinchH * 0.5
                drawHeight = minPinchH
            } else {
                drawTop = fTop
                drawHeight = fBot - fTop
            }

            let lum = Double(min(1.0, pow(e, 0.70)))
            let leadAlpha = Double(fade) * (0.52 + 0.48 * lum)
            let frontRect = CGRect(x: x, y: drawTop, width: barWidth, height: drawHeight)
            let frontPath = Path(roundedRect: frontRect, cornerRadius: barWidth * 0.5)

            let frontShading = GraphicsContext.Shading.linearGradient(
                Gradient(stops: isLight ? [
                    .init(color: Color(red: 0.02, green: 0.30, blue: 0.88).opacity(leadAlpha), location: 0.0),
                    .init(color: Color(red: 0.10, green: 0.54, blue: 1.00).opacity(leadAlpha * 0.78), location: 0.40),
                    .init(color: Color(red: 0.24, green: 0.66, blue: 1.00).opacity(leadAlpha * 0.24), location: 1.0),
                ] : [
                    .init(color: Color.white.opacity(leadAlpha), location: 0.0),
                    .init(color: Color.white.opacity(leadAlpha * 0.96), location: 0.16),
                    .init(color: Color(red: 0.70, green: 0.90, blue: 1.00).opacity(leadAlpha * 0.84), location: 0.36),
                    .init(color: Color(red: 0.28, green: 0.66, blue: 1.00).opacity(leadAlpha * 0.44), location: 0.74),
                    .init(color: Color(red: 0.16, green: 0.48, blue: 0.98).opacity(leadAlpha * 0.12), location: 1.0),
                ]),
                startPoint: CGPoint(x: x, y: clampedLeadY),
                endPoint: CGPoint(x: x, y: clampedTrailY)
            )
            context.fill(frontPath, with: frontShading)
        }
    }
}
