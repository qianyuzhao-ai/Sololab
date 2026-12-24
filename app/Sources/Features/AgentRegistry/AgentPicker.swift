import AppKit
import SololabCore
import SwiftUI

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
    let chat: Conversation
    let selectAgent: (Agent) -> Void
    @State private var hovered = false
    @State private var anchorView: NSView?
    @Environment(\.isEnabled) private var isEnabled

    static let orderedAgents: [Agent] = [.agy, .codex, .grok, .pi]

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
                in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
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

    static func buildMenu(
        currentAgent: Agent,
        orderedAgents: [Agent] = orderedAgents,
        target: AgentMenuActionTarget
    ) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        for agent in orderedAgents where agent.isACPIntegrated {
            let item = NSMenuItem(
                title: agent.rawValue,
                action: #selector(AgentMenuActionTarget.selectItem(_:)),
                keyEquivalent: ""
            )
            item.target = target
            item.representedObject = agent
            item.image = AgentLogo.menuImage(for: agent, size: DS.Size.iconLg)
            item.preferredImageVisibility = .visible
            item.state = agent == currentAgent ? .on : .off
            item.isEnabled = true
            menu.addItem(item)
        }

        return menu
    }

    private func presentMenu() {
        guard isEnabled, let anchorView else { return }
        let target = AgentMenuActionTarget { agent in
            if agent != chat.agent {
                selectAgent(agent)
            }
        }
        let menu = Self.buildMenu(currentAgent: chat.agent, target: target)

        // Keep action target alive for the duration of the modal menu tracking loop.
        withExtendedLifetime(target) {
            menu.show(above: anchorView)
        }
    }
}

@MainActor
final class AgentMenuActionTarget: NSObject {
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
    let engine: any CoreEngineClient
    @Environment(AppSettings.self) private var settings: AppSettings?
    @State private var showingPanel = false
    @State private var hovered = false
    @State private var anchorView: NSView?
    @Environment(\.isEnabled) private var isEnabled

    private var activeThoughtLabel: String? {
        guard let catalog else { return chat.thoughtLevelName ?? chat.thoughtLevel }
        let id = chat.modelId ?? catalog.models.first(where: { $0.name == chat.model })?.id
        let effort = catalog.effort(for: id, agent: chat.agent)
        let value: String? = {
            if let saved = chat.thoughtLevel,
               effort.levels.contains(where: { $0.value == saved }) {
                return saved
            }
            return effort.current
        }()
        return effort.levels.first { $0.value == value }?.name
    }

    private var activeNonDefaultSpeedLabel: String? {
        let value: String?
        let levels: [ConfigOptionChoice]
        if let catalog {
            let id = chat.modelId ?? catalog.models.first(where: { $0.name == chat.model })?.id
            let spec = catalog.speedOptions(for: id)
            levels = spec.levels
            if let saved = chat.speed, levels.contains(where: { $0.value == saved }) {
                value = saved
            } else {
                value = spec.current
            }
        } else {
            value = chat.speed
            levels = []
        }
        guard SessionCatalog.isNonDefaultSpeed(value) else { return nil }
        return levels.first(where: { $0.value == value })?.name ?? chat.speedName ?? value
    }

    private var summaryTitle: String {
        let compactName = ModelEntry(ModelOption(id: chat.modelId ?? chat.model, name: chat.model)).title
        let thought = activeThoughtLabel.flatMap { t in
            (!t.isEmpty && !compactName.localizedCaseInsensitiveContains(t)) ? t : nil
        }
        let speed = activeNonDefaultSpeedLabel
        if chat.agent == .codex {
            let parts = [thought, speed].compactMap { $0 }
            return parts.isEmpty ? compactName : "\(compactName) (\(parts.joined(separator: " · ")))"
        }
        var result = compactName
        if let thought { result += " " + thought }
        if let speed { result += " · " + speed }
        return result
    }

    private var fullLabel: String {
        [chat.modelId ?? chat.model, activeThoughtLabel, activeNonDefaultSpeedLabel]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Button {
            if let catalog, !catalog.models.isEmpty, catalog.usesModelPanel(for: chat.agent), settings != nil {
                showingPanel = true
            } else {
                presentMenu()
            }
        } label: {
            Text(summaryTitle)
                .font(DS.Typography.controlMedium)
                .foregroundStyle(hovered ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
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
        .fixedSize(horizontal: false, vertical: true)
        .opacity(isEnabled ? 1.0 : 0.55)
        .onHover { hovered = $0 }
        .help("模型与思考强度：\(fullLabel)")
        .accessibilityLabel("模型与思考强度：\(fullLabel)")
        .popover(isPresented: $showingPanel, arrowEdge: .top) {
            if let catalog, let settings {
                ModelPanel(agent: chat.agent, catalog: catalog, engine: engine, settings: settings, target: .conversation(chat))
            }
        }
    }

    static func buildMenu(
        chat: Conversation,
        catalog: SessionCatalog?,
        summaryTitle: String,
        target: ModelConfigActionTarget
    ) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if let catalog, !catalog.models.isEmpty || !catalog.thoughtLevels.isEmpty || !catalog.speeds.isEmpty {
            let options = ModelMenu(chat: chat, catalog: catalog)
            add(options.main, to: menu, chat: chat, summaryTitle: summaryTitle, target: target)
            if !options.more.isEmpty {
                menu.addItem(.separator())
                let moreTitle = chat.agent == .codex ? "更多模型" : "更多"
                let more = menu.addItem(withTitle: moreTitle, action: nil, keyEquivalent: "")
                let submenu = NSMenu()
                submenu.autoenablesItems = false
                add(options.more, to: submenu, chat: chat, summaryTitle: summaryTitle, target: target)
                more.submenu = submenu
                if options.more.contains(where: { $0.selected != nil }) { more.state = .on }
            }
            if !options.speeds.isEmpty {
                menu.addItem(.separator())
                let selectedSpeed = options.speeds.first(where: \.selected)
                let speedTitle: String = {
                    if let selectedSpeed {
                        return "响应速度 · \(selectedSpeed.option.name)"
                    }
                    return "响应速度"
                }()
                let speedItem = menu.addItem(withTitle: speedTitle, action: nil, keyEquivalent: "")
                let speedSubmenu = NSMenu()
                speedSubmenu.autoenablesItems = false
                for speedChoice in options.speeds {
                    speedSubmenu.addItem(target.speedItem(for: speedChoice))
                }
                speedItem.submenu = speedSubmenu
            }
        } else {
            let current = menu.addItem(withTitle: chat.model, action: nil, keyEquivalent: "")
            current.state = .on
            current.isEnabled = false
            menu.addItem(withTitle: "正在等待 \(chat.agent.rawValue) 通过 ACP 返回模型列表",
                         action: nil, keyEquivalent: "").isEnabled = false
        }
        return menu
    }

    private func presentMenu() {
        guard isEnabled, let anchorView else { return }
        let target = ModelConfigActionTarget(chat: chat)
        let menu = Self.buildMenu(chat: chat, catalog: catalog, summaryTitle: summaryTitle, target: target)
        withExtendedLifetime(target) { menu.show(above: anchorView) }
    }

    private static func add(
        _ groups: [ModelMenu.Group],
        to menu: NSMenu,
        chat: Conversation,
        summaryTitle: String,
        target: ModelConfigActionTarget
    ) {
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
final class ModelConfigActionTarget: NSObject {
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

    func speedItem(for choice: ModelMenu.SpeedChoice) -> NSMenuItem {
        let item = NSMenuItem(title: choice.option.name, action: #selector(selectSpeed(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = choice
        item.state = choice.selected ? .on : .off
        item.toolTip = choice.option.description
        if choice.isDefault { item.annotate("默认") }
        return item
    }

    @objc private func selectChoice(_ sender: NSMenuItem) {
        (sender.representedObject as? ModelMenu.Choice)?.apply(to: chat)
    }

    @objc private func selectSpeed(_ sender: NSMenuItem) {
        (sender.representedObject as? ModelMenu.SpeedChoice)?.apply(to: chat)
    }
}

extension ModeOption {
    static let permissionProfilePrefix = "permission-profile:"

    var isCustomPermissionProfile: Bool {
        id.hasPrefix(Self.permissionProfilePrefix)
    }

    var localizedTitle: String {
        Self.localizedTitle(id: id, fallback: name)
    }

    var localizedDescription: String? {
        switch id {
        case "default":
            "编辑文件与执行命令前按权限设置询问"
        case "accept-edits":
            "自动批准工作区内的文件编辑，无需每次确认"
        case "auto":
            "自动批准文件编辑与安全命令，仅在不可逆操作前询问"
        case "plan":
            "执行任务前先进行审慎规划"
        case "read-only":
            "编辑文件与访问互联网前均需确认"
        case "workspace-write":
            "允许编辑工作区文件；写入工作区外或访问网络前询问"
        case "agent":
            "仅对检测到潜在风险的操作请求确认"
        case "agent-full-access", "dangerously-skip-permissions":
            "无限制自动批准全部文件编辑、命令与工具权限请求"
        default:
            description
        }
    }

    static func localizedTitle(id: String, fallback: String? = nil) -> String {
        switch id {
        case "default": return "默认权限"
        case "accept-edits": return "自动允许编辑"
        case "auto": return "自动审批"
        case "plan": return "规划模式"
        case "read-only": return "只读权限"
        case "workspace-write": return "工作区读写"
        case "agent": return "自动审查"
        case "agent-full-access", "dangerously-skip-permissions": return "完全访问权限"
        default:
            if id.hasPrefix(permissionProfilePrefix) {
                if let fallback, !fallback.isEmpty, fallback != id {
                    return fallback
                }
                let stripped = String(id.dropFirst(permissionProfilePrefix.count))
                return stripped.isEmpty ? id : stripped
            }
            if let fallback, !fallback.isEmpty { return fallback } else { return id }
        }
    }
}

struct AccessModePicker: View {
    let chat: Conversation
    let catalog: SessionCatalog?
    @State private var hovered = false
    @State private var anchorView: NSView?
    @Environment(\.isEnabled) private var isEnabled

    private var shouldDisplay: Bool {
        if let catalog {
            return !catalog.modes.isEmpty || chat.modeId != nil || chat.modeName != nil
        }
        return true
    }

    private var activeOption: ModeOption? {
        guard let catalog, !catalog.modes.isEmpty else { return nil }
        let activeId = chat.modeId ?? catalog.currentModeId
        if let activeId, let matched = catalog.modes.first(where: { $0.id == activeId }) {
            return matched
        }
        if let name = chat.modeName, let matched = catalog.modes.first(where: { $0.name == name }) {
            return matched
        }
        return catalog.modes.first
    }

    private var summaryTitle: String {
        if let option = activeOption {
            return option.localizedTitle
        }
        if let modeId = chat.modeId, !modeId.isEmpty {
            return ModeOption.localizedTitle(id: modeId, fallback: chat.modeName)
        }
        if let explicit = chat.modeName, !explicit.isEmpty {
            return explicit
        }
        return "默认权限"
    }

    private var tooltipText: String {
        if let desc = activeOption?.localizedDescription, !desc.isEmpty {
            return "访问权限：\(summaryTitle) — \(desc)"
        }
        return "访问权限：\(summaryTitle)"
    }

    var body: some View {
        if shouldDisplay {
            Button {
                presentMenu()
            } label: {
                Text(summaryTitle)
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(hovered ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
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
            .fixedSize(horizontal: false, vertical: true)
            .opacity(isEnabled ? 1.0 : 0.55)
            .onHover { hovered = $0 }
            .help(tooltipText)
            .accessibilityLabel("选择访问权限，当前为 \(summaryTitle)")
        }
    }

    static func buildMenu(
        chat: Conversation,
        catalog: SessionCatalog?,
        summaryTitle: String,
        target: AccessModeActionTarget
    ) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if let catalog, !catalog.modes.isEmpty {
            let activeId = chat.modeId
                ?? catalog.modes.first(where: { $0.name == chat.modeName })?.id
                ?? catalog.currentModeId
            let standardModes = catalog.modes.filter { !$0.isCustomPermissionProfile }
            let customProfiles = catalog.modes.filter(\.isCustomPermissionProfile)

            func makeModeItem(_ option: ModeOption) -> NSMenuItem {
                let item = NSMenuItem(
                    title: option.localizedTitle,
                    action: #selector(AccessModeActionTarget.selectMode(_:)),
                    keyEquivalent: ""
                )
                item.target = target
                item.representedObject = option
                item.state = option.id == activeId ? .on : .off
                item.toolTip = option.localizedDescription
                item.isEnabled = true
                return item
            }

            for option in standardModes {
                menu.addItem(makeModeItem(option))
            }
            if !customProfiles.isEmpty {
                if !standardModes.isEmpty {
                    menu.addItem(.separator())
                }
                menu.addItem(.sectionHeader(title: "自定义权限配置"))
                for option in customProfiles {
                    menu.addItem(makeModeItem(option))
                }
            }
        } else {
            let current = menu.addItem(withTitle: summaryTitle, action: nil, keyEquivalent: "")
            current.state = .on
            current.isEnabled = false
            menu.addItem(
                withTitle: "正在等待 \(chat.agent.rawValue) 通过 ACP 返回访问权限选项",
                action: nil,
                keyEquivalent: ""
            ).isEnabled = false
        }

        return menu
    }

    private func presentMenu() {
        guard isEnabled, let anchorView else { return }
        let target = AccessModeActionTarget(chat: chat)
        let menu = Self.buildMenu(chat: chat, catalog: catalog, summaryTitle: summaryTitle, target: target)
        withExtendedLifetime(target) {
            menu.show(above: anchorView)
        }
    }
}

@MainActor
final class AccessModeActionTarget: NSObject {
    let chat: Conversation

    init(chat: Conversation) {
        self.chat = chat
    }

    @objc func selectMode(_ sender: NSMenuItem) {
        guard let option = sender.representedObject as? ModeOption else { return }
        chat.modeId = option.id
        chat.modeName = option.name
        chat.bumpRevision()
    }
}
