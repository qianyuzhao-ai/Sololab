import SwiftUI

struct AgentPicker: View {
    let chat: Conversation
    let selectAgent: (Agent) -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            ForEach(Agent.allCases, id: \.self) { agent in
                if agent.isACPIntegrated {
                    Button(agent == chat.agent ? "\(agent.rawValue) · \(chat.model)" : agent.rawValue) { selectAgent(agent) }
                        .disabled(agent == chat.agent)
                } else {
                    Text("\(agent.rawValue) · 暂未接入")
                }
            }
        } label: {
            HStack(spacing: DS.Space.sm) {
                AgentBadge(agent: chat.agent)
                Text(chat.agent.rawValue)
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                Text("·")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentTertiary)
                Text(chat.model)
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(DS.Typography.caption)
                    .foregroundStyle(hovered ? DS.Color.contentSecondary : DS.Color.contentTertiary)
            }
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlSm)
            .background(
                hovered && isEnabled ? DS.Color.surfaceHover : Color.clear,
                in: .rect(cornerRadius: DS.Radius.full, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(isEnabled ? 1.0 : 0.6)
        .onHover { hovered = $0 }
    }
}
