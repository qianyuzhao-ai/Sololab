import AppKit
import SololabCore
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
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var chat: Conversation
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
        return "\(chat.model) · \(thought)"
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

        let target = ModelConfigActionTarget(
            onSelectModel: { option in
                chat.modelId = option.id
                chat.model = option.name
            },
            onSelectThought: { choice in
                chat.thoughtLevel = choice.value
                chat.thoughtLevelName = choice.name
            }
        )

        if chat.agent == .codex {
            populateCodexMenu(menu, target: target)
        } else {
            populateStandardMenu(menu, target: target)
        }

        withExtendedLifetime(target) {
            _ = menu.popUp(
                positioning: nil,
                at: NSPoint(x: 0, y: anchorView.bounds.height + DS.Space.xs),
                in: anchorView
            )
        }
    }

    private func populateCodexMenu(_ menu: NSMenu, target: ModelConfigActionTarget) {
        menu.addItem(.sectionHeader(title: "模型"))
        if let models = catalog?.models, !models.isEmpty {
            let activeId = chat.modelId ?? catalog?.currentModelId
            let activeName = models.first { $0.id == activeId }?.name ?? chat.model
            let modelItem = NSMenuItem(title: activeName, action: nil, keyEquivalent: "")
            modelItem.isEnabled = true

            let submenu = NSMenu(title: "选择模型")
            submenu.autoenablesItems = false
            for option in models {
                let subItem = NSMenuItem(
                    title: option.name,
                    action: #selector(ModelConfigActionTarget.selectModel(_:)),
                    keyEquivalent: ""
                )
                subItem.target = target
                subItem.representedObject = option
                subItem.state = (activeId == option.id || (activeId == nil && chat.model == option.name)) ? .on : .off
                subItem.isEnabled = true
                submenu.addItem(subItem)
            }
            modelItem.submenu = submenu
            menu.addItem(modelItem)
        } else {
            let currentItem = NSMenuItem(title: chat.model, action: nil, keyEquivalent: "")
            currentItem.state = .on
            currentItem.isEnabled = false
            menu.addItem(currentItem)

            let hint = NSMenuItem(
                title: "正在等待 Codex 通过 ACP 返回模型列表",
                action: nil,
                keyEquivalent: ""
            )
            hint.isEnabled = false
            menu.addItem(hint)
        }

        if let levels = catalog?.thoughtLevels, !levels.isEmpty {
            menu.addItem(.separator())
            let sliderItem = NSMenuItem()
            let sliderView = ThoughtLevelSliderView(
                chat: chat,
                levels: levels,
                defaultLevel: catalog?.currentThoughtLevel
            )
            .environment(\.colorScheme, colorScheme)
            let hosting = NSHostingView(rootView: sliderView)
            hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
            sliderItem.view = hosting
            menu.addItem(sliderItem)
        }
    }

    private func populateStandardMenu(_ menu: NSMenu, target: ModelConfigActionTarget) {
        menu.addItem(.sectionHeader(title: "模型"))
        if let models = catalog?.models, !models.isEmpty {
            let activeId = chat.modelId ?? catalog?.currentModelId
            for option in models {
                let item = NSMenuItem(
                    title: option.name,
                    action: #selector(ModelConfigActionTarget.selectModel(_:)),
                    keyEquivalent: ""
                )
                item.target = target
                item.representedObject = option
                item.state = (activeId == option.id || (activeId == nil && chat.model == option.name)) ? .on : .off
                item.isEnabled = true
                menu.addItem(item)
            }
        } else {
            let currentItem = NSMenuItem(title: chat.model, action: nil, keyEquivalent: "")
            currentItem.state = .on
            currentItem.isEnabled = false
            menu.addItem(currentItem)

            let hint = NSMenuItem(
                title: "正在等待 \(chat.agent.rawValue) 通过 ACP 返回模型列表",
                action: nil,
                keyEquivalent: ""
            )
            hint.isEnabled = false
            menu.addItem(hint)
        }

        if let levels = catalog?.thoughtLevels, !levels.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "思考强度"))
            let activeLevel = chat.thoughtLevel ?? catalog?.currentThoughtLevel
            for choice in levels {
                let item = NSMenuItem(
                    title: choice.name,
                    action: #selector(ModelConfigActionTarget.selectThought(_:)),
                    keyEquivalent: ""
                )
                item.target = target
                item.representedObject = choice
                item.state = activeLevel == choice.value ? .on : .off
                item.isEnabled = true
                menu.addItem(item)
            }
        }
    }
}

private struct ThoughtLevelSliderView: View {
    @Bindable var chat: Conversation
    let levels: [ConfigOptionChoice]
    let defaultLevel: String?

    private var activeIndex: Int {
        let currentValue = chat.thoughtLevel ?? defaultLevel
        if let currentValue, let idx = levels.firstIndex(where: { $0.value == currentValue }) {
            return idx
        }
        return 0
    }

    private var indexBinding: Binding<Double> {
        Binding(
            get: { Double(activeIndex) },
            set: { raw in
                let clamped = min(max(0, Int(raw.rounded())), levels.count - 1)
                let chosen = levels[clamped]
                chat.thoughtLevel = chosen.value
                chat.thoughtLevelName = chosen.name
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.md) {
                Text("思考程度")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                Spacer(minLength: DS.Space.md)
                Text(levels[activeIndex].name)
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
            }

            if levels.count > 1 {
                Slider(
                    value: indexBinding,
                    in: 0...Double(levels.count - 1),
                    step: 1
                )
                .controlSize(.small)

                HStack(spacing: 0) {
                    Text(levels.first?.name ?? "")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                    Spacer()
                    Text(levels.last?.name ?? "")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                }
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .padding(.vertical, DS.Space.md)
        .frame(width: DS.Size.menuWidth)
    }
}

@MainActor
private final class ModelConfigActionTarget: NSObject {
    private let onSelectModel: (ModelOption) -> Void
    private let onSelectThought: (ConfigOptionChoice) -> Void

    init(
        onSelectModel: @escaping (ModelOption) -> Void,
        onSelectThought: @escaping (ConfigOptionChoice) -> Void
    ) {
        self.onSelectModel = onSelectModel
        self.onSelectThought = onSelectThought
    }

    @objc func selectModel(_ sender: NSMenuItem) {
        if let option = sender.representedObject as? ModelOption {
            onSelectModel(option)
        }
    }

    @objc func selectThought(_ sender: NSMenuItem) {
        if let choice = sender.representedObject as? ConfigOptionChoice {
            onSelectThought(choice)
        }
    }
}
