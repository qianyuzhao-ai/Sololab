import SwiftUI

struct AgentPicker: View {
    let chat: Conversation
    let selectAgent: (Agent) -> Void

    var body: some View {
        Menu {
            ForEach(Agent.allCases, id: \.self) { agent in
                if agent == .agy {
                    Button("Antigravity · \(chat.model)") { selectAgent(agent) }
                        .disabled(agent == chat.agent)
                } else {
                    Text("\(agent.rawValue) · 暂未接入")
                }
            }
        } label: {
            HStack(spacing: DS.Space.sm) {
                AgentBadge(agent: chat.agent)
                Text("\(chat.agent.rawValue) · \(chat.model)")
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                Image(systemName: "chevron.down")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
