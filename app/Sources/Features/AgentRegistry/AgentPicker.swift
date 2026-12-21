import SwiftUI

struct AgentPicker: View {
    let chat: Conversation
    let selectAgent: (Agent) -> Void

    var body: some View {
        Menu {
            if !chat.blocks.isEmpty { Text("切换将新建会话") }
            ForEach(Agent.allCases, id: \.self) { agent in
                Button(agent.rawValue) { selectAgent(agent) }.disabled(agent == chat.agent)
            }
        } label: {
            HStack(spacing: 7) {
                chat.agent.dot
                Text(chat.agent.rawValue).fontWeight(.medium)
                Image(systemName: "chevron.down").font(.caption)
            }
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }
}
