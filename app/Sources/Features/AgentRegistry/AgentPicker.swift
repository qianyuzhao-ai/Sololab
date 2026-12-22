import SwiftUI

struct AgentPicker: View {
    let chat: Conversation
    let selectAgent: (Agent) -> Void

    var body: some View {
        Menu {
            if !chat.blocks.isEmpty {
                Text("切换将新建会话")
            }
            ForEach(Agent.allCases, id: \.self) { agent in
                Button(agent.rawValue) { selectAgent(agent) }
                    .disabled(agent == chat.agent)
            }
        } label: {
            HStack(spacing: DS.Space.sm) {
                AgentBadge(agent: chat.agent)
                Text(chat.agent.rawValue)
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
