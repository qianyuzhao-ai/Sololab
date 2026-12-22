import SwiftUI

struct AgentBadge: View {
    let agent: Agent
    let showsName: Bool
    let isRunning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    init(agent: Agent, showsName: Bool = false, isRunning: Bool = false) {
        self.agent = agent
        self.showsName = showsName
        self.isRunning = isRunning
    }

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            Circle()
                .fill(DS.Color.agent(agent))
                .frame(width: DS.Size.agentDot, height: DS.Size.agentDot)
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
