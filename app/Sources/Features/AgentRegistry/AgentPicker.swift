import AppKit
import SwiftUI

struct AgentPicker: View {
    let chat: Conversation
    let selectAgent: (Agent) -> Void
    @State private var hovered = false
    @State private var anchorView: NSView?
    @Environment(\.isEnabled) private var isEnabled

    private let orderedAgents: [Agent] = [.agy, .codex, .grok, .pi]

    var body: some View {
        Button {
            presentMenu()
        } label: {
            ZStack {
                AgentBadge(agent: chat.agent)
            }
            .frame(width: DS.Size.controlSm, height: DS.Size.controlSm)
            .background(
                hovered && isEnabled ? DS.Color.surfaceHover : Color.clear,
                in: Circle()
            )
            .contentShape(Circle())
        }
        .buttonStyle(DSPressButtonStyle())
        .background(MenuAnchorView(anchorView: $anchorView))
        .fixedSize()
        .opacity(isEnabled ? 1.0 : 0.55)
        .onHover { hovered = $0 }
        .help("选择 CLI：\(chat.agent.rawValue)")
        .accessibilityLabel("选择 CLI，当前为 \(chat.agent.rawValue)")
    }

    private func presentMenu() {
        guard isEnabled, let anchorView else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false

        let target = AgentMenuActionTarget { agent in
            if agent != chat.agent {
                selectAgent(agent)
            }
        }

        for agent in orderedAgents {
            let isAvailable = agent.provider != nil
            let title = isAvailable ? agent.rawValue : "\(agent.rawValue) · 暂未接入"
            let item = NSMenuItem(
                title: title,
                action: isAvailable ? #selector(AgentMenuActionTarget.selectItem(_:)) : nil,
                keyEquivalent: ""
            )
            item.target = target
            item.representedObject = agent
            item.image = AgentLogo.menuImage(for: agent, size: DS.Size.iconLg)
            item.state = agent == chat.agent ? .on : .off
            item.isEnabled = isAvailable
            menu.addItem(item)
        }

        // Keep action target alive for the duration of the modal menu tracking loop.
        withExtendedLifetime(target) {
            _ = menu.popUp(
                positioning: nil,
                at: NSPoint(x: 0, y: anchorView.bounds.height + DS.Space.xs),
                in: anchorView
            )
        }
    }
}

@MainActor
private final class AgentMenuActionTarget: NSObject {
    private let onSelect: (Agent) -> Void

    init(onSelect: @escaping (Agent) -> Void) {
        self.onSelect = onSelect
    }

    @objc func selectItem(_ sender: NSMenuItem) {
        if let agent = sender.representedObject as? Agent {
            onSelect(agent)
        }
    }
}

private struct MenuAnchorView: NSViewRepresentable {
    @Binding var anchorView: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            anchorView = view
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if anchorView !== nsView {
            DispatchQueue.main.async {
                anchorView = nsView
            }
        }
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
