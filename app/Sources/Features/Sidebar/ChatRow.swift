import SwiftUI

struct ChatRow: View {
    let chat: Conversation
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.md) {
                AgentBadge(agent: chat.agent, isRunning: chat.running)
                Text(chat.title)
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
                Spacer()
                if chat.waiting {
                    Image(systemName: "hand.raised.fill")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.statusWarning)
                        .help("等待审批")
                }
                if chat.running {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, DS.Space.lg)
            .frame(height: DS.Size.rowSidebar)
            .background(
                selected ? DS.Color.surfaceSelected : (hovered ? DS.Color.surfaceHover : Color.clear),
                in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(chat.agent.rawValue)
    }
}
