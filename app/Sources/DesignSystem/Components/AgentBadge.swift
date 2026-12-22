import SwiftUI

struct AgentBadge: View {
    enum Style: Sendable {
        case mark
        case compactDot
    }

    let agent: Agent
    let model: String?
    let showsName: Bool
    let isRunning: Bool
    let style: Style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    init(
        agent: Agent,
        model: String? = nil,
        showsName: Bool = false,
        isRunning: Bool = false,
        style: Style = .mark
    ) {
        self.agent = agent
        self.model = model
        self.showsName = showsName
        self.isRunning = isRunning
        self.style = style
    }

    private var displayTitle: String {
        if let model, !model.isEmpty {
            return "\(agent.rawValue) · \(model)"
        }
        return agent.rawValue
    }

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            glyph
                .opacity(isRunning && pulsing && !reduceMotion ? 0.45 : 1.0)
            if showsName {
                Text(displayTitle)
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(1)
            }
        }
        .onAppear { updatePulse() }
        .onChange(of: isRunning) { updatePulse() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isRunning ? "\(displayTitle)，运行中" : displayTitle)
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
            // Smooth multi-tone Antigravity 'A' ribbon mark
            Canvas { context, size in
                let w = size.width, h = size.height
                var leftRibbon = Path()
                leftRibbon.move(to: CGPoint(x: w * 0.14, y: h * 0.86))
                leftRibbon.addQuadCurve(
                    to: CGPoint(x: w * 0.50, y: h * 0.13),
                    control: CGPoint(x: w * 0.27, y: h * 0.24)
                )
                context.stroke(
                    leftRibbon,
                    with: .color(DS.Color.agentGrok),
                    style: StrokeStyle(lineWidth: 2.35, lineCap: .round)
                )

                var rightRibbon = Path()
                rightRibbon.move(to: CGPoint(x: w * 0.50, y: h * 0.13))
                rightRibbon.addQuadCurve(
                    to: CGPoint(x: w * 0.86, y: h * 0.86),
                    control: CGPoint(x: w * 0.73, y: h * 0.24)
                )
                context.stroke(
                    rightRibbon,
                    with: .color(DS.Color.agentAntigravity),
                    style: StrokeStyle(lineWidth: 2.35, lineCap: .round)
                )

                var crown = Path()
                crown.addArc(
                    center: CGPoint(x: w * 0.50, y: h * 0.26),
                    radius: w * 0.12,
                    startAngle: .degrees(200),
                    endAngle: .degrees(340),
                    clockwise: false
                )
                context.stroke(
                    crown,
                    with: .color(DS.Color.agentPi),
                    style: StrokeStyle(lineWidth: 2.35, lineCap: .round)
                )
            }

        case .codex:
            // Crisp 6-petal OpenAI / Codex blossom mark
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
                        style: StrokeStyle(lineWidth: 1.2)
                    )
                }
            }

        case .grok:
            // Open orbital crescent + dynamic horizon slash (distinct from a closed forbidden circle)
            Canvas { context, size in
                let w = size.width, h = size.height
                var arc = Path()
                arc.addArc(
                    center: CGPoint(x: w * 0.50, y: h * 0.50),
                    radius: w * 0.31,
                    startAngle: .degrees(35),
                    endAngle: .degrees(285),
                    clockwise: false
                )
                context.stroke(
                    arc,
                    with: .color(DS.Color.agentGrok),
                    style: StrokeStyle(lineWidth: 1.85, lineCap: .round)
                )

                var slash = Path()
                slash.move(to: CGPoint(x: w * 0.20, y: h * 0.78))
                slash.addQuadCurve(
                    to: CGPoint(x: w * 0.84, y: h * 0.18),
                    control: CGPoint(x: w * 0.54, y: h * 0.50)
                )
                context.stroke(
                    slash,
                    with: .color(DS.Color.agentGrok),
                    style: StrokeStyle(lineWidth: 1.95, lineCap: .round)
                )
            }

        case .pi:
            // Rounded square badge + geometric Pi glyph
            Canvas { context, size in
                let w = size.width, h = size.height
                let box = Path(roundedRect: CGRect(x: w * 0.12, y: h * 0.12, width: w * 0.76, height: h * 0.76), cornerRadius: w * 0.22)
                context.stroke(box, with: .color(DS.Color.agentPi), style: StrokeStyle(lineWidth: 1.3))

                var p = Path()
                p.move(to: CGPoint(x: w * 0.28, y: h * 0.36))
                p.addLine(to: CGPoint(x: w * 0.72, y: h * 0.36))
                p.move(to: CGPoint(x: w * 0.41, y: h * 0.36))
                p.addLine(to: CGPoint(x: w * 0.38, y: h * 0.70))
                p.move(to: CGPoint(x: w * 0.60, y: h * 0.36))
                p.addQuadCurve(
                    to: CGPoint(x: w * 0.67, y: h * 0.70),
                    control: CGPoint(x: w * 0.60, y: h * 0.67)
                )
                context.stroke(
                    p,
                    with: .color(DS.Color.agentPi),
                    style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }
}
