import AppKit
import SwiftUI

struct RightSidebarFilesTabView: View {
    let controller: RightSidebarController
    let chat: Conversation
    let store: WorkbenchStore
    let settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var rootExpanded = true
    @State private var hoveredPath: String?
    @State private var lastClick: (path: String, instant: ContinuousClock.Instant)?

    private var tree: WorkspaceFileTreeModel { controller.tree }

    var body: some View {
        VStack(spacing: 0) {
            header
            InspectorWorkspaceContent(controller: controller, chat: chat, store: store) {
                VStack(spacing: DS.Space.xs) {
                    filterBar
                    if let error = tree.error {
                        HStack(spacing: DS.Space.sm) {
                            Text(error)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentSecondary)
                            IconButton("arrow.clockwise", label: "重新加载目录", size: .mini) {
                                controller.refresh()
                            }
                        }
                        .padding(.horizontal, DS.Space.md)
                    }
                    if tree.truncated {
                        Text("已索引 20,000 个文件，请缩小搜索范围或展开目录查看")
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentSecondary)
                            .padding(.horizontal, DS.Space.md)
                    }
                    fileList
                }
            }
        }
        .background(DS.Color.surfaceCanvas)
        .accessibilityIdentifier("embedded-workspace-tree")
    }

    private var header: some View {
        let shown = settings.showHiddenWorkspaceFiles
        return HStack(spacing: DS.Space.xs) {
            Text("工作区")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            IconButton(
                shown ? "eye.slash" : "eye",
                label: shown ? "隐藏点文件与被忽略文件" : "显示隐藏与被忽略文件",
                size: .mini
            ) {
                settings.showHiddenWorkspaceFiles.toggle()
            }
            IconButton("arrow.clockwise", label: "刷新工作区", size: .mini) {
                controller.refresh()
            }
            .disabled(controller.root == nil)
        }
        .padding(.horizontal, DS.Space.md)
        .frame(height: DS.Size.workbenchSubheaderHeight)
    }

    private var filterBar: some View {
        @Bindable var model = tree
        return HStack(spacing: 0) {
            SearchField("筛选文件…", text: $model.query)
        }
        .padding(.horizontal, DS.Space.sm)
    }

    private var fileList: some View {
        let filtering = tree.filtering
        let entries = filtering ? tree.matches : (rootExpanded ? tree.nodes : [])
        return ScrollView {
            LazyVStack(spacing: DS.Space.xxs) {
                if !filtering {
                    rootFolderRow
                }
                if tree.searching || tree.loading.contains("") {
                    ProgressView()
                        .controlSize(.mini)
                        .padding(.vertical, DS.Space.sm)
                        .accessibilityLabel("正在读取目录")
                } else if entries.isEmpty && tree.error == nil && (filtering || rootExpanded) {
                    InspectorMessage(filtering ? "没有匹配的文件" : "目录为空")
                }
                ForEach(entries) { entry in
                    if entry.isDirectory {
                        directoryRow(entry)
                    } else {
                        fileRow(entry, flat: filtering)
                    }
                }
            }
            .padding(.horizontal, DS.Space.xs)
            .padding(.bottom, DS.Space.md)
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
        .id(filtering)
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: filtering)
    }

    private var rootFolderRow: some View {
        let dirtyCollapsed = !rootExpanded && !controller.gitStatuses.isEmpty
        return SidebarRow(
            InspectorLabel.path(controller.workspaceName),
            density: .compact,
            truncation: .middle,
            action: {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced)) {
                    rootExpanded.toggle()
                }
            }
        ) {
            HStack(spacing: DS.Space.xxs) {
                Image(systemName: rootExpanded ? "chevron.down" : "chevron.right")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .frame(width: DS.Size.iconSm)
                WorkspaceFileIcon(name: controller.workspaceName, isDirectory: true,
                                  isExpanded: rootExpanded, isSymbolic: false)
            }
        } trailing: {
            if dirtyCollapsed {
                InspectorDot(color: DS.Color.statusWarning, label: "工作区内含未提交改动")
            }
        }
        .help(controller.root ?? controller.workspaceName)
    }

    private func directoryRow(_ node: WorkspaceNode) -> some View {
        let expanded = tree.expanded.contains(node.path)
        let hasDirtyDescendant = !expanded && controller.dirtyFolders.contains(node.path)
        return SidebarRow(
            InspectorLabel.path(node.name),
            muted: node.ignored,
            density: .compact,
            indentation: node.depth + 1,
            truncation: .middle,
            action: { tree.toggle(node) }
        ) {
            HStack(spacing: DS.Space.xxs) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(DS.Typography.caption)
                    .foregroundStyle(node.ignored ? DS.Color.contentTertiary : DS.Color.contentSecondary)
                    .frame(width: DS.Size.iconSm)
                WorkspaceFileIcon(name: node.name, isDirectory: true, isExpanded: expanded,
                                  isSymbolic: node.symbolic, muted: node.ignored)
            }
        } trailing: {
            if tree.loading.contains(node.path) {
                ProgressView().controlSize(.mini)
            } else if hasDirtyDescendant {
                InspectorDot(color: DS.Color.statusWarning, label: "目录内含未提交改动")
            }
        }
        .help(node.path)
        .contextMenu {
            Button("复制相对路径") { WorkspaceReference.copy(node.path) }
        }
    }

    private func fileRow(_ node: WorkspaceNode, flat: Bool) -> some View {
        let item = InspectorSelection(path: node.path, source: .files)
        let isSelected = controller.tabs.activeFilePath == node.path
        let showReference = isSelected || hoveredPath == node.path
        let gitStatus = controller.gitStatuses[node.path]
        return HStack(spacing: 0) {
            SidebarRow(
                InspectorLabel.path(flat ? node.path : node.name),
                selected: isSelected,
                muted: node.ignored,
                density: .compact,
                indentation: flat ? 0 : node.depth + 1,
                truncation: .middle,
                onHoverChange: { hovering in
                    if hovering {
                        hoveredPath = node.path
                    } else if hoveredPath == node.path {
                        hoveredPath = nil
                    }
                },
                action: { handleFileClick(node.path) }
            ) {
                WorkspaceFileIcon(name: node.name, isDirectory: false, isExpanded: false,
                                  isSymbolic: node.symbolic, muted: node.ignored)
            } trailing: {
                HStack(spacing: DS.Space.xxs) {
                    if showReference {
                        InspectorReferenceButton(item: item, controller: controller, chat: chat)
                    }
                    if let gitStatus {
                        WorkspaceGitStatusDot(status: gitStatus)
                    }
                }
            }
            .help(chat.canAttachFiles ? node.path : node.path + " · 当前会话暂时无法添加附件")
            .contextMenu { InspectorFileMenu(item: item, controller: controller, chat: chat) }
        }
        .onDrag { WorkspaceReference.dragProvider(node.path, root: controller.root, chat: chat) }
    }

    private func handleFileClick(_ path: String) {
        let now = ContinuousClock.now
        if let lastClick, lastClick.path == path, now - lastClick.instant <= .milliseconds(350) {
            self.lastClick = nil
            controller.openFile(path, pin: true)
        } else {
            self.lastClick = (path, now)
            controller.openFile(path, pin: false)
        }
    }
}
