import SwiftUI

/// Shared vector primitives for the SoloLab terminal ghost, reused by `LaunchGhost` and `VoiceGhostView`.
enum TerminalGhostArtwork {
    static func bodyPath(waveAmplitude: CGFloat, phase: Double, animated: Bool) -> Path {
        var outline = Path()
        outline.addArc(
            center: CGPoint(x: 0, y: -7),
            radius: 32,
            startAngle: .degrees(180),
            endAngle: .degrees(360),
            clockwise: false
        )
        outline.addLine(to: CGPoint(x: 32, y: 25))
        for index in 0..<3 {
            let x = 32 - CGFloat(index) * 64 / 3
            let wave = animated ? waveAmplitude * CGFloat(sin(phase * 2 + Double(index) * 2)) : 0
            let end = CGPoint(x: x - 64 / 3, y: index == 2 ? 25 : 32)
            outline.addCurve(
                to: end,
                control1: CGPoint(x: x - 1, y: 40 + wave),
                control2: CGPoint(x: end.x + 1, y: 40 + wave)
            )
        }
        outline.closeSubpath()
        return outline
    }

    static func drawBody(
        in context: inout GraphicsContext,
        waveAmplitude: CGFloat,
        phase: Double,
        animated: Bool,
        edgeColor: Color = DS.Color.ghostEdge,
        edgeOpacity: Double = 1.0
    ) {
        let outline = bodyPath(waveAmplitude: waveAmplitude, phase: phase, animated: animated)
        var edgeContext = context
        edgeContext.opacity *= edgeOpacity
        edgeContext.stroke(
            outline,
            with: .color(edgeColor),
            style: StrokeStyle(lineWidth: 15, lineJoin: .round)
        )
        context.fill(
            outline,
            with: .linearGradient(
                Gradient(colors: [DS.Color.ghostHighlight, DS.Color.ghostBase]),
                startPoint: CGPoint(x: 0, y: -28),
                endPoint: CGPoint(x: 0, y: 35)
            )
        )
        context.stroke(
            outline,
            with: .color(DS.Color.ghostInk),
            style: StrokeStyle(lineWidth: 4, lineJoin: .round)
        )
    }

    static func fourPointStarPath(radius r: CGFloat) -> Path {
        var star = Path()
        star.move(to: CGPoint(x: 0, y: -r))
        for point in [
            CGPoint(x: r, y: 0),
            CGPoint(x: 0, y: r),
            CGPoint(x: -r, y: 0),
            CGPoint(x: 0, y: -r)
        ] {
            star.addQuadCurve(to: point, control: .zero)
        }
        return star
    }

    static func soundArcPath(halfHeight h: CGFloat, side: Double) -> Path {
        var arc = Path()
        arc.move(to: CGPoint(x: 0, y: -h))
        arc.addQuadCurve(to: CGPoint(x: 0, y: h), control: CGPoint(x: h * side, y: 0))
        return arc
    }
}

/// Branded SoloLab terminal ghost mascot for the voice input notch panel.
/// Choreographs all 6 voice states, real-time RMS voice waves & micro-equalizer cursor,
/// automatic idle pause after one-shot settle animations, and Reduce Motion static semantics.
struct VoiceGhostView: View {
    let phase: VoiceInputPhase
    let audioLevel: Float
    let trailingAudioLevel: Float
    let transitionDate: Date

    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var settleExpired = false
    @State private var settleTask: Task<Void, Never>?

    private var isContinuouslyAnimated: Bool {
        switch phase {
        case .preparing, .listening, .finalizing:
            return true
        case .idle, .completed, .copied, .error:
            return false
        }
    }

    private var shouldPauseTimeline: Bool {
        if reduced { return true }
        if isContinuouslyAnimated { return false }
        return settleExpired
    }

    var body: some View {
        TimelineView(.animation(paused: shouldPauseTimeline)) { tick in
            let elapsed: TimeInterval? = reduced ? nil : max(0, tick.date.timeIntervalSince(transitionDate))
            VoiceGhostCanvas(
                phase: phase,
                audioLevel: CGFloat(max(0, min(1, audioLevel))),
                trailingLevel: CGFloat(max(0, min(1, trailingAudioLevel))),
                elapsed: elapsed
            )
        }
        .frame(width: DS.Size.voiceGhost, height: DS.Size.voiceGhost)
        .accessibilityHidden(true)
        .onAppear {
            scheduleSettleWindowIfNeeded()
        }
        .onChange(of: phase) { _, _ in
            scheduleSettleWindowIfNeeded()
        }
        .onChange(of: transitionDate) { _, _ in
            scheduleSettleWindowIfNeeded()
        }
        .onDisappear {
            settleTask?.cancel()
            settleTask = nil
        }
    }

    private func scheduleSettleWindowIfNeeded() {
        settleTask?.cancel()
        settleTask = nil
        if isContinuouslyAnimated || reduced {
            settleExpired = false
            return
        }
        settleExpired = false
        settleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            if !Task.isCancelled {
                settleExpired = true
            }
        }
    }
}

private struct VoiceGhostCanvas: View {
    let phase: VoiceInputPhase
    let audioLevel: CGFloat
    let trailingLevel: CGFloat
    let elapsed: TimeInterval?

    var body: some View {
        Canvas { context, size in
            // Illustration space: 160 × 160 centered at (80, 82), scaled crisply into 84 × 84pt.
            context.scaleBy(x: size.width / 160, y: size.height / 160)
            let animated = elapsed != nil
            let t = elapsed ?? 0
            let cycle = t * .pi * 2 // ~1.0s base period

            var translateX: CGFloat = 80
            var translateY: CGFloat = 84
            var rotationDeg: Double = 0
            var scaleX: CGFloat = 1
            var scaleY: CGFloat = 1
            var waveAmp: CGFloat = 1.5
            var wavePhase: Double = cycle * 0.5
            var edgeColor: Color = DS.Color.ghostEdge
            var edgeOpacity: Double = 0.92

            switch phase {
            case .idle, .preparing:
                if animated {
                    translateY += CGFloat(sin(cycle)) * 2.5
                    edgeOpacity = 0.72 + 0.24 * (0.5 + 0.5 * sin(cycle))
                } else {
                    edgeOpacity = 0.85
                }
                waveAmp = 1.5

            case .listening:
                let speaking = audioLevel >= 0.05
                if animated {
                    let lift = speaking ? (2.0 + audioLevel * 3.5) : 1.5
                    translateY += CGFloat(sin(cycle * (speaking ? 1.5 : 0.9))) * lift - (speaking ? audioLevel * 2.5 : 0)
                    rotationDeg = speaking ? Double(sin(cycle * 1.4)) * Double(2.5 + audioLevel * 2.5) : 3.0
                    scaleY = 1.0 + audioLevel * 0.05
                    scaleX = 1.0 - audioLevel * 0.02
                    waveAmp = 1.5 + audioLevel * 3.0
                    wavePhase = cycle * (0.55 + Double(audioLevel) * 0.9)
                    edgeOpacity = 0.78 + Double(audioLevel) * 0.22
                } else {
                    edgeOpacity = 0.8 + Double(audioLevel) * 0.2
                }

            case .finalizing:
                if animated {
                    translateY += CGFloat(sin(cycle * 1.1)) * 1.5
                    waveAmp = 1.6
                    wavePhase = cycle * 0.7
                    edgeOpacity = 0.85 + 0.15 * (0.5 + 0.5 * sin(cycle * 1.6))
                }

            case .completed:
                if animated && t < 0.34 {
                    let p = t / 0.34
                    let hop = sin(p * .pi) * (1 - 0.18 * p)
                    translateY -= CGFloat(hop) * 6.0
                }
                waveAmp = 0

            case .copied:
                if animated && t < 0.28 {
                    let p = t / 0.28
                    let pop = 1.0 + 0.06 * sin(p * .pi)
                    scaleX = pop
                    scaleY = pop
                }
                waveAmp = 0

            case .error(let err):
                edgeColor = err.isWarning ? DS.Color.statusWarning : DS.Color.statusDanger
                edgeOpacity = 0.78
                if animated && t < 0.32 {
                    let decay = 1.0 - t / 0.32
                    translateX += CGFloat(sin(t * .pi * 10) * decay) * 4.5
                } else {
                    translateY += 2.0
                }
                waveAmp = 0
            }

            // Peripheral aura & signals behind / beside the ghost body.
            drawSignals(in: &context, t: t, cycle: cycle, animated: animated)

            // Draw ghost body + face.
            var ghost = context
            ghost.translateBy(x: translateX, y: translateY)
            ghost.rotate(by: .degrees(rotationDeg))
            ghost.scaleBy(x: scaleX, y: scaleY)

            TerminalGhostArtwork.drawBody(
                in: &ghost,
                waveAmplitude: waveAmp,
                phase: wavePhase,
                animated: animated && waveAmp > 0,
                edgeColor: edgeColor,
                edgeOpacity: edgeOpacity
            )
            drawFace(in: &ghost, t: t, cycle: cycle, animated: animated)

            // Bottom-right status badge for completed / copied / error states.
            drawStatusBadgeIfNeeded(in: &context, animated: animated, t: t)
        }
    }

    private func drawFace(in context: inout GraphicsContext, t: TimeInterval, cycle: Double, animated: Bool) {
        var face = context
        face.translateBy(x: 0, y: -8)

        let strokeStyle = StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)

        // Chevron `>` eye/prompt
        var opening: CGFloat = 7
        var chevronOffsetY: CGFloat = 0
        switch phase {
        case .idle, .preparing:
            if animated {
                let blink = pow(max(0, sin(cycle * 0.35)), 60)
                opening = 7 * CGFloat(1 - blink)
            }
        case .listening:
            if animated && audioLevel >= 0.05 {
                chevronOffsetY = -audioLevel * 1.2
            }
        case .finalizing:
            opening = 7
        case .completed:
            if animated && t < 0.24 {
                let blink = sin((t / 0.24) * .pi)
                opening = 7 * CGFloat(1 - 0.82 * blink)
            }
        case .copied:
            if animated && t < 0.22 {
                let blink = sin((t / 0.22) * .pi)
                opening = 7 * CGFloat(1 - 0.78 * blink)
            }
        case .error:
            opening = 5.2
        }

        var prompt = Path()
        prompt.move(to: CGPoint(x: -19, y: -opening + chevronOffsetY))
        prompt.addLine(to: CGPoint(x: -7, y: chevronOffsetY))
        prompt.addLine(to: CGPoint(x: -19, y: opening + chevronOffsetY))
        face.stroke(prompt, with: .color(DS.Color.ghostInk), style: strokeStyle)

        // Cursor `_` or dynamic 3-bar micro-equalizer during live voice pickup.
        if case .listening = phase, animated, audioLevel >= 0.05 {
            let weights: [CGFloat] = [0.72, 1.0, 0.78]
            let phaseOffsets: [Double] = [0.0, 1.4, 2.7]
            let xs: [CGFloat] = [6, 12.5, 19]
            let barStyle = StrokeStyle(lineWidth: 4.5, lineCap: .round)
            for idx in 0..<3 {
                let wobble = CGFloat(0.75 + 0.25 * sin(cycle * 2.6 + phaseOffsets[idx]))
                let halfH = max(1.8, audioLevel * 9.5 * weights[idx] * wobble)
                var bar = Path()
                bar.move(to: CGPoint(x: xs[idx], y: -halfH))
                bar.addLine(to: CGPoint(x: xs[idx], y: halfH))
                face.stroke(bar, with: .color(DS.Color.ghostInk), style: barStyle)
            }
        } else {
            var cursor = Path()
            cursor.move(to: CGPoint(x: 5, y: 0))
            cursor.addLine(to: CGPoint(x: 20, y: 0))

            var cursorCtx = face
            if animated {
                switch phase {
                case .preparing:
                    cursorCtx.opacity = 0.25 + 0.75 * (0.5 + 0.5 * sin(cycle * 1.1))
                case .finalizing:
                    cursorCtx.opacity = 0.35 + 0.65 * (0.5 + 0.5 * sin(cycle * 2.4))
                default:
                    cursorCtx.opacity = 1.0
                }
            }
            cursorCtx.stroke(cursor, with: .color(DS.Color.ghostInk), style: strokeStyle)
        }
    }

    private func drawSignals(
        in context: inout GraphicsContext,
        t: TimeInterval,
        cycle: Double,
        animated: Bool
    ) {
        switch phase {
        case .idle, .preparing:
            let progress = animated ? (t.truncatingRemainder(dividingBy: 1.3) / 1.3) : 0.45
            let ringRadius = 46 + CGFloat(progress) * 18
            var ring = context
            ring.opacity = animated ? (1.0 - progress) * 0.32 : 0.22
            ring.stroke(
                Path(ellipseIn: CGRect(x: 80 - ringRadius, y: 82 - ringRadius, width: ringRadius * 2, height: ringRadius * 2)),
                with: .color(DS.Color.ghostEdge),
                style: StrokeStyle(lineWidth: 2.5)
            )

        case .listening:
            let speaking = audioLevel >= 0.05
            for side in [-1.0, 1.0] {
                // Inner wave arc (responds immediately to RMS)
                var inner = context
                let innerOffset = 50 + (animated ? Double(audioLevel) * 5.0 : 0)
                inner.translateBy(x: 80 + side * innerOffset, y: 78)
                let innerAlpha: Double = if !animated {
                    0.32 + Double(audioLevel) * 0.45
                } else if speaking {
                    min(0.85, 0.35 + Double(audioLevel) * 0.55)
                } else {
                    0.22 + 0.12 * (0.5 + 0.5 * sin(cycle * 0.8 + side))
                }
                inner.opacity = innerAlpha
                let innerH: CGFloat = 10 + (animated ? audioLevel * 7 : 2)
                inner.stroke(
                    TerminalGhostArtwork.soundArcPath(halfHeight: innerH, side: side),
                    with: .color(DS.Color.ghostEdge),
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                )

                // Outer wave arc (trails by ~80ms via trailingLevel)
                if speaking || !animated {
                    var outer = context
                    let outerOffset = 63 + (animated ? Double(trailingLevel) * 6.0 : 0)
                    outer.translateBy(x: 80 + side * outerOffset, y: 78)
                    outer.opacity = animated
                        ? min(0.72, Double(trailingLevel) * 0.72)
                        : 0.22 + Double(audioLevel) * 0.3
                    let outerH: CGFloat = 16 + (animated ? trailingLevel * 9 : 3)
                    outer.stroke(
                        TerminalGhostArtwork.soundArcPath(halfHeight: outerH, side: side),
                        with: .color(DS.Color.ghostEdge),
                        style: StrokeStyle(lineWidth: 3.0, lineCap: .round)
                    )
                }
            }

        case .finalizing:
            let specs: [(x: CGFloat, y: CGFloat, baseR: CGFloat, shift: Double)] = [
                (24, 52, 8.5, 0.0),
                (136, 46, 10.0, 1.6),
                (134, 96, 6.5, 3.1)
            ]
            for spec in specs {
                let beat = animated ? (0.5 + 0.5 * sin(cycle * 1.3 + spec.shift)) : 0.85
                var starCtx = context
                starCtx.translateBy(x: spec.x, y: spec.y - CGFloat(animated ? beat * 6 : 0))
                starCtx.opacity = 0.35 + beat * 0.65
                let r = spec.baseR * CGFloat(0.72 + beat * 0.32)
                starCtx.fill(
                    TerminalGhostArtwork.fourPointStarPath(radius: r),
                    with: .color(DS.Color.ghostEdge)
                )
            }

        case .completed:
            if animated && t < 0.36 {
                let p = t / 0.36
                let radius = 44 + CGFloat(p) * 24
                var halo = context
                halo.opacity = (1.0 - p) * 0.55
                halo.stroke(
                    Path(ellipseIn: CGRect(x: 80 - radius, y: 82 - radius, width: radius * 2, height: radius * 2)),
                    with: .color(DS.Color.statusSuccess),
                    style: StrokeStyle(lineWidth: 3.0)
                )
            }

        case .copied:
            if animated && t < 0.30 {
                let p = t / 0.30
                let radius = 44 + CGFloat(p) * 26
                var ripple = context
                ripple.opacity = (1.0 - p) * 0.6
                ripple.stroke(
                    Path(ellipseIn: CGRect(x: 80 - radius, y: 82 - radius, width: radius * 2, height: radius * 2)),
                    with: .color(DS.Color.ghostEdge),
                    style: StrokeStyle(lineWidth: 3.0)
                )
            }

        case .error:
            break
        }
    }

    private func drawStatusBadgeIfNeeded(
        in context: inout GraphicsContext,
        animated: Bool,
        t: TimeInterval
    ) {
        let badgeColor: Color
        let isCheckmark: Bool
        switch phase {
        case .completed, .copied:
            badgeColor = DS.Color.statusSuccess
            isCheckmark = true
        case .error(let err):
            badgeColor = err.isWarning ? DS.Color.statusWarning : DS.Color.statusDanger
            isCheckmark = false
        default:
            return
        }

        let center = CGPoint(x: 118, y: 118)
        let radius: CGFloat = 17
        var badgeCtx = context
        if animated && t < 0.20 {
            let pop = CGFloat(min(1.0, t / 0.20))
            badgeCtx.opacity = Double(pop)
        }

        // Dark ring cutout so the badge sits cleanly above the ghost edge.
        badgeCtx.fill(
            Path(ellipseIn: CGRect(x: center.x - radius - 3, y: center.y - radius - 3, width: (radius + 3) * 2, height: (radius + 3) * 2)),
            with: .color(DS.Color.notchBottom)
        )
        badgeCtx.fill(
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
            with: .color(badgeColor)
        )

        var glyph = Path()
        if isCheckmark {
            glyph.move(to: CGPoint(x: center.x - 7, y: center.y + 0.5))
            glyph.addLine(to: CGPoint(x: center.x - 1.5, y: center.y + 6))
            glyph.addLine(to: CGPoint(x: center.x + 8, y: center.y - 5.5))
            badgeCtx.stroke(
                glyph,
                with: .color(DS.Color.contentOnAccent),
                style: StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round)
            )
        } else {
            glyph.move(to: CGPoint(x: center.x, y: center.y - 7))
            glyph.addLine(to: CGPoint(x: center.x, y: center.y + 2))
            badgeCtx.stroke(
                glyph,
                with: .color(DS.Color.contentOnAccent),
                style: StrokeStyle(lineWidth: 3.6, lineCap: .round)
            )
            badgeCtx.fill(
                Path(ellipseIn: CGRect(x: center.x - 2, y: center.y + 6, width: 4, height: 4)),
                with: .color(DS.Color.contentOnAccent)
            )
        }
    }
}
