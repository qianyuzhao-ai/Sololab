import SwiftUI

struct RightSidebarChangesTabView: View {
    let tab: RightWorkbenchTab
    let controller: RightSidebarController
    let chat: Conversation
    let store: WorkbenchStore
    let showTreeToggle: Bool
    let isTreePresented: Bool
    let toggleTree: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var selection: WorkspaceLineSelection?

    private var selectedPath: String? {
        controller.resolvedSelectedChangePath
    }

    var body: some View {
        VStack(spacing: 0) {
            subheader
            Divider()
            if controller.scope == .session {
                sessionContent
            } else {
                InspectorWorkspaceContent(controller: controller, chat: chat, store: store) {
                    gitContent
                }
            }
            if let path = selectedPath, let selection {
                let source: InspectorSource = controller.scope == .session ? .session : .git
                let item = InspectorSelection(path: path, source: source)
                let fragment = controller.scope == .session
                    ? controller.selectedSessionChange?.fragment(at: selection.section, byEdit: controller.changesByEdit)
                    : nil
                WorkspaceSelectionBar(item: item, selection: selection, fragment: fragment,
                                      controller: controller, chat: chat) {
                    self.selection = nil
                }
                .padding(.horizontal, DS.Space.lg)
                .padding(.vertical, DS.Space.sm)
                .transition(.opacity)
            }
        }
        .background(DS.Color.surfaceCanvas)
        .onChange(of: controller.changesPreviewID) { selection = nil }
        .onChange(of: controller.scope) { selection = nil }
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: selection == nil)
    }

    private var subheader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Space.sm) {
                HStack(spacing: DS.Space.xs) {
                    Text(controller.workspaceName)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(1)
                    Text("›")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                    Text("变更对比")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(1)
                }

                scopePicker(segmented: true)
                refreshButton

                Spacer(minLength: DS.Space.xs)

                if selectedPath != nil {
                    adjacentButton(-1)
                    adjacentButton(1)
                    diffLayoutControl(segmented: true)
                    changeDetailActions
                }

                treeToggleButton
            }
            .padding(.horizontal, DS.Space.lg)

            HStack(spacing: DS.Space.xs) {
                scopePicker(segmented: false)
                refreshButton

                Spacer(minLength: DS.Space.xxs)

                if selectedPath != nil {
                    adjacentButton(-1)
                    adjacentButton(1)
                    diffLayoutControl(segmented: false)
                    changeDetailActions
                }

                treeToggleButton
            }
            .padding(.horizontal, DS.Space.md)
        }
        .frame(height: DS.Size.workbenchSubheaderHeight)
    }

    @ViewBuilder private func scopePicker(segmented: Bool) -> some View {
        let binding = Binding(
            get: { controller.scope },
            set: { controller.setScope($0) }
        )
        if segmented {
            Picker("变更范围", selection: binding) {
                Text("本会话改动").tag(InspectorScope.session)
                Text("Git 未提交").tag(InspectorScope.git)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        } else {
            Picker("变更范围", selection: binding) {
                Text("本会话改动").tag(InspectorScope.session)
                Text("Git 未提交").tag(InspectorScope.git)
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .labelsHidden()
            .fixedSize()
        }
    }

    @ViewBuilder private var refreshButton: some View {
        if controller.scope == .git {
            IconButton("arrow.clockwise", label: "刷新变更", size: .mini) {
                controller.refresh()
            }
            .disabled(controller.root == nil || controller.refreshingGit)
        }
    }

    @ViewBuilder private func diffLayoutControl(segmented: Bool) -> some View {
        if segmented {
            Picker("对比排版", selection: Binding(
                get: { tab.splitDiff },
                set: { controller.setActiveTabSplitDiff($0) }
            )) {
                Text("Unified").tag(false)
                Text("Split").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        } else {
            IconButton(
                tab.splitDiff ? "rectangle.grid.1x2" : "rectangle.split.2x1",
                label: tab.splitDiff ? "切换单栏对比" : "切换双栏对比",
                size: .mini,
                isActive: tab.splitDiff
            ) {
                controller.setActiveTabSplitDiff(!tab.splitDiff)
            }
        }
    }

    @ViewBuilder private var changeDetailActions: some View {
        if let change = controller.selectedSessionChange,
           change.netDiff != nil, change.edits.count > 1 {
            IconButton(controller.changesByEdit ? "arrow.triangle.merge" : "clock.arrow.circlepath",
                       label: controller.changesByEdit ? "查看净改动" : "按轮次查看", size: .mini) {
                controller.toggleChangesByEdit()
            }
        }

        if let path = selectedPath {
            IconButton("doc.text", label: "打开完整源文件标签", size: .mini) {
                controller.openFile(path, pin: true, mode: .raw)
            }
        }
    }

    @ViewBuilder private var treeToggleButton: some View {
        if showTreeToggle {
            IconButton("sidebar.trailing", label: isTreePresented ? "收起工作区目录树" : "展开工作区目录树", size: .mini, isActive: isTreePresented) {
                toggleTree()
            }
        }
    }

    private func adjacentButton(_ delta: Int) -> some View {
        let next = controller.adjacentChange(delta)
        let forward = delta > 0
        let label = forward ? "下一个改动文件" : "上一个改动文件"
        return IconButton(forward ? "chevron.right" : "chevron.left", label: label, size: .mini) {
            if let next { controller.selectChangeFile(next) }
        }
        .disabled(next == nil)
        .help(next.map { "\(label)  \($0)" } ?? label)
    }

    @ViewBuilder private var sessionContent: some View {
        if controller.session.changes.isEmpty {
            InspectorMessage("本会话暂无文件改动")
        } else {
            let duplicates = controller.session.index.duplicateNames
            VStack(spacing: 0) {
                ScrollView(.horizontal) {
                    HStack(spacing: DS.Space.xs) {
                        ForEach(controller.session.changes) { change in
                            sessionFileChip(change, duplicates: duplicates)
                        }
                    }
                    .padding(.horizontal, DS.Space.lg)
                    .padding(.vertical, DS.Space.sm)
                }
                .background(DS.Color.surfaceShell)
                Divider()
                diffStage
            }
        }
    }

    @ViewBuilder private var gitContent: some View {
        switch controller.git {
        case .idle:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .notARepository:
            InspectorMessage("当前目录未初始化 Git 仓库")
        case let .unavailable(message):
            InspectorMessage(message)
        case let .files(files) where files.isEmpty:
            InspectorMessage("没有未提交的改动")
        case let .files(files):
            let duplicates = controller.gitIndex.duplicateNames
            let sessionPaths = controller.session.index.positions
            VStack(spacing: 0) {
                ScrollView(.horizontal) {
                    HStack(spacing: DS.Space.xs) {
                        ForEach(files) { file in
                            gitFileChip(file, duplicates: duplicates, inSession: sessionPaths[file.path] != nil)
                        }
                    }
                    .padding(.horizontal, DS.Space.lg)
                    .padding(.vertical, DS.Space.sm)
                }
                .background(DS.Color.surfaceShell)
                Divider()
                diffStage
            }
        }
    }

    private func sessionFileChip(_ change: SessionFileChange, duplicates: Set<String>) -> some View {
        let active = selectedPath == change.path
        let item = InspectorSelection(path: change.path, source: .session)
        let step = change.edits.last?.stepID
        return Button {
            controller.selectChangeFile(change.path)
        } label: {
            HStack(spacing: DS.Space.xs) {
                WorkspaceFileIcon(name: (change.path as NSString).lastPathComponent,
                                  isDirectory: false, isExpanded: false, isSymbolic: false, muted: change.restored)
                Text(InspectorLabel.file(change.path, duplicates: duplicates))
                    .font(active ? DS.Typography.controlMedium : DS.Typography.control)
                    .foregroundStyle(change.restored ? DS.Color.contentTertiary : (active ? DS.Color.contentPrimary : DS.Color.contentSecondary))
                    .lineLimit(1)
                if change.restored {
                    Text("已还原")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                } else if let stats = change.stats {
                    DiffStatLabel(added: stats.added, removed: stats.removed)
                } else {
                    Text("\(change.edits.count) 处")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Color.contentSecondary)
                }
            }
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlSm)
            .background(
                active ? DS.Color.surfaceRaised : DS.Color.surfaceSunken,
                in: .rect(cornerRadius: DS.Radius.sm)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(change.path)
        .contextMenu { InspectorFileMenu(item: item, controller: controller, chat: chat, stepID: step) }
    }

    private func gitFileChip(_ file: GitFileChange, duplicates: Set<String>, inSession: Bool) -> some View {
        let active = selectedPath == file.path
        let item = InspectorSelection(path: file.path, source: .git)
        let tooltip = [file.status.title, file.originalPath, file.path, inSession ? "本对话" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return Button {
            controller.selectChangeFile(file.path)
        } label: {
            HStack(spacing: DS.Space.xs) {
                WorkspaceFileIcon(name: (file.path as NSString).lastPathComponent,
                                  isDirectory: false, isExpanded: false, isSymbolic: false)
                Text(InspectorLabel.file(file.path, duplicates: duplicates))
                    .font(active ? DS.Typography.controlMedium : DS.Typography.control)
                    .foregroundStyle(active ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                    .lineLimit(1)
                if inSession {
                    InspectorDot(color: DS.Color.accent, label: "本对话")
                }
                if let stats = file.stats {
                    DiffStatLabel(added: stats.added, removed: stats.removed)
                } else {
                    Text(file.status.rawValue)
                        .font(DS.Typography.code)
                        .foregroundStyle(file.status == .conflicted ? DS.Color.statusDanger : DS.Color.contentSecondary)
                }
            }
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlSm)
            .background(
                active ? DS.Color.surfaceRaised : DS.Color.surfaceSunken,
                in: .rect(cornerRadius: DS.Radius.sm)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .contextMenu { InspectorFileMenu(item: item, controller: controller, chat: chat) }
    }

    @ViewBuilder private var diffStage: some View {
        if let path = selectedPath {
            let source: InspectorSource = controller.scope == .session ? .session : .git
            let item = InspectorSelection(path: path, source: source)
            if let preview = controller.changesPreview {
                switch preview {
                case let .diff(sections):
                    WorkspaceDiffReader(sections: sections, split: tab.splitDiff, selection: $selection) { step in
                        controller.jumpToTranscript(.tool(step))
                    }
                    .id(controller.changesPreviewID)
                    .padding(.horizontal, DS.Space.md)
                    .padding(.top, DS.Space.sm)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                default:
                    InspectorMediaView(preview: preview) { controller.open(item, reveal: true) }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            InspectorMessage("选择上方改动文件查看差异")
        }
    }
}
