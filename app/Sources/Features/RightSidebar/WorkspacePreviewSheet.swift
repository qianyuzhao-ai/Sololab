import SwiftUI

struct WorkspacePreviewSheet: View {
    let controller: RightSidebarController
    let chat: Conversation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var split = false
    @State private var selection: WorkspaceLineSelection?

    var body: some View {
        VStack(spacing: DS.Space.md) {
            toolbar
            InspectorEditToggle(controller: controller)
            content
                .id(controller.previewID)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            if let notice = controller.notice {
                Text(notice)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
            if let item = controller.selection, let selection {
                WorkspaceSelectionBar(item: item, selection: selection, controller: controller, chat: chat) {
                    self.selection = nil
                }
                .id(selection.section)
                .transition(.opacity)
            }
        }
        .foregroundStyle(DS.Color.contentPrimary)
        .padding(DS.Space.xl)
        .frame(width: DS.Size.workspacePreviewSheetWidth, height: DS.Size.workspacePreviewSheetHeight)
        .background(DS.Color.surfaceCanvas)
        .environment(\.markdownWorkspaceRoot, controller.root)
        .onChange(of: controller.previewID) { selection = nil }
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: selection == nil)
    }

    private var toolbar: some View {
        HStack(spacing: DS.Space.md) {
            if let item = controller.selection {
                if item.source != .files {
                    adjacentButton(-1)
                    adjacentButton(1)
                }
                Text(item.path)
                    .font(DS.Typography.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.path)
                Spacer(minLength: DS.Space.sm)
                if case .diff = controller.preview {
                    Picker("对比方式", selection: $split) {
                        Text("Unified").tag(false)
                        Text("Split").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                IconButton("doc.on.doc", label: "复制相对路径") { WorkspaceReference.copy(item.path) }
                IconButton("arrow.up.forward.app", label: "在外部编辑器打开") { controller.open(item) }
                    .disabled(controller.root == nil)
                InspectorReferenceButton(item: item, controller: controller, chat: chat)
            } else {
                Text("任务计划").font(DS.Typography.title)
                Spacer(minLength: 0)
            }
            IconButton("xmark", label: "关闭宽幅查看") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .frame(height: DS.Size.controlMd)
    }

    private func adjacentButton(_ delta: Int) -> some View {
        let next = controller.adjacent(delta)
        let forward = delta > 0
        let label = forward ? "下一个文件" : "上一个文件"
        return IconButton(forward ? "chevron.right" : "chevron.left", label: label) {
            if let next { controller.select(next, wide: true) }
        }
        .disabled(next == nil)
        .help(next.map { label + "  " + $0.path } ?? label)
    }

    @ViewBuilder private var content: some View {
        if let markdown = controller.planMarkdown {
            ScrollView {
                MarkdownStreamView(text: markdown, isStreaming: false)
                    .frame(maxWidth: DS.Size.readingMaxWidth, alignment: .leading)
                    .padding(DS.Space.lg)
                    .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
        } else if let item = controller.selection, let preview = controller.preview {
            switch preview {
            case let .diff(sections):
                WorkspaceDiffReader(sections: sections, split: split, selection: $selection) { step in
                    dismiss()
                    controller.navigation.go(to: .tool(step))
                }
            case let .source(lines):
                WorkspaceSourceReader(lines: lines, selection: $selection)
            default:
                InspectorMediaView(preview: preview) { controller.open(item, reveal: true) }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct WorkspaceSelectionBar: View {
    let item: InspectorSelection
    let selection: WorkspaceLineSelection
    let controller: RightSidebarController
    let chat: Conversation
    let clear: () -> Void
    @State private var origin: WorkspaceLineOrigin?

    var body: some View {
        let fragment = controller.selectedChange?.fragment(at: selection.section, byEdit: controller.byEdit)
        let position = fragment == nil ? WorkspaceLineOrigin.absolute : origin
        HStack(spacing: DS.Space.md) {
            if let lines = position?.resolve(selection.lines) {
                actions(lines)
            } else if position == nil {
                ProgressView().controlSize(.mini)
                Text("正在定位片段…").font(DS.Typography.caption)
                Spacer(minLength: 0)
            } else {
                Text("片段在当前文件中没有唯一位置，可用 @ 引用文件路径")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                Spacer(minLength: 0)
            }
            IconButton("xmark", label: "清除选区", size: .mini, action: clear)
        }
        .padding(DS.Space.md)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md))
        .task(id: controller.root) {
            guard let fragment else { return }
            origin = nil
            let result = await WorkspaceLineOrigin.locate(fragment, path: item.path, root: controller.root)
            if !Task.isCancelled { origin = result }
        }
    }

    @ViewBuilder private func actions(_ lines: ClosedRange<Int>) -> some View {
        let absolute = WorkspaceLineSelection(section: selection.section, lines: lines)
        let reference = "\(item.path):\(absolute.suffix)"
        let title = "引用 \(reference) 到对话"
        let locked = controller.root == nil || chat.isComposerLocked || (chat.syncing && chat.blocks.isEmpty)
        Group {
            Text(reference)
                .font(DS.Typography.code)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
                .help(reference)
            Spacer(minLength: 0)
            ActionButton("在外部编辑器打开", systemImage: "arrow.up.forward.app", variant: .secondary, size: .compact) {
                controller.open(item, line: lines.lowerBound)
            }
            .disabled(controller.root == nil)
            ActionButton(title.count <= 20 ? title : "引用选区到对话", systemImage: "at", variant: .primary, size: .compact) {
                controller.reference(item, in: chat, lines: lines)
            }
            .disabled(locked)
            .help(locked ? "工作目录不可用或会话暂时只读" : title)
            .accessibilityLabel(title)
        }
    }
}
