import AppKit
import SololabCore
import SwiftUI

private extension Agent {
    var menuTitle: String {
        switch self {
        case .agy: "Antigravity (agy)"
        case .grok: "Grok Build (grok)"
        case .codex: "OpenAI Codex (codex)"
        case .pi: "Pi Agent (pi)"
        }
    }
}

private extension NSMenuItem {
    func annotate(_ detail: String) {
        let detailColor: NSColor = .init(DS.Color.contentSecondary)
        let label = NSMutableAttributedString(string: title)
        label.append(NSAttributedString(string: "  " + detail, attributes: [
            .foregroundColor: detailColor
        ]))
        attributedTitle = label
    }
}

private extension NSMenu {
    @MainActor func show(above anchor: NSView) {
        let offset = size.height + DS.Space.md
        let y = anchor.isFlipped ? anchor.bounds.minY - offset : anchor.bounds.maxY + offset
        popUp(positioning: nil, at: NSPoint(x: anchor.bounds.minX, y: y), in: anchor)
    }
}

struct AgentPicker: View {
    @Environment(AppSettings.self) private var settings
    let chat: Conversation
    let selectAgent: (Agent) -> Void
    @State private var hovered = false
    @State private var anchorView: NSView?
    @Environment(\.isEnabled) private var isEnabled

    private let orderedAgents: [Agent] = [.agy, .grok, .codex, .pi]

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
                in: .rect(cornerRadius: DS.Radius.sm)
            )
            .contentShape(Rectangle())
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

        menu.addItem(.sectionHeader(title: "切换 CLI"))
        for agent in orderedAgents {
            let isAvailable = agent.provider != nil
            let item = NSMenuItem(
                title: agent.menuTitle,
                action: isAvailable ? #selector(AgentMenuActionTarget.selectItem(_:)) : nil,
                keyEquivalent: ""
            )
            if !isAvailable {
                item.annotate("暂未接入")
            } else if agent == settings.defaultAgent {
                item.annotate("默认")
            }
            item.target = target
            item.representedObject = agent
            item.image = AgentLogo.menuImage(for: agent, size: DS.Size.iconLg)
            item.state = agent == chat.agent ? .on : .off
            item.isEnabled = isAvailable
            menu.addItem(item)
        }

        // Keep action target alive for the duration of the modal menu tracking loop.
        withExtendedLifetime(target) {
            menu.show(above: anchorView)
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
    let chat: Conversation
    let catalog: SessionCatalog?
    @State private var hovered = false
    @State private var anchorView: NSView?
    @Environment(\.isEnabled) private var isEnabled

    private var activeThoughtLabel: String? {
        if let explicit = chat.thoughtLevelName, !explicit.isEmpty {
            return explicit
        }
        if let level = chat.thoughtLevel {
            return catalog?.thoughtLevels.first { $0.value == level }?.name ?? level
        }
        if let fallback = catalog?.currentThoughtLevel {
            return catalog?.thoughtLevels.first { $0.value == fallback }?.name ?? fallback
        }
        return nil
    }

    private var summaryTitle: String {
        guard let thought = activeThoughtLabel,
              !thought.isEmpty,
              !chat.model.localizedCaseInsensitiveContains(thought) else {
            return chat.model
        }
        return chat.agent == .codex ? "\(chat.model) (\(thought))" : "\(chat.model) \(thought)"
    }

    var body: some View {
        Button {
            presentMenu()
        } label: {
            HStack(spacing: DS.Space.xs) {
                Text(summaryTitle)
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(hovered ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(DS.Typography.caption)
                    .foregroundStyle(hovered ? DS.Color.contentSecondary : DS.Color.contentTertiary)
            }
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlSm)
            .background(
                hovered && isEnabled ? DS.Color.surfaceHover : Color.clear,
                in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressButtonStyle())
        .background(MenuAnchorView(anchorView: $anchorView))
        .fixedSize()
        .opacity(isEnabled ? 1.0 : 0.55)
        .onHover { hovered = $0 }
        .help("模型与思考强度：\(summaryTitle)")
        .accessibilityLabel("选择模型和思考强度，当前为 \(summaryTitle)")
    }

    private func presentMenu() {
        guard isEnabled, let anchorView else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(.sectionHeader(title: "\(chat.agent.menuTitle) 模型"))
        let target = ModelConfigActionTarget(chat: chat)
        if let catalog, !catalog.models.isEmpty || !catalog.thoughtLevels.isEmpty {
            let options = ModelMenu(chat: chat, catalog: catalog)
            add(options.main, to: menu, target: target)
            if !options.more.isEmpty {
                menu.addItem(.separator())
                let more = menu.addItem(withTitle: "更多", action: nil, keyEquivalent: "")
                let submenu = NSMenu()
                submenu.autoenablesItems = false
                add(options.more, to: submenu, target: target)
                more.submenu = submenu
                if options.more.contains(where: { $0.selected != nil }) { more.state = .on }
            }
        } else {
            let current = menu.addItem(withTitle: chat.model, action: nil, keyEquivalent: "")
            current.state = .on
            current.isEnabled = false
            menu.addItem(withTitle: "正在等待 \(chat.agent.rawValue) 通过 ACP 返回模型列表",
                         action: nil, keyEquivalent: "").isEnabled = false
        }
        withExtendedLifetime(target) { menu.show(above: anchorView) }
    }

    private func add(_ groups: [ModelMenu.Group], to menu: NSMenu, target: ModelConfigActionTarget) {
        for group in groups {
            if group.choices.count == 1, let choice = group.choices.first {
                menu.addItem(target.item(for: choice, title: choice.model?.name ?? summaryTitle))
                continue
            }
            var title = group.name
            if chat.agent == .codex, let selected = group.selected {
                title += " · " + selected.title
            }
            let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            if chat.agent == .agy, let preview = group.preview {
                item.annotate(preview)
            }
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            for choice in group.choices {
                submenu.addItem(target.item(for: choice, title: choice.title))
            }
            item.submenu = submenu
        }
    }
}

@MainActor
private final class ModelConfigActionTarget: NSObject {
    let chat: Conversation

    init(chat: Conversation) {
        self.chat = chat
    }

    func item(for choice: ModelMenu.Choice, title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(selectChoice(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = choice
        item.state = choice.selected ? .on : .off
        if choice.isDefault { item.annotate("默认") }
        return item
    }

    @objc private func selectChoice(_ sender: NSMenuItem) {
        (sender.representedObject as? ModelMenu.Choice)?.apply(to: chat)
    }
}
