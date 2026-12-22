import AppKit
import Foundation
import SololabCore
import SwiftUI

enum ArchivedChatFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case codex = "Codex"
    case agy = "Antigravity"
    case grok = "Grok Build"
    case pi = "Pi"

    var id: String { rawValue }

    func matches(_ agent: Agent) -> Bool {
        switch self {
        case .all: true
        case .codex: agent == .codex
        case .agy: agent == .agy
        case .grok: agent == .grok
        case .pi: agent == .pi
        }
    }
}

struct ArchivedChatItem: Identifiable, Sendable {
    enum Source: Sendable {
        case native(agent: Agent, entry: HistoryEntry)
        case local(ArchivedChatRecord)
    }

    let source: Source

    var id: String {
        switch source {
        case let .native(agent, entry):
            return "native:\(agent.rawValue):\(entry.native.sessionId)"
        case let .local(record):
            return "local:\(record.chat.id)"
        }
    }

    var agent: Agent {
        switch source {
        case let .native(agent, _):
            return agent
        case let .local(record):
            return Agent(provider: record.chat.provider)
        }
    }

    var title: String {
        let raw: String
        switch source {
        case let .native(_, entry):
            raw = entry.title
        case let .local(record):
            raw = record.chat.title
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名会话" : trimmed
    }

    var native: NativeSession? {
        switch source {
        case let .native(_, entry):
            return entry.native
        case let .local(record):
            return record.chat.native
        }
    }

    var projectName: String? {
        switch source {
        case .native:
            return nil
        case let .local(record):
            return record.chat.project
        }
    }

    var cwd: String? {
        native?.cwd
    }

    var isNativeArchive: Bool {
        if case .native = source { return true }
        return false
    }

    var archiveKindLabel: String {
        isNativeArchive ? "原生归档" : "本地隐藏"
    }

    let sortTimestamp: TimeInterval

    init(source: Source) {
        self.source = source
        switch source {
        case let .native(_, entry):
            sortTimestamp = ArchivedDateParser.parseISO8601(entry.updatedAt)?.timeIntervalSince1970 ?? 0
        case let .local(record):
            sortTimestamp = record.archivedAt > 0 ? record.archivedAt : (record.chat.lastReplyAt ?? 0)
        }
    }

    var displayDate: Date? {
        let ts = sortTimestamp
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    var localRecord: ArchivedChatRecord? {
        if case let .local(record) = source { return record }
        return nil
    }
}

enum ArchivedDateParser {
    static func parseISO8601(_ raw: String) -> Date? {
        guard !raw.isEmpty else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw))
            ?? (try? Date.ISO8601FormatStyle().parse(raw))
    }

    static func displayHomeRelativePath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

struct ArchivedChatSources: Equatable {
    let nativeEntries: [Agent: [HistoryEntry]]
    let local: [ArchivedChatRecord]

    func sortedItems() -> [ArchivedChatItem] {
        var nativeCodexIDs = Set<String>()
        var combined: [ArchivedChatItem] = []

        for (agent, entries) in nativeEntries {
            for entry in entries {
                if agent == .codex {
                    nativeCodexIDs.insert(entry.native.sessionId)
                }
                combined.append(ArchivedChatItem(source: .native(agent: agent, entry: entry)))
            }
        }

        for record in local {
            if record.chat.provider == .codex,
               let sid = record.chat.native?.sessionId,
               nativeCodexIDs.contains(sid) {
                continue
            }
            combined.append(ArchivedChatItem(source: .local(record)))
        }

        return combined.sorted { lhs, rhs in
            if lhs.sortTimestamp != rhs.sortTimestamp {
                return lhs.sortTimestamp > rhs.sortTimestamp
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }
}

// Keep one layout child per record so SwiftUI can skip offscreen controls.
struct ArchivedChatRows<Row: View>: View {
    let items: [ArchivedChatItem]
    @ViewBuilder let row: (ArchivedChatItem) -> Row

    var body: some View {
        let firstID = items.first?.id
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                row(item)
                    .overlay(alignment: .top) {
                        if item.id != firstID {
                            Divider()
                        }
                    }
            }
        }
    }
}

struct ArchivedChatRow: View {
    let item: ArchivedChatItem
    let isBusy: Bool
    let preview: () -> Void
    let restore: () -> Void

    var body: some View {
        let metadataText = rowSubtitle(for: item)

        return HStack(spacing: DS.Space.md) {
            AgentBadge(agent: item.agent, style: .mark)

            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(item.title)
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(metadataText)
                    .font(DS.Typography.caption.monospacedDigit())
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: DS.Space.md)

            HStack(spacing: DS.Space.sm) {
                ActionButton("查看", variant: .secondary) {
                    preview()
                }
                .disabled(isBusy)
                .fixedSize()

                ActionButton(isBusy ? "恢复中…" : "取消归档", variant: .secondary) {
                    restore()
                }
                .disabled(isBusy)
                .fixedSize()
            }
        }
        .padding(.vertical, DS.Space.md)
    }

    private func rowSubtitle(for item: ArchivedChatItem) -> String {
        var parts: [String] = [item.agent.rawValue, item.archiveKindLabel]
        if let project = item.projectName, !project.isEmpty {
            parts.append(project)
        } else if let cwd = item.cwd, !cwd.isEmpty {
            parts.append(ArchivedDateParser.displayHomeRelativePath(cwd))
        }
        if let date = item.displayDate {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }
}

struct ArchivedChatsSettings: View {
    @Bindable var store: WorkbenchStore
    let engine: RustCoreEngineClient
    @Bindable var settings: AppSettings

    @State private var filter: ArchivedChatFilter = .all
    @State private var query = ""
    @State private var nativeEntries: [Agent: [HistoryEntry]] = [:]
    @State private var loadingNative = false
    @State private var nativeError: String?
    @State private var actionError: String?
    @State private var busyItemIDs: Set<String> = []
    @State private var previewItem: ArchivedChatItem?

    @State private var allItems: [ArchivedChatItem] = []

    private var filteredItems: [ArchivedChatItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && filter == .all { return allItems }
        return allItems.filter { item in
            guard filter.matches(item.agent) else { return false }
            guard !trimmed.isEmpty else { return true }
            let fields = [
                item.title,
                item.agent.rawValue,
                item.archiveKindLabel,
                item.projectName ?? "",
                item.cwd ?? "",
                item.native?.sessionId ?? ""
            ]
            return fields.contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            policyBanner
            filterBar

            if let actionError {
                inlineBanner(
                    icon: "exclamationmark.circle.fill",
                    tint: DS.Color.statusDanger,
                    message: actionError
                ) {
                    ActionButton("关闭", variant: .secondary) {
                        self.actionError = nil
                    }
                    .fixedSize()
                }
            }

            if let nativeError {
                inlineBanner(
                    icon: "exclamationmark.triangle.fill",
                    tint: DS.Color.statusWarning,
                    message: "无法读取 Codex 原生归档会话：\(nativeError)"
                ) {
                    ActionButton("重试", variant: .secondary) {
                        Task { await refreshArchived() }
                    }
                    .fixedSize()
                }
            }

            archivedListSection
        }
        .onChange(of: ArchivedChatSources(nativeEntries: nativeEntries, local: store.archivedLocalChats),
                  initial: true) { _, sources in
            allItems = sources.sortedItems()
        }
        .task {
            await refreshArchived()
        }
        .sheet(item: $previewItem) { item in
            ArchivedChatPreviewSheet(
                item: item,
                engine: engine,
                settings: settings,
                isUnarchiving: busyItemIDs.contains(item.id),
                onUnarchive: {
                    let ok = await unarchive(item)
                    if ok {
                        previewItem = nil
                    }
                }
            )
            .preferredColorScheme(settings.colorScheme)
        }
    }

    private var policyBanner: some View {
        HStack(alignment: .top, spacing: DS.Space.md) {
            Image(systemName: "archivebox")
                .font(DS.Typography.controlMedium)
                .foregroundStyle(DS.Color.accent)
                .frame(width: DS.Size.iconLg)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("原生归档与本地隐藏")
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                Text("Codex 会话直接通过 ACP 调用原生归档，与 Codex 客户端保持一致；其他暂不支持原生归档的 CLI 会话会在 SoloLab 中本地隐藏并保留记录，随时可在此查看或恢复。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Space.lg)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private var filterBar: some View {
        HStack(spacing: DS.Space.md) {
            Picker("CLI 筛选", selection: $filter) {
                ForEach(ArchivedChatFilter.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()

            SearchField("筛选已归档聊天", text: $query)

            if loadingNative {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("正在加载已归档聊天")
            }

            ActionButton("刷新", systemImage: "arrow.clockwise", variant: .secondary) {
                Task { await refreshArchived() }
            }
            .disabled(loadingNative)
            .fixedSize()
        }
    }

    private var archivedListSection: some View {
        let items = filteredItems
        return VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.sm) {
                Text("已归档会话")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                Text("\(items.count)")
                    .font(DS.Typography.caption.monospacedDigit())
                    .foregroundStyle(DS.Color.contentTertiary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.Space.xs)

            if items.isEmpty {
                emptyState
            } else {
                ArchivedChatRows(items: items) { item in
                    ArchivedChatRow(item: item, isBusy: busyItemIDs.contains(item.id)) {
                        previewItem = item
                    } restore: {
                        Task { _ = await unarchive(item) }
                    }
                }
                .padding(.horizontal, DS.Space.xl)
                .padding(.vertical, DS.Space.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            if loadingNative && allItems.isEmpty {
                HStack(spacing: DS.Space.md) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在通过 ACP 读取已归档聊天…")
                        .font(DS.Typography.control)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
            } else if allItems.isEmpty {
                Text("暂无已归档聊天")
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                Text("在侧边栏中归档会话后，会汇总显示在这里。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            } else {
                Text("没有匹配的已归档聊天")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
        }
        .padding(DS.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private func inlineBanner<Trailing: View>(
        icon: String,
        tint: Color,
        message: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: DS.Space.md) {
            Image(systemName: icon)
                .font(DS.Typography.controlMedium)
                .foregroundStyle(tint)
            Text(message)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(DS.Space.lg)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private func refreshArchived() async {
        store.reloadArchivedLocalChats()
        guard !loadingNative else { return }
        loadingNative = true
        defer { loadingNative = false }
        do {
            let codexArchived = try await engine.archivedHistory(for: .codex)
            nativeEntries[.codex] = codexArchived
            nativeError = nil
        } catch {
            nativeError = String(describing: error)
        }
    }

    @discardableResult
    private func unarchive(_ item: ArchivedChatItem) async -> Bool {
        guard !busyItemIDs.contains(item.id) else { return false }
        busyItemIDs.insert(item.id)
        defer { busyItemIDs.remove(item.id) }
        actionError = nil

        switch item.source {
        case let .native(agent, entry):
            do {
                _ = try await store.unarchiveNativeChat(entry, for: agent)
                nativeEntries[agent]?.removeAll { $0.native.sessionId == entry.native.sessionId }
                return true
            } catch {
                actionError = "取消归档「\(item.title)」失败：\(error)"
                return false
            }
        case let .local(record):
            if store.unarchiveLocalChat(id: record.chat.id) != nil {
                return true
            }
            actionError = "未能恢复本地归档聊天「\(item.title)」。"
            return false
        }
    }
}

private struct ArchivedChatPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: ArchivedChatItem
    let engine: RustCoreEngineClient
    @Bindable var settings: AppSettings
    let isUnarchiving: Bool
    let onUnarchive: () async -> Void

    @State private var blocks: [Block] = []
    @State private var loading = false
    @State private var loadError: String?
    @State private var copiedSessionID = false

    private var savedDraft: String {
        item.localRecord?.chat.draft.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)
            contentBody
        }
        .frame(minWidth: 560, idealWidth: 700, minHeight: 420, idealHeight: 560)
        .background(DS.Color.surfaceCanvas)
        .environment(settings)
        .task(id: item.id) {
            await loadTranscript()
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: DS.Space.md) {
            AgentBadge(agent: item.agent, showsName: true)

            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(item.title)
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(headerSubtitle)
                    .font(DS.Typography.caption.monospacedDigit())
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: DS.Space.md)

            HStack(spacing: DS.Space.sm) {
                if let sessionId = item.native?.sessionId {
                    IconButton(copiedSessionID ? "checkmark" : "doc.on.doc", label: copiedSessionID ? "已复制会话 ID" : "复制会话 ID") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(sessionId, forType: .string)
                        copiedSessionID = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copiedSessionID = false
                        }
                    }
                    .help("复制会话 ID：\(sessionId)")
                }

                ActionButton(isUnarchiving ? "恢复中…" : "取消归档", variant: .primary) {
                    Task { await onUnarchive() }
                }
                .disabled(isUnarchiving)
                .fixedSize()

                ActionButton("关闭", variant: .secondary) {
                    dismiss()
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.vertical, DS.Space.lg)
    }

    private var headerSubtitle: String {
        var parts: [String] = [item.archiveKindLabel]
        if let project = item.projectName, !project.isEmpty {
            parts.append(project)
        } else if let cwd = item.cwd, !cwd.isEmpty {
            parts.append(ArchivedDateParser.displayHomeRelativePath(cwd))
        }
        if let date = item.displayDate {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }

    private var contentBody: some View {
        let turns = TurnGrouping.build(blocks: blocks, isSessionRunning: false)

        return ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                if loading {
                    HStack(spacing: DS.Space.md) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在通过 ACP 读取聊天记录…")
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                    .padding(.vertical, DS.Space.xxl)
                } else if let loadError {
                    VStack(alignment: .leading, spacing: DS.Space.md) {
                        HStack(spacing: DS.Space.sm) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(DS.Typography.controlMedium)
                                .foregroundStyle(DS.Color.statusWarning)
                            Text("无法读取归档会话正文")
                                .font(DS.Typography.controlMedium)
                                .foregroundStyle(DS.Color.contentPrimary)
                        }
                        Text(loadError)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("仍可点击右上角「取消归档」将其恢复到侧边栏后继续查看。")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                        ActionButton("重试读取", variant: .secondary) {
                            Task { await loadTranscript() }
                        }
                        .fixedSize()
                    }
                    .padding(DS.Space.xl)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
                } else if !turns.isEmpty {
                    ForEach(turns) { turn in
                        ConversationTurnView(
                            turn: turn,
                            agent: item.agent,
                            workspaceName: item.projectName,
                            answer: { _ in }
                        )
                    }
                } else if !savedDraft.isEmpty {
                    VStack(alignment: .leading, spacing: DS.Space.sm) {
                        Text("已保存草稿")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                        Text(savedDraft)
                            .font(DS.Typography.bodyReading)
                            .foregroundStyle(DS.Color.contentPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(DS.Space.xl)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
                } else {
                    Text("此归档会话暂无对话内容。")
                        .font(DS.Typography.control)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .padding(.vertical, DS.Space.xxl)
                }
            }
            .padding(DS.Space.xxl)
            .frame(maxWidth: DS.Size.readingMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
    }

    private func loadTranscript() async {
        loadError = nil
        if let record = item.localRecord, !record.chat.blocks.isEmpty {
            blocks = record.chat.blocks.map(Block.init)
            return
        }
        guard let native = item.native else {
            blocks = []
            return
        }
        loading = true
        defer { loading = false }
        do {
            blocks = try await engine.readArchivedHistory(native, for: item.agent)
        } catch {
            loadError = String(describing: error)
        }
    }
}
