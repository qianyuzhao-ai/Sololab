import AppKit
import SwiftUI

/// Configures the hosting NSWindow for a seamless full-height split titlebar:
/// removes the full-width NSToolbar overlay while preserving native traffic lights
/// and `NavigationSplitView`'s sidebar toggle, and tracks fullscreen state.
struct WorkbenchWindowConfigurator: NSViewRepresentable {
    @Binding var isFullScreen: Bool

    final class ObserverView: NSView {
        var onFullScreenChange: ((Bool) -> Void)?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            NotificationCenter.default.removeObserver(self)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            configure(window)
            onFullScreenChange?(window.styleMask.contains(.fullScreen))
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(enteredFullScreen),
                               name: NSWindow.didEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(exitedFullScreen),
                               name: NSWindow.didExitFullScreenNotification, object: window)
        }

        @objc private func enteredFullScreen() {
            onFullScreenChange?(true)
        }

        @objc private func exitedFullScreen() {
            onFullScreenChange?(false)
        }

        func configure(_ window: NSWindow) {
            if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
            if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onFullScreenChange = { fullScreen in
            if isFullScreen != fullScreen { isFullScreen = fullScreen }
        }
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onFullScreenChange = { fullScreen in
            if isFullScreen != fullScreen { isFullScreen = fullScreen }
        }
        if let window = view.window {
            view.configure(window)
        }
    }
}

/// Enables native macOS window dragging and double-click-to-zoom on empty top-bar regions
/// without stealing clicks from controls layered above it.
struct WindowTitlebarDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

struct InspectorResizeHandle: View {
    let axis: Axis
    let value: CGFloat
    let limits: ClosedRange<CGFloat>
    var defaultValue: CGFloat? = nil
    var invertDelta = false
    let resize: (CGFloat) -> Void
    @State private var dragging = false
    @State private var hovering = false

    var body: some View {
        let horizontal = axis == .horizontal
        let hitSpan = DS.Size.resizeHandleWidth + DS.Space.xs
        Rectangle()
            .fill(hovering || dragging ? DS.Color.surfaceSelected : Color.clear)
            .frame(width: horizontal ? DS.Size.resizeHandleWidth : nil,
                   height: horizontal ? nil : DS.Size.resizeHandleWidth)
            .overlay {
                Rectangle()
                    .fill(hovering || dragging ? DS.Color.accent : DS.Color.borderSubtle)
                    .frame(width: horizontal ? (hovering || dragging ? 1.5 : 0.5) : nil,
                           height: horizontal ? nil : (hovering || dragging ? 1.5 : 0.5))
            }
            .overlay {
                InspectorResizeTarget(
                    axis: axis,
                    value: value,
                    limits: limits,
                    defaultValue: defaultValue,
                    invertDelta: invertDelta,
                    dragging: $dragging,
                    hovering: $hovering,
                    resize: resize
                )
                .frame(width: horizontal ? hitSpan : nil, height: horizontal ? nil : hitSpan)
            }
            .zIndex(1)
            .accessibilityLabel(horizontal ? "调整分栏宽度" : "调整分栏高度")
            .accessibilityValue("\(Int(value)) 点")
            .accessibilityAdjustableAction { direction in
                let delta = direction == .increment ? DS.Space.md : -DS.Space.md
                resize(min(limits.upperBound, max(limits.lowerBound, value + delta)))
            }
    }
}

/// Tracks pointer drags in window coordinates because the handle moves with the divider while sizing.
struct InspectorResizeTarget: NSViewRepresentable {
    let axis: Axis
    let value: CGFloat
    let limits: ClosedRange<CGFloat>
    let defaultValue: CGFloat?
    let invertDelta: Bool
    @Binding var dragging: Bool
    @Binding var hovering: Bool
    let resize: (CGFloat) -> Void

    final class Grip: NSView {
        var target: InspectorResizeTarget? {
            didSet {
                if oldValue?.axis != target?.axis {
                    window?.invalidateCursorRects(for: self)
                }
            }
        }
        private var origin: (point: NSPoint, value: CGFloat)?
        private var tracking: NSTrackingArea?

        private var resizeCursor: NSCursor {
            target?.axis == .horizontal ? .resizeLeftRight : .resizeUpDown
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            tracking = area
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: resizeCursor)
        }

        override func cursorUpdate(with event: NSEvent) {
            resizeCursor.set()
        }

        override func mouseEntered(with event: NSEvent) {
            target?.hovering = true
            resizeCursor.set()
        }

        override func mouseExited(with event: NSEvent) {
            if origin == nil {
                target?.hovering = false
            }
        }

        override func mouseDown(with event: NSEvent) {
            guard let target else { return }
            if event.clickCount == 2, let defaultValue = target.defaultValue {
                let clamped = min(target.limits.upperBound, max(target.limits.lowerBound, defaultValue))
                target.resize(clamped)
                return
            }
            origin = (event.locationInWindow, target.value)
            target.dragging = true
            target.hovering = true
            resizeCursor.push()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let origin, let target else { return }
            let point = event.locationInWindow
            let rawDelta = target.axis == .horizontal ? origin.point.x - point.x : point.y - origin.point.y
            let delta = target.invertDelta ? -rawDelta : rawDelta
            let next = min(target.limits.upperBound, max(target.limits.lowerBound, origin.value + delta))
            if next != target.value { target.resize(next) }
        }

        override func mouseUp(with event: NSEvent) {
            if origin != nil {
                mouseDragged(with: event)
                origin = nil
                NSCursor.pop()
            }
            target?.dragging = false
        }
    }

    func makeNSView(context: Context) -> Grip {
        let grip = Grip()
        grip.target = self
        return grip
    }

    func updateNSView(_ view: Grip, context: Context) {
        view.target = self
    }
}

struct InspectorFileMenu: View {
    let item: InspectorSelection
    let controller: RightSidebarController
    let chat: Conversation
    var stepID: String?

    var body: some View {
        Button("在常驻标签中打开") {
            controller.openFile(item.path, pin: true, mode: item.source == .files ? nil : .diff)
        }
        if controller.hasDiff(for: item.path) {
            Button("查看变更对比") {
                controller.openFile(item.path, pin: true, mode: .diff)
            }
        }
        if let stepID {
            Button("定位对话工具行") { controller.jumpToTranscript(.tool(stepID)) }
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

struct InspectorMediaView: View {
    let preview: WorkspacePreview
    let reveal: () -> Void

    var body: some View {
        VStack(spacing: DS.Space.md) {
            switch preview {
            case let .image(image, width, height, info):
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: DS.Radius.sm))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
                    )
                Text("\(width) × \(height) · \(info.sizeLabel)")
                    .monospacedDigit()
            case let .metadata(info):
                VStack(spacing: DS.Space.sm) {
                    Text("\(info.type) · \(info.sizeLabel)").monospacedDigit()
                    if let date = info.modified {
                        Text("修改于 \(date.formatted())").monospacedDigit()
                    }
                    Text(info.size > WorkspaceFileLoader.textLimit ? "超过 1 MB，仅显示文件信息" : "二进制或不支持的编码")
                    ActionButton("在访达中显示", systemImage: "folder", action: reveal)
                }
            case let .unavailable(reason):
                Text(reason)
            default:
                EmptyView()
            }
        }
        .font(DS.Typography.caption)
        .foregroundStyle(DS.Color.contentSecondary)
        .padding(DS.Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct WorkspaceSelectionBar: View {
    let item: InspectorSelection
    let selection: WorkspaceLineSelection
    var fragment: String? = nil
    let controller: RightSidebarController
    let chat: Conversation
    let clear: () -> Void
    @State private var origin: WorkspaceLineOrigin?

    var body: some View {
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
        .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.md))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
        )
        .dsShadow(DS.Shadow.floating)
        .task(id: "\(controller.root ?? ""):\(fragment ?? "")") {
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Space.md) {
                Text(reference)
                    .font(DS.Typography.code)
                    .monospacedDigit()
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(reference)
                Spacer(minLength: 0)
                ActionButton("在外部编辑器打开", systemImage: "arrow.up.forward.app", variant: .secondary, size: .compact) {
                    controller.open(item, line: lines.lowerBound)
                }
                .disabled(controller.root == nil)
            }
            HStack(spacing: DS.Space.xs) {
                Text(absolute.suffix)
                    .font(DS.Typography.code)
                    .monospacedDigit()
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
                    .help(reference)
                Spacer(minLength: 0)
                IconButton("arrow.up.forward.app", label: "在外部编辑器打开", size: .mini) {
                    controller.open(item, line: lines.lowerBound)
                }
                .disabled(controller.root == nil)
            }
        }
        ActionButton(title.count <= 20 ? title : "引用选区", systemImage: "at", variant: .primary, size: .compact) {
            controller.reference(item, in: chat, lines: lines)
        }
        .disabled(locked)
        .help(locked ? "工作目录不可用或会话暂时只读" : title)
        .accessibilityLabel(title)
    }
}

struct InspectorDot: View {
    let color: Color
    let label: String

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: DS.Size.rightSidebarIndicator, height: DS.Size.rightSidebarIndicator)
            .accessibilityLabel(label)
    }
}

enum InspectorLabel {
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
