import AppKit
import SwiftUI

struct InspectorResizeHandle: View {
    let axis: Axis
    let value: CGFloat
    let limits: ClosedRange<CGFloat>
    let resize: (CGFloat) -> Void
    @State private var initial: CGFloat?
    @State private var hovering = false

    var body: some View {
        let horizontal = axis == .horizontal
        Rectangle()
            .fill(hovering || initial != nil ? DS.Color.surfaceSelected : DS.Color.surfaceHover)
            .frame(width: horizontal ? DS.Size.resizeHandleWidth : nil,
                   height: horizontal ? nil : DS.Size.resizeHandleWidth)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { (horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push() }
                else { NSCursor.pop() }
            }
            .onDisappear { if hovering { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { drag in
                    let origin = initial ?? value
                    initial = origin
                    let delta = horizontal ? drag.translation.width : drag.translation.height
                    resize(min(limits.upperBound, max(limits.lowerBound, origin - delta)))
                }
                .onEnded { _ in initial = nil })
            .accessibilityLabel(horizontal ? "调整右侧栏宽度" : "调整预览高度")
            .accessibilityValue("\(Int(value)) 点")
            .accessibilityAdjustableAction { direction in
                let delta = direction == .increment ? DS.Space.md : -DS.Space.md
                resize(min(limits.upperBound, max(limits.lowerBound, value + delta)))
            }
    }
}

struct InspectorFileMenu: View {
    let item: InspectorSelection
    let controller: RightSidebarController
    let chat: Conversation
    var stepID: String?

    var body: some View {
        Button("宽幅查看") { controller.select(item, wide: true) }
        if let stepID {
            Button("定位对话工具行") { controller.navigation.go(to: .tool(stepID)) }
        }
        Button("复制相对路径") { WorkspaceReference.copy(item.path) }
        Button("在外部编辑器打开") { controller.open(item) }
        Button("在访达中显示") { controller.open(item, reveal: true) }
        Divider()
        Button("引用到输入框") { controller.reference(item, in: chat) }
            .disabled(controller.root == nil || chat.isComposerLocked || (!chat.canAttachFiles && WorkspaceReference.isMedia(item.path)))
        Button("作为完整附件添加") { controller.reference(item, in: chat, attach: true) }
            .disabled(controller.root == nil || !chat.canAttachFiles)
        if !chat.canAttachFiles {
            Text(chat.syncing ? "正在同步，暂时无法添加附件" : "当前会话只读，无法添加附件")
        }
    }
}

struct InspectorReferenceButton: View {
    let item: InspectorSelection
    let controller: RightSidebarController
    let chat: Conversation

    var body: some View {
        let media = WorkspaceReference.isMedia(item.path)
        let disabled = controller.root == nil || chat.isComposerLocked || (media && !chat.canAttachFiles)
        let label = media ? "作为附件添加" : "引用到输入框"
        IconButton("at", label: label, size: .mini) { controller.reference(item, in: chat) }
            .disabled(disabled)
            .help(disabled ? "工作目录不可用或会话暂时只读" : label)
    }
}

struct RightSidebarPreviewView: View {
    let item: InspectorSelection
    let controller: RightSidebarController
    let chat: Conversation
    let maxHeight: CGFloat

    var body: some View {
        let minimum = min(DS.Size.rightSidebarPreviewMinHeight, maxHeight)
        let height = min(maxHeight, max(minimum, controller.previewHeight))
        VStack(spacing: 0) {
            InspectorResizeHandle(axis: .vertical, value: height, limits: minimum...maxHeight) {
                controller.previewHeight = $0
            }
            HStack(spacing: DS.Space.xxs) {
                Text(item.path)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.path)
                    .frame(maxWidth: .infinity, alignment: .leading)
                IconButton("doc.on.doc", label: "复制相对路径", size: .mini) { WorkspaceReference.copy(item.path) }
                IconButton("arrow.up.left.and.arrow.down.right", label: "宽幅查看", size: .mini) {
                    controller.showingReader = true
                }
                .help("宽幅查看  Space")
                IconButton("arrow.up.forward.app", label: "在外部编辑器打开", size: .mini) { controller.open(item) }
                    .disabled(controller.root == nil)
                InspectorReferenceButton(item: item, controller: controller, chat: chat)
                IconButton("xmark", label: "收起预览", size: .mini) { controller.closePreview() }
            }
            .frame(height: DS.Size.controlMd)
            .padding(.horizontal, DS.Space.md)
            .contextMenu { InspectorFileMenu(item: item, controller: controller, chat: chat) }

            InspectorEditToggle(controller: controller)
            if let preview = controller.preview {
                switch preview {
                case let .diff(sections):
                    InlineCodeView(sections: sections, jump: { controller.navigation.go(to: .tool($0)) })
                case let .source(lines):
                    InlineCodeView(source: lines)
                default:
                    InspectorMediaView(preview: preview) { controller.open(item, reveal: true) }
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: height)
        .background(DS.Color.surfaceSunken)
        .clipped()
    }
}

struct InspectorEditToggle: View {
    let controller: RightSidebarController

    var body: some View {
        if let change = controller.selectedChange, change.netDiff != nil, change.edits.count > 1 {
            Button {
                controller.toggleEdits()
            } label: {
                Label(controller.byEdit ? "查看净改动" : "按轮次查看（共 \(change.edits.count) 次编辑）",
                      systemImage: controller.byEdit ? "arrow.triangle.merge" : "clock.arrow.circlepath")
                    .font(DS.Typography.captionMedium)
                    .monospacedDigit()
                    .foregroundStyle(DS.Color.accent)
                    .padding(.bottom, DS.Space.sm)
            }
            .buttonStyle(.plain)
        }
    }
}

struct InspectorMediaView: View {
    let preview: WorkspacePreview
    let reveal: () -> Void

    var body: some View {
        VStack(spacing: DS.Space.sm) {
            switch preview {
            case let .image(image, width, height, info):
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                Text("\(width) × \(height) · \(info.sizeLabel)").monospacedDigit()
            case let .metadata(info):
                ScrollView {
                    VStack(spacing: DS.Space.sm) {
                        Text("\(info.type) · \(info.sizeLabel)").monospacedDigit()
                        if let date = info.modified {
                            Text("修改于 \(date.formatted())").monospacedDigit()
                        }
                        Text(info.size > WorkspaceFileLoader.textLimit ? "超过 1 MB，仅显示文件信息" : "二进制或不支持的编码")
                        ActionButton("在访达中显示", systemImage: "folder", action: reveal)
                    }
                    .frame(maxWidth: .infinity)
                }
            case let .unavailable(reason): Text(reason)
            default: EmptyView()
            }
        }
        .font(DS.Typography.caption)
        .foregroundStyle(DS.Color.contentSecondary)
        .padding(DS.Space.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct InlineCodeView: View {
    var sections: [WorkspaceDiffSection] = []
    var source: [String]?
    var jump: ((String) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let source {
                        ForEach(source.indices, id: \.self) { index in
                            row(number: index + 1, text: source[index])
                        }
                        if source.isEmpty { note("空文件") }
                    } else {
                        ForEach(sections) { section in
                            if section.title != nil || section.badge != nil {
                                HStack(spacing: DS.Space.sm) {
                                    if let step = section.stepID {
                                        IconButton("scope", label: "定位本次编辑", size: .mini) { jump?(step) }
                                    }
                                    note([section.title, section.badge].compactMap { $0 }.joined(separator: " · "))
                                }
                            }
                            if section.lines.isEmpty { note("无行级差异") }
                            ForEach(section.lines) { line in
                                row(number: line.newLineNumber ?? line.oldLineNumber, text: line.text, kind: line.kind)
                            }
                        }
                    }
                }
                .frame(minWidth: geometry.size.width, alignment: .leading)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(DS.Typography.caption)
            .monospacedDigit()
            .foregroundStyle(DS.Color.contentSecondary)
            .padding(DS.Space.sm)
    }

    private func row(number: Int?, text: String, kind: UnifiedDiffBuilder.LineKind = .context) -> some View {
        HStack(spacing: DS.Space.xs) {
            Text(number.map(String.init) ?? "")
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentSecondary)
                .frame(minWidth: DS.Size.controlMd, alignment: .trailing)
            if source == nil {
                Text(kind == .added ? "+" : (kind == .removed ? "−" : " "))
                    .foregroundStyle(kind == .added ? DS.Color.statusSuccess : DS.Color.statusDanger)
            }
            Text(verbatim: text.isEmpty ? " " : text)
                .foregroundStyle(DS.Color.contentPrimary)
                .fixedSize()
                .textSelection(.enabled)
        }
        .font(DS.Typography.code)
        .padding(.horizontal, DS.Space.sm)
        .frame(maxWidth: .infinity, minHeight: DS.Size.workspacePreviewLineHeight, alignment: .leading)
        .background {
            if kind == .added { DS.Color.diffAddedBg }
            if kind == .removed { DS.Color.diffRemovedBg }
        }
    }
}
