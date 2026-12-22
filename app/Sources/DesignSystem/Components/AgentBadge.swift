import SwiftUI

struct AgentBadge: View {
    enum Style: Sendable {
        case mark
        case compactDot
    }

    let agent: Agent
    let showsName: Bool
    let isRunning: Bool
    let style: Style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    init(
        agent: Agent,
        showsName: Bool = false,
        isRunning: Bool = false,
        style: Style = .mark
    ) {
        self.agent = agent
        self.showsName = showsName
        self.isRunning = isRunning
        self.style = style
    }

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            glyph
                .opacity(isRunning && pulsing && !reduceMotion ? 0.45 : 1.0)
            if showsName {
                Text(agent.rawValue)
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(1)
            }
        }
        .onAppear { updatePulse() }
        .onChange(of: isRunning) { updatePulse() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isRunning ? "\(agent.rawValue)，运行中" : agent.rawValue)
    }

    @ViewBuilder
    private var glyph: some View {
        switch style {
        case .compactDot:
            Circle()
                .fill(DS.Color.agent(agent))
                .frame(width: DS.Size.agentDot, height: DS.Size.agentDot)
        case .mark:
            AgentGeometricMark(agent: agent)
                .frame(width: DS.Size.iconLg, height: DS.Size.iconLg)
        }
    }

    private func updatePulse() {
        guard isRunning, !reduceMotion else {
            pulsing = false
            return
        }
        withAnimation(DS.Motion.panel.repeatForever(autoreverses: true)) {
            pulsing = true
        }
    }
}

private struct AgentGeometricMark: View {
    let agent: Agent

    var body: some View {
        switch agent {
        case .agy:
            // Ribbon arch 'A' mark inspired by Antigravity
            Canvas { context, size in
                let w = size.width, h = size.height
                var leftLeg = Path()
                leftLeg.move(to: CGPoint(x: w * 0.16, y: h * 0.86))
                leftLeg.addQuadCurve(
                    to: CGPoint(x: w * 0.50, y: h * 0.14),
                    control: CGPoint(x: w * 0.30, y: h * 0.28)
                )
                context.stroke(
                    leftLeg,
                    with: .color(DS.Color.agentGrok),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )

                var rightLeg = Path()
                rightLeg.move(to: CGPoint(x: w * 0.50, y: h * 0.14))
                rightLeg.addQuadCurve(
                    to: CGPoint(x: w * 0.84, y: h * 0.86),
                    control: CGPoint(x: w * 0.70, y: h * 0.28)
                )
                context.stroke(
                    rightLeg,
                    with: .color(DS.Color.agentAntigravity),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )

                var apex = Path()
                apex.addArc(
                    center: CGPoint(x: w * 0.50, y: h * 0.25),
                    radius: w * 0.11,
                    startAngle: .degrees(200),
                    endAngle: .degrees(340),
                    clockwise: false
                )
                context.stroke(
                    apex,
                    with: .color(DS.Color.agentPi),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )
            }

        case .codex:
            // Six-petal geometric knot mark
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = min(size.width, size.height) * 0.24
                for idx in 0..<6 {
                    let angle = Double(idx) * (.pi / 3.0)
                    let cx = center.x + CGFloat(cos(angle)) * r * 0.62
                    let cy = center.y + CGFloat(sin(angle)) * r * 0.62
                    let rect = CGRect(x: cx - r, y: cy - r * 0.72, width: r * 2, height: r * 1.44)
                    var t = CGAffineTransform(translationX: cx, y: cy)
                    t = t.rotated(by: CGFloat(angle))
                    t = t.translatedBy(x: -cx, y: -cy)
                    let petal = Path(roundedRect: rect, cornerRadius: r * 0.68).applying(t)
                    context.stroke(
                        petal,
                        with: .color(DS.Color.contentPrimary),
                        style: StrokeStyle(lineWidth: 1.15)
                    )
                }
            }

        case .grok:
            // Orbital ring + diagonal slash
            Canvas { context, size in
                let w = size.width, h = size.height
                let ring = Path(ellipseIn: CGRect(x: w * 0.18, y: h * 0.18, width: w * 0.64, height: h * 0.64))
                context.stroke(ring, with: .color(DS.Color.agentGrok), style: StrokeStyle(lineWidth: 1.5))
                var slash = Path()
                slash.move(to: CGPoint(x: w * 0.22, y: h * 0.80))
                slash.addLine(to: CGPoint(x: w * 0.78, y: h * 0.20))
                context.stroke(slash, with: .color(DS.Color.agentGrok), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            }

        case .pi:
            // Crisp geometric Pi monogram
            Canvas { context, size in
                let w = size.width, h = size.height
                var p = Path()
                p.move(to: CGPoint(x: w * 0.20, y: h * 0.30))
                p.addLine(to: CGPoint(x: w * 0.80, y: h * 0.30))
                p.move(to: CGPoint(x: w * 0.38, y: h * 0.30))
                p.addLine(to: CGPoint(x: w * 0.34, y: h * 0.80))
                p.move(to: CGPoint(x: w * 0.64, y: h * 0.30))
                p.addQuadCurve(
                    to: CGPoint(x: w * 0.72, y: h * 0.80),
                    control: CGPoint(x: w * 0.64, y: h * 0.76)
                )
                context.stroke(
                    p,
                    with: .color(DS.Color.agentPi),
                    style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }
}
