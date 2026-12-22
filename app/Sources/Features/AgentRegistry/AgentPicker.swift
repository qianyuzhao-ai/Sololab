import SwiftUI

struct AgentPicker: View {
    let chat: Conversation
    let selectAgent: (Agent) -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    private let orderedAgents: [Agent] = [.agy, .codex, .grok, .pi]

    var body: some View {
        Menu {
            ForEach(orderedAgents, id: \.self) { agent in
                if agent.provider != nil {
                    Button {
                        selectAgent(agent)
                    } label: {
                        Label {
                            Text(agent == chat.agent ? "\(agent.rawValue) ✓" : agent.rawValue)
                        } icon: {
                            Image(nsImage: AgentLogo.image(for: agent, size: DS.Size.iconLg))
                        }
                    }
                    .disabled(agent == chat.agent)
                } else {
                    Button {} label: {
                        Label {
                            Text("\(agent.rawValue) · 暂未接入")
                        } icon: {
                            Image(nsImage: AgentLogo.image(for: agent, size: DS.Size.iconLg))
                        }
                    }
                    .disabled(true)
                }
            }
        } label: {
            Image(nsImage: AgentLogo.image(for: chat.agent, size: DS.Size.iconLg))
                .renderingMode(chat.agent == .agy ? .original : .template)
                .interpolation(.high)
                .resizable()
                .scaledToFit()
                .foregroundStyle(DS.Color.contentPrimary)
                .frame(width: DS.Size.iconLg, height: DS.Size.iconLg)
                .frame(width: DS.Size.controlSm, height: DS.Size.controlSm)
                .background(
                    hovered && isEnabled ? DS.Color.surfaceHover : Color.clear,
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(isEnabled ? 1.0 : 0.55)
        .onHover { hovered = $0 }
        .help("选择 CLI：\(chat.agent.rawValue)")
        .accessibilityLabel("选择 CLI，当前为 \(chat.agent.rawValue)")
    }
}

struct ModelEffortPicker: View {
    @Bindable var chat: Conversation
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    private var summaryTitle: String {
        if chat.thinkingEffort == .auto {
            return chat.model
        }
        return "\(chat.model) · 思考\(chat.thinkingEffort.rawValue)"
    }

    var body: some View {
        Menu {
            Section("模型") {
                Button("\(chat.model) ✓") {}
                    .disabled(true)
                Text("当前由 \(chat.agent.rawValue) ACP 会话协商")
            }

            Section("思考强度") {
                ForEach(ThinkingEffort.allCases) { level in
                    Button {
                        chat.thinkingEffort = level
                    } label: {
                        Text(level == chat.thinkingEffort ? "\(level.rawValue) ✓" : level.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: DS.Space.xs) {
                Text(summaryTitle)
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(hovered ? DS.Color.contentPrimary : DS.Color.contentSecondary)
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
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(isEnabled ? 1.0 : 0.55)
        .onHover { hovered = $0 }
        .help("模型与思考强度：\(summaryTitle)")
        .accessibilityLabel("选择模型和思考强度，当前为 \(summaryTitle)")
    }
}
