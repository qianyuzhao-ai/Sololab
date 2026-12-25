import SwiftUI

struct RightSidebarChangesTabView: View {
    let controller: RightSidebarController
    let chat: Conversation
    let store: WorkbenchStore

    var body: some View {
        VStack(spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.xs) {
                Picker("变更范围", selection: Binding(get: { controller.scope }, set: controller.setScope)) {
                    Text("本会话改动").tag(InspectorScope.session)
                    Text("Git 未提交").tag(InspectorScope.git)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if controller.scope == .git {
                    IconButton("arrow.clockwise", label: "刷新变更", size: .mini) { controller.refresh() }
                        .disabled(controller.root == nil || controller.refreshingGit)
                }
            }
            .padding(.horizontal, DS.Space.md)

            if controller.scope == .session {
                if controller.session.changes.isEmpty {
                    InspectorMessage("本会话暂无文件改动")
                } else {
                    let duplicates = InspectorLabel.duplicates(controller.session.changes.map(\.path))
                    ScrollView {
                        LazyVStack(spacing: DS.Space.xxs) {
                            ForEach(controller.session.changes) { change in
                                sessionRow(change, duplicates: duplicates)
                            }
                        }
                        .padding(.horizontal, DS.Space.sm)
                    }
                    .scrollEdgeEffectStyle(.soft, for: .all)
                }
            } else {
                InspectorWorkspaceContent(controller: controller, chat: chat, store: store) {
                    gitList
                }
            }
        }
    }

    private func sessionRow(_ change: SessionFileChange, duplicates: Set<String>) -> some View {
        let item = InspectorSelection(path: change.path, source: .session)
        let step = change.edits.last?.stepID
        return SidebarRow(
            InspectorLabel.file(change.path, duplicates: duplicates), selected: controller.selection == item,
            muted: change.restored, density: .compact, truncation: .middle, action: { controller.select(item) }
        ) {
            Image(systemName: change.restored ? "arrow.uturn.backward" : "doc.text")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
        } trailing: {
            HStack(spacing: DS.Space.xxs) {
                if change.restored {
                    Text("已还原").font(DS.Typography.caption).foregroundStyle(DS.Color.contentTertiary)
                } else if let stats = change.stats {
                    DiffStatLabel(added: stats.added, removed: stats.removed)
                } else {
                    Text("\(change.edits.count) 处改动")
                        .monospacedDigit()
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
                if let step {
                    IconButton("scope", label: "定位最近一次编辑", size: .mini) {
                        controller.navigation.go(to: .tool(step))
                    }
                }
                InspectorReferenceButton(item: item, controller: controller, chat: chat)
            }
        }
        .help(change.path)
        .contextMenu { InspectorFileMenu(item: item, controller: controller, chat: chat, stepID: step) }
    }

    @ViewBuilder private var gitList: some View {
        switch controller.git {
        case .idle: ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notARepository: InspectorMessage("当前目录未初始化 Git 仓库")
        case let .unavailable(message): InspectorMessage(message)
        case let .files(files) where files.isEmpty: InspectorMessage("没有未提交的改动")
        case let .files(files):
            let duplicates = InspectorLabel.duplicates(files.map(\.path))
            let sessionPaths = Set(controller.session.changes.map(\.path))
            ScrollView {
                LazyVStack(spacing: DS.Space.xxs) {
                    ForEach(files) { file in
                        gitRow(file, duplicates: duplicates, inSession: sessionPaths.contains(file.path))
                    }
                }
                .padding(.horizontal, DS.Space.sm)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
        }
    }

    private func gitRow(_ file: GitFileChange, duplicates: Set<String>, inSession: Bool) -> some View {
        let item = InspectorSelection(path: file.path, source: .git)
        let tooltip = [file.status.title, file.originalPath, file.path, inSession ? "本对话" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return SidebarRow(
            InspectorLabel.file(file.path, duplicates: duplicates), selected: controller.selection == item, density: .compact,
            truncation: .middle, action: { controller.select(item) }
        ) {
            Text(file.status.rawValue)
                .font(DS.Typography.code)
                .foregroundStyle(file.status == .conflicted ? DS.Color.statusDanger : DS.Color.contentSecondary)
                .accessibilityLabel(file.status.title)
            if inSession { InspectorDot(color: DS.Color.contentTertiary, label: "本对话") }
        } trailing: {
            HStack(spacing: DS.Space.xxs) {
                if let stats = file.stats { DiffStatLabel(added: stats.added, removed: stats.removed) }
                InspectorReferenceButton(item: item, controller: controller, chat: chat)
                    .disabled(file.status == .deleted)
            }
        }
        .help(tooltip)
        .contextMenu { InspectorFileMenu(item: item, controller: controller, chat: chat) }
    }
}

enum InspectorLabel {
    static func duplicates(_ paths: [String]) -> Set<String> {
        var seen: Set<String> = []
        var duplicate: Set<String> = []
        for path in paths {
            let name = (path as NSString).lastPathComponent
            if !seen.insert(name).inserted { duplicate.insert(name) }
        }
        return duplicate
    }

    static func file(_ value: String, duplicates: Set<String>) -> String {
        let name = (value as NSString).lastPathComponent
        return path(duplicates.contains(name) ? value : name)
    }

    static func path(_ path: String) -> String {
        path.count <= 48 ? path : String(path.prefix(16)) + "…" + String(path.suffix(31))
    }
}

struct InspectorMessage: View {
    let message: String
    init(_ message: String) { self.message = message }

    var body: some View {
        Text(message)
            .font(DS.Typography.control)
            .foregroundStyle(DS.Color.contentSecondary)
            .multilineTextAlignment(.center)
            .padding(DS.Space.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct InspectorWorkspaceContent<Content: View>: View {
    let controller: RightSidebarController
    let chat: Conversation
    let store: WorkbenchStore
    @ViewBuilder let content: () -> Content

    var body: some View {
        let missing = controller.missing
        if controller.workspace?.path == nil || missing {
            VStack(spacing: DS.Space.lg) {
                Image(systemName: missing ? "folder.badge.questionmark" : "folder")
                    .font(DS.Typography.metric)
                    .foregroundStyle(missing ? DS.Color.statusWarning : DS.Color.contentTertiary)
                Text(missing ? "原项目目录不可访问" : "未绑定工作目录")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                ActionButton(missing ? "重新定位目录" : "绑定项目目录", systemImage: "folder.badge.plus") {
                    guard let url = chooseProjectDirectory() else { return }
                    store.bindWorkspace(url, to: chat)
                    // Relocating back to the same path may leave the store's path unchanged.
                    if controller.missing { controller.refresh() }
                }
            }
            .padding(DS.Space.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if controller.root == nil {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content()
        }
    }
}
