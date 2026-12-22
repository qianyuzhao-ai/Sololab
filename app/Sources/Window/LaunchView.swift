import SwiftUI

struct LaunchView: View {
    let stage: LaunchStage
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start = Date.now

    var body: some View {
        VStack(spacing: DS.Space.md) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduced)) { tick in
                LaunchGhost(stage: stage, elapsed: reduced ? nil : tick.date.timeIntervalSince(start))
            }
            .frame(width: DS.Size.launchArtWidth, height: DS.Size.launchArtHeight)
            .accessibilityHidden(true)

            Text("SoloLab")
                .font(DS.Typography.title)
                .foregroundStyle(DS.Color.contentPrimary)
            Text(stage.title)
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentSecondary)
                .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.Color.surfaceCanvas)
        .accessibilityElement(children: .combine)
    }
}

/// Draw the icon in a fixed illustration coordinate space so the hem and face
/// can move independently. A nil time is the still pose for Reduce Motion.
struct LaunchGhost: View {
    let stage: LaunchStage
    let elapsed: TimeInterval?

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 200, y: size.height / 144)
            let phase = (elapsed ?? 0) * .pi / (DS.Motion.panelResponse * 3)
            let lift = sin(phase)
            let drift = sin(phase * 0.5)
            let shadowWidth = 60 - 8 * lift
            context.fill(Path(ellipseIn: CGRect(x: 100 - shadowWidth / 2, y: 124,
                                                width: shadowWidth, height: 7)),
                         with: .color(DS.Color.surfaceSelected))

            var ghost = context
            ghost.translateBy(x: 100 + 4 * drift, y: 64 - 6 * lift)
            ghost.rotate(by: .degrees(4 * drift))
            drawBody(in: &ghost, phase: phase)
            drawFace(in: &ghost, phase: phase)
            drawSignals(in: &context, phase: phase)
        }
    }

    private func drawBody(in context: inout GraphicsContext, phase: Double) {
        var outline = Path()
        outline.addArc(center: CGPoint(x: 0, y: -7), radius: 32,
                       startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        outline.addLine(to: CGPoint(x: 32, y: 25))
        for index in 0..<3 {
            let x = 32 - CGFloat(index) * 64 / 3
            let wave = elapsed == nil ? 0 : 2 * sin(phase * 2 + Double(index) * 2)
            let end = CGPoint(x: x - 64 / 3, y: index == 2 ? 25 : 32)
            outline.addCurve(to: end, control1: CGPoint(x: x - 1, y: 40 + wave),
                             control2: CGPoint(x: end.x + 1, y: 40 + wave))
        }
        outline.closeSubpath()
        context.stroke(outline, with: .color(DS.Color.ghostEdge),
                       style: StrokeStyle(lineWidth: 15, lineJoin: .round))
        context.fill(outline, with: .linearGradient(
            Gradient(colors: [DS.Color.ghostHighlight, DS.Color.ghostBase]),
            startPoint: CGPoint(x: 0, y: -28), endPoint: CGPoint(x: 0, y: 35)))
        context.stroke(outline, with: .color(DS.Color.ghostInk),
                       style: StrokeStyle(lineWidth: 4, lineJoin: .round))
    }

    private func drawFace(in context: inout GraphicsContext, phase: Double) {
        let blink = pow(max(0, sin(phase * 0.5)), 100)
        context.translateBy(x: 2 * sin(phase), y: -8)
        var prompt = Path()
        let opening = 7 * (1 - blink)
        prompt.move(to: CGPoint(x: -19, y: -opening))
        prompt.addLine(to: CGPoint(x: -7, y: 0))
        prompt.addLine(to: CGPoint(x: -19, y: opening))
        let style = StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
        context.stroke(prompt, with: .color(DS.Color.ghostInk), style: style)
        var cursor = Path()
        cursor.move(to: CGPoint(x: 5, y: 0))
        cursor.addLine(to: CGPoint(x: 20, y: 0))
        if elapsed != nil { context.opacity = 1 - 0.75 * pow(max(0, -sin(phase * 2)), 4) }
        context.stroke(cursor, with: .color(DS.Color.ghostInk), style: style)
    }

    private func drawSignals(in context: inout GraphicsContext, phase: Double) {
        for side in [-1.0, 1.0] {
            for index in 0..<2 {
                var mark = context
                let outer = index == 1
                let beat = elapsed == nil ? 1 : (1 + sin(phase * 2 - Double(index) * 1.4 + side)) / 2
                mark.opacity = 0.24 + beat * 0.76
                let ink = GraphicsContext.Shading.color(DS.Color.ghostEdge)
                switch stage {
                case .connecting:
                    mark.translateBy(x: 100 + side * (outer ? 69 : 57), y: 60)
                    let h: CGFloat = outer ? 16 : 9
                    var arc = Path()
                    arc.move(to: CGPoint(x: 0, y: -h))
                    arc.addQuadCurve(to: CGPoint(x: 0, y: h),
                                     control: CGPoint(x: h * side, y: 0))
                    mark.stroke(arc, with: ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                case .models:
                    mark.translateBy(x: 100 + side * (outer ? 74 : 56),
                                     y: 56 + side * (outer ? 17 : -11) - beat * 6)
                    let r = (outer ? 7.0 : 11.0) * (0.6 + beat * 0.4)
                    var star = Path()
                    star.move(to: CGPoint(x: 0, y: -r))
                    for point in [CGPoint(x: r, y: 0), CGPoint(x: 0, y: r),
                                  CGPoint(x: -r, y: 0), CGPoint(x: 0, y: -r)] {
                        star.addQuadCurve(to: point, control: .zero)
                    }
                    mark.fill(star, with: ink)
                case .history:
                    guard !outer else { continue }
                    mark.translateBy(x: 100 + side * 65, y: 60 + side * 12 - 9 * beat)
                    mark.scaleBy(x: side, y: 1)
                    var bubble = Path(ellipseIn: CGRect(x: -13, y: -10, width: 26, height: 20))
                    bubble.move(to: CGPoint(x: -9, y: 4))
                    bubble.addLine(to: CGPoint(x: 0, y: 7))
                    bubble.addLine(to: CGPoint(x: -11, y: 13))
                    bubble.closeSubpath()
                    mark.fill(bubble, with: ink)
                    for x in [-6, 0, 6] {
                        mark.fill(Path(ellipseIn: CGRect(x: x - 2, y: -2, width: 4, height: 4)),
                                  with: .color(DS.Color.ghostHighlight))
                    }
                }
            }
        }
    }
}
