import AppKit
import SwiftUI

struct RightSidebarFilesTabView: View {
    let controller: RightSidebarController
    let chat: Conversation
    let store: WorkbenchStore
    let settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var tree: WorkspaceFileTreeModel { controller.tree }

    var body: some View {
        InspectorWorkspaceContent(controller: controller, chat: chat, store: store) {
            VStack(spacing: DS.Space.sm) {
                filters
                if let error = tree.error {
                    HStack(spacing: DS.Space.sm) {
                        Text(error).font(DS.Typography.caption).foregroundStyle(DS.Color.contentSecondary)
                        IconButton("arrow.clockwise", label: "重新加载目录") { controller.refresh() }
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

    private var filters: some View {
        @Bindable var model = tree
        let shown = settings.showHiddenWorkspaceFiles
        return HStack(spacing: DS.Space.xs) {
            SearchField("过滤文件名或路径", text: $model.query)
            IconButton(shown ? "eye.slash" : "eye", label: shown ? "隐藏点文件与被忽略文件" : "显示隐藏与被忽略文件") {
                settings.showHiddenWorkspaceFiles.toggle()
            }
        }
        .padding(.horizontal, DS.Space.md)
    }

    private var fileList: some View {
        let filtering = tree.filtering
        let entries = filtering ? tree.matches : tree.nodes
        return ScrollView {
            LazyVStack(spacing: DS.Space.xxs) {
                if tree.searching || tree.loading.contains("") {
                    ProgressView().controlSize(.mini).accessibilityLabel("正在读取目录")
                } else if entries.isEmpty && tree.error == nil {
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
            .padding(.horizontal, DS.Space.sm)
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
        .id(filtering)
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: filtering)
    }

    private func directoryRow(_ node: WorkspaceNode) -> some View {
        let expanded = tree.expanded.contains(node.path)
        return SidebarRow(InspectorLabel.path(node.name), muted: node.ignored, density: .compact,
                          indentation: node.depth, truncation: .middle, action: { tree.toggle(node) }) {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .frame(width: DS.Size.iconSm)
                Image(systemName: expanded ? "folder.fill" : "folder")
            }
            .font(DS.Typography.caption)
            .foregroundStyle(node.ignored ? DS.Color.contentTertiary : DS.Color.contentSecondary)
        } trailing: {
            if tree.loading.contains(node.path) { ProgressView().controlSize(.mini) }
        }
        .help(node.path)
        .contextMenu { Button("复制相对路径") { WorkspaceReference.copy(node.path) } }
    }

    private func fileRow(_ node: WorkspaceNode, flat: Bool) -> some View {
        let item = InspectorSelection(path: node.path, source: .files)
        return HStack(spacing: 0) {
            SidebarRow(InspectorLabel.path(flat ? node.path : node.name), selected: controller.selection == item,
                       muted: node.ignored, density: .compact, indentation: flat ? 0 : node.depth,
                       truncation: .middle, action: { controller.select(item) }) {
                Image(systemName: node.symbolic ? "link" : ComposerAttachment(node.name).symbol)
                    .font(DS.Typography.caption)
                    .foregroundStyle(node.ignored ? DS.Color.contentTertiary : DS.Color.contentSecondary)
            } trailing: {
                InspectorReferenceButton(item: item, controller: controller, chat: chat)
            }
            .help(node.path)
            .contextMenu { InspectorFileMenu(item: item, controller: controller, chat: chat) }
        }
        .onDrag {
            guard let link = WorkspaceFileLink.resolveFile(node.path, root: controller.root),
                  link.isStillInWorkspace else { return NSItemProvider() }
            return NSItemProvider(object: URL(fileURLWithPath: link.canonicalPath) as NSURL)
        }
    }
}
