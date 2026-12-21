import SwiftUI

struct ChatRow: View {
    let chat: Conversation
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                chat.agent.dot
                Text(chat.title).lineLimit(1)
                Spacer()
                if chat.waiting { Image(systemName: "hand.raised").foregroundStyle(.orange).help("等待选择") }
                if chat.running { ProgressView().controlSize(.mini) }
            }
            .padding(.horizontal, 12).frame(height: 36)
            .background(.primary.opacity(selected ? 0.085 : hovered ? 0.04 : 0), in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }.help(chat.agent.rawValue)
    }
}
