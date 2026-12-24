import AppKit
import SololabCore
import SwiftUI

struct ModelPanel: View {
    enum Target {
        case conversation(Conversation)
        case defaults(WorkbenchStore)
    }

    let agent: Agent
    let catalog: SessionCatalog
    let engine: any CoreEngineClient
    let settings: AppSettings
    let target: Target
    private let directory: ModelDirectory

    init(agent: Agent, catalog: SessionCatalog, engine: any CoreEngineClient, settings: AppSettings, target: Target) {
        self.agent = agent
        self.catalog = catalog
        self.engine = engine
        self.settings = settings
        self.target = target
        // Parse namespaces and variant suffixes with the incoming catalog.
        // Typing and moving the highlight only filter the prepared entries.
        directory = ModelDirectory(catalog.models)
    }

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var filter = ModelDirectory.Filter.all
    @State private var expanded = Set<ModelDirectory.Group>()
    @State private var highlight: String?
    @State private var pending: String?
    @State private var failure: String?

    private var chat: Conversation? {
        if case let .conversation(chat) = target { return chat }
        return nil
    }

    private var selected: String? {
        if let chat { return chat.modelId ?? catalog.currentModelId }
        return catalog.resolvedDefaultModelId(preferred: settings.defaultModelId(for: agent))
    }

    private var thought: String? {
        if let chat { return chat.thoughtLevel }
        return settings.defaultThoughtLevel(for: agent)
    }

    private var speed: String? {
        if let chat { return chat.speed }
        return settings.defaultSpeed(for: agent)
    }

    private var favorites: [String] { settings.favoriteModelIds[agent] ?? [] }
    private var recent: [String] { settings.recentModelIds[agent] ?? [] }

    var body: some View {
        let sections = directory.sections(query: query, filter: filter, favorites: favorites,
                                          recent: recent, selected: selected)
        let visible = sections.flatMap { $0.entries + (expanded.contains($0.id) ? $0.variants : []) }
        let ids = visible.map(\.id)
        VStack(alignment: .leading, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.md) {
                SearchField("搜索模型或服务商…", text: $query, focus: $focused) {
                    if let id = highlight, ids.contains(id) { choose(id) }
                    else if let first = ids.first { choose(first) }
                }
                if directory.providers.count > 1 || !favorites.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: DS.Space.xs) {
                            chip("全部", .all)
                            chip("★ 收藏", .favorites)
                            ForEach(directory.providers, id: \.self) { provider in
                                chip(provider.isEmpty ? "其他" : provider, .provider(provider))
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .padding(.horizontal, DS.Space.lg)
            .padding(.top, DS.Space.lg)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DS.Space.xxs) {
                        if chat == nil && query.isEmpty && filter == .all {
                            followDefault
                        }
                        ForEach(sections) { section in
                            Text(section.title)
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(DS.Color.contentSecondary)
                                .padding(.horizontal, DS.Space.md)
                                .padding(.top, DS.Space.sm)
                            rows(section.entries)
                            if !section.variants.isEmpty {
                                variantToggle(section)
                                if expanded.contains(section.id) { rows(section.variants) }
                            }
                        }
                        if sections.isEmpty {
                            Text(filter == .favorites && query.isEmpty ? "还没有收藏模型" : "没有匹配的模型")
                                .font(DS.Typography.control)
                                .foregroundStyle(DS.Color.contentSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, DS.Space.xxl)
                        }
                    }
                    .padding(.horizontal, DS.Space.md)
                }
                .onChange(of: highlight) { _, id in
                    if let id { scroll.scrollTo(id) }
                }
            }
            footer
        }
        .frame(width: DS.Size.modelPopoverWidth, height: DS.Size.modelPopoverHeight)
        .background(ModelSearchKeys { key in
            guard focused else { return false }
            switch key {
            case .upArrow, .downArrow:
                highlight = ModelDirectory.move(highlight, by: key == .upArrow ? -1 : 1, in: ids)
            case .escape:
                if query.isEmpty { dismiss() } else { query = "" }
            default: return false
            }
            return true
        })
        .onAppear {
            settings.updateRecentModels(for: agent, available: catalog.models)
            highlight = selected.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
            focused = true
            if catalog.needsModelProbe(for: selected, agent: agent) { pending = selected }
        }
        .onChange(of: query) { highlight = ids.first }
        .onChange(of: filter) { highlight = ids.first }
        .onChange(of: ids) { if !ids.contains(highlight ?? "") { highlight = ids.first } }
        .onChange(of: favorites) { if favorites.isEmpty && filter == .favorites { filter = .all } }
        .task(id: pending) {
            guard let id = pending else { return }
            defer { if pending == id { pending = nil } }
            do {
                let model = try await engine.resolveModel(id, for: agent)
                guard !Task.isCancelled, pending == id else { return }
                if selected != id { apply(model, thought: thought, speed: speed, switching: true) }
            } catch {
                guard !Task.isCancelled else { return }
                if case HistoryError.Unavailable(let message) = error { failure = message }
                else { failure = error.localizedDescription }
            }
        }
    }

    private func chip(_ title: String, _ value: ModelDirectory.Filter) -> some View {
        ActionButton(String(title.prefix(20)), variant: filter == value ? .primary : .secondary) {
            filter = value
            focused = true
        }
        .help(title)
        .accessibilityLabel(filter == value ? "当前筛选，" + title : title)
    }

    private var followDefault: some View {
        Button {
            guard case let .defaults(store) = target else { return }
            pending = nil
            failure = nil
            settings.setDefaultModelId(nil, for: agent)
            settings.setDefaultThoughtLevel(nil, for: agent)
            settings.setDefaultSpeed(nil, for: agent)
            store.applyPreferredDefaultModel(for: agent)
        } label: {
            HStack(spacing: DS.Space.md) {
                Text("跟随 CLI 默认")
                Spacer()
                if settings.defaultModelId(for: agent) == nil { Image(systemName: "checkmark") }
            }
            .font(DS.Typography.controlMedium)
            .foregroundStyle(DS.Color.contentPrimary)
            .frame(height: DS.Size.controlSm)
            .padding(.horizontal, DS.Space.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rows(_ entries: [ModelEntry]) -> some View {
        ForEach(entries) { entry in
            ModelPanelRow(
                entry: entry, selected: entry.id == selected, highlighted: entry.id == highlight,
                favorite: favorites.contains(entry.id), showProvider: filter == .favorites ||
                    (filter == .all && query.isEmpty && (favorites.contains(entry.id) || recent.contains(entry.id))),
                choose: { choose(entry.id) },
                toggle: {
                    settings.toggleFavorite(entry.id, for: agent)
                    focused = true
                }
            )
            .id(entry.id)
        }
    }

    private func variantToggle(_ section: ModelDirectory.Section) -> some View {
        let open = expanded.contains(section.id)
        return Button {
            if open { expanded.remove(section.id) } else { expanded.insert(section.id) }
            focused = true
        } label: {
            Label("\(open ? "收起" : "展开") \(section.variants.count) 个快照与变体",
                  systemImage: open ? "chevron.down" : "chevron.right")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)
                .padding(.horizontal, DS.Space.md)
                .frame(height: DS.Size.controlSm)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        let model = catalog.models.first { $0.id == selected }
        return VStack(alignment: .leading, spacing: DS.Space.sm) {
            if let failure {
                Text(failure)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.statusDanger)
                    .lineLimit(3)
                    .help(failure)
            }
            if let pending {
                HStack(spacing: DS.Space.md) {
                    ProgressView().controlSize(.small)
                    Text("正在读取 \(pending) 的配置…").lineLimit(1)
                }
            } else if let model {
                if let effort = model.effort, !effort.levels.isEmpty {
                    controls("思考强度", effort, thought) {
                        apply(model, thought: $0, speed: speed)
                    }
                } else {
                    Text(model.effort == nil ? "选择模型以读取思考强度" : "该模型无思考强度选项")
                }
                if let options = model.speed, !options.levels.isEmpty {
                    controls("响应速度", options, speed) {
                        apply(model, thought: thought, speed: $0)
                    }
                }
            } else {
                Text("请选择模型")
            }
        }
        .font(DS.Typography.control)
        .foregroundStyle(DS.Color.contentSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.lg)
        .background(DS.Color.surfaceSunken)
    }

    private func controls(_ title: String, _ spec: ModelEffort, _ value: String?,
                          set: @escaping (String?) -> Void) -> some View {
        HStack(spacing: DS.Space.md) {
            Text(title)
            Spacer()
            Picker(title, selection: Binding(
                get: { chat == nil && value == nil ? "" : spec.choice(value)?.value ?? "" },
                set: { set($0.isEmpty ? nil : $0) }
            )) {
                if chat == nil { Text("跟随 CLI 默认").tag("") }
                ForEach(spec.levels, id: \.value) { option in
                    Text(option.name).tag(option.value)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func choose(_ id: String) {
        guard let model = catalog.models.first(where: { $0.id == id }) else { return }
        highlight = id
        focused = true
        failure = nil
        if model.effort == nil { pending = id }
        else {
            pending = nil
            apply(model, thought: thought, speed: speed, switching: true)
        }
    }

    private func apply(_ model: ModelOption, thought: String?, speed: String?, switching: Bool = false) {
        let selection = ModelSelection(model: model, thought: thought, speed: speed)
        switch target {
        case let .conversation(chat):
            guard chat.agent == agent, !chat.running, !chat.syncing else { return }
            selection.apply(to: chat)
        case let .defaults(store):
            if switching { settings.setDefaultModelId(model.id, for: agent) }
            settings.setDefaultThoughtLevel(thought == nil ? nil : selection.thought?.value, for: agent)
            settings.setDefaultSpeed(speed == nil ? nil : selection.speed?.value, for: agent)
            store.applyPreferredDefaultModel(for: agent)
        }
        if switching { settings.updateRecentModels(for: agent, available: catalog.models, selecting: model.id) }
    }
}

private struct ModelPanelRow: View {
    let entry: ModelEntry
    let selected: Bool
    let highlighted: Bool
    let favorite: Bool
    let showProvider: Bool
    let choose: () -> Void
    let toggle: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            Button(action: choose) {
                HStack(spacing: DS.Space.sm) {
                    Text(entry.title).lineLimit(1).truncationMode(.middle)
                        .font(selected ? DS.Typography.controlMedium : DS.Typography.control)
                        .foregroundStyle(DS.Color.contentPrimary)
                    Spacer(minLength: DS.Space.xs)
                    if showProvider && !entry.provider.isEmpty {
                        Text(entry.provider)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                    if selected {
                        Image(systemName: "checkmark")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.accent)
                    }
                }
                .frame(height: DS.Size.controlMd)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(entry.id)
            .accessibilityLabel(entry.id)
            .accessibilityAddTraits(selected ? .isSelected : [])
            Group {
                IconButton(favorite ? "star.fill" : "star", label: favorite ? "取消收藏" : "收藏模型",
                           size: .mini, action: toggle)
            }
            .opacity(hovered || highlighted || favorite ? 1 : 0)
        }
        .padding(.horizontal, DS.Space.md)
        .background {
            if highlighted || hovered {
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(highlighted ? DS.Color.surfaceSelected : DS.Color.surfaceHover)
            }
        }
        .onHover { hovered = $0 }
    }
}

/// TextKit consumes arrow keys before SwiftUI receives move commands. Limit the
/// monitor to this popover and leave marked text and modified keys to the editor.
private struct ModelSearchKeys: NSViewRepresentable {
    let handle: (KeyEquivalent) -> Bool

    final class Anchor: NSView {
        var monitor: Any?
        var handle: ((KeyEquivalent) -> Bool)?
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak anchor] event in
            guard let anchor, let window = anchor.window, window == event.window,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
            let key: KeyEquivalent
            switch event.specialKey {
            case .upArrow: key = .upArrow
            case .downArrow: key = .downArrow
            default:
                guard event.keyCode == 53 else { return event }
                key = .escape
            }
            return anchor.handle?(key) == true ? nil : event
        }
        return anchor
    }

    func updateNSView(_ nsView: Anchor, context: Context) { nsView.handle = handle }

    static func dismantleNSView(_ nsView: Anchor, coordinator: ()) {
        if let monitor = nsView.monitor { NSEvent.removeMonitor(monitor) }
        nsView.handle = nil
    }
}
