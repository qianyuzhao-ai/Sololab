import SwiftUI

struct WorkspaceFilePreviewTabView: View {
    let tab: RightWorkbenchTab
    let path: String
    let controller: RightSidebarController
    let chat: Conversation
    let showTreeToggle: Bool
    let isTreePresented: Bool
    let toggleTree: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var selection: WorkspaceLineSelection?
    @State private var showingTOC = false
    @State private var requestedBlockAnchor: String?

    private var cached: CachedTabPreview? {
        controller.filePreviews[path]
    }

    private var hasDiff: Bool {
        controller.hasDiff(for: path)
    }

    private var availableModes: [WorkspaceFileViewMode] {
        var modes: [WorkspaceFileViewMode] = []
        if tab.isMarkdownFile {
            modes.append(.rendered)
        }
        modes.append(.raw)
        if hasDiff || tab.fileViewMode == .diff {
            modes.append(.diff)
        }
        return modes
    }

    private struct HeadingAnchor: Identifiable {
        var id: Int { blockIndex }
        let blockIndex: Int
        let level: Int
        let title: String
    }

    private var markdownHeadings: [HeadingAnchor] {
        guard tab.isMarkdownFile,
              tab.fileViewMode == .rendered,
              case let .source(lines)? = cached?.preview else { return [] }
        let text = lines.joined(separator: "\n")
        let blocks = MarkdownBlockParser.cachedBlocks(for: text, isStreaming: false)
        return blocks.enumerated().compactMap { index, block in
            guard case let .heading(level, title) = block, level <= 3 else { return nil }
            return HeadingAnchor(blockIndex: index, level: level, title: title)
        }
    }

    var body: some View {
        let item = InspectorSelection(path: path, source: .files)
        VStack(spacing: 0) {
            subheader(item: item)
            Divider()
            content(item: item)
                .id(cached?.id ?? UUID())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            if let selection {
                let fragment: String? = {
                    guard tab.fileViewMode == .diff, controller.gitChange(for: path) == nil else { return nil }
                    return controller.sessionChange(for: path)?.fragment(at: selection.section, byEdit: tab.byEdit)
                }()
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
        .onChange(of: cached?.id) { selection = nil }
        .onChange(of: tab.fileViewMode) { selection = nil }
        .onChange(of: selection) { _, next in
            if next != nil && !tab.isPinned {
                controller.pinTab(tab.id)
            }
        }
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: selection == nil)
    }

    private func subheader(item: InspectorSelection) -> some View {
        let segments = breadcrumbSegments
        let fileName = (path as NSString).lastPathComponent
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Space.sm) {
                HStack(spacing: DS.Space.xs) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        Text(segment)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .lineLimit(1)
                        Text("›")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentTertiary)
                    }
                    fileTitleLabel(fileName: fileName)
                }
                .help(path)
                .contextMenu { InspectorFileMenu(item: item, controller: controller, chat: chat) }

                Spacer(minLength: DS.Space.sm)

                if availableModes.count > 1 {
                    modePicker(segmented: true)
                }

                if tab.fileViewMode == .diff {
                    diffControls(segmented: true)
                }

                trailingActions(item: item)
            }
            .padding(.horizontal, DS.Space.lg)

            HStack(spacing: DS.Space.xs) {
                fileTitleLabel(fileName: fileName)
                    .help(path)
                    .contextMenu { InspectorFileMenu(item: item, controller: controller, chat: chat) }

                Spacer(minLength: DS.Space.xxs)

                if availableModes.count > 1 {
                    modePicker(segmented: false)
                }

                if tab.fileViewMode == .diff {
                    diffControls(segmented: false)
                }

                trailingActions(item: item)
            }
            .padding(.horizontal, DS.Space.md)
        }
        .frame(height: DS.Size.workbenchSubheaderHeight)
    }

    private func fileTitleLabel(fileName: String) -> some View {
        HStack(spacing: DS.Space.xs) {
            WorkspaceFileIcon(name: fileName, isDirectory: false, isExpanded: false, isSymbolic: false)
            Text(fileName)
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder private func modePicker(segmented: Bool) -> some View {
        let binding = Binding(
            get: { tab.fileViewMode },
            set: { controller.setActiveFileViewMode($0) }
        )
        if segmented {
            Picker("阅读模式", selection: binding) {
                ForEach(availableModes, id: \.self) { mode in
                    Text(modeTitle(mode)).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
        } else {
            Picker("阅读模式", selection: binding) {
                ForEach(availableModes, id: \.self) { mode in
                    Text(modeTitle(mode)).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
        }
    }

    @ViewBuilder private func diffControls(segmented: Bool) -> some View {
        if segmented {
            Picker("对比排版", selection: Binding(
                get: { tab.splitDiff },
                set: { controller.setActiveTabSplitDiff($0) }
            )) {
                Text("Unified").tag(false)
                Text("Split").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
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

        if controller.gitChange(for: path) == nil,
           let sChange = controller.sessionChange(for: path),
           sChange.netDiff != nil, sChange.edits.count > 1 {
            IconButton(tab.byEdit ? "arrow.triangle.merge" : "clock.arrow.circlepath",
                       label: tab.byEdit ? "查看净改动" : "按轮次查看", size: .mini) {
                controller.toggleActiveFileByEdit()
            }
        }
    }

    @ViewBuilder private func trailingActions(item: InspectorSelection) -> some View {
        InspectorReferenceButton(item: item, controller: controller, chat: chat)
        IconButton("arrow.up.forward.app", label: "在外部编辑器打开", size: .mini) {
            controller.open(item)
        }
        .disabled(controller.root == nil)
        IconButton("arrow.clockwise", label: "重新加载文件", size: .mini) {
            controller.reloadFileTab(path)
        }
        if !markdownHeadings.isEmpty {
            HStack(spacing: 0) {
                IconButton("list.bullet", label: "章节目录", size: .mini) {
                    showingTOC.toggle()
                }
            }
            .popover(isPresented: $showingTOC, arrowEdge: .bottom) {
                tocPopoverContent
            }
        }
        if showTreeToggle {
            IconButton("sidebar.trailing", label: isTreePresented ? "收起工作区目录树" : "展开工作区目录树", size: .mini, isActive: isTreePresented) {
                toggleTree()
            }
        }
    }

    private var breadcrumbSegments: [String] {
        var dirs = path.split(separator: "/").dropLast().map(String.init)
        dirs.insert(controller.workspaceName, at: 0)
        if dirs.count > 3, let first = dirs.first, let last = dirs.last {
            return [first, "…", last]
        }
        return dirs
    }

    private func modeTitle(_ mode: WorkspaceFileViewMode) -> String {
        switch mode {
        case .rendered: "预览"
        case .raw: "原始文本"
        case .diff: "变更对比"
        }
    }

    private var tocPopoverContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                ForEach(markdownHeadings) { heading in
                    let label = String(heading.title.prefix(48))
                    let anchor = "md-block-\(heading.blockIndex)"
                    SidebarRow(
                        label,
                        density: .compact,
                        indentation: max(0, heading.level - 1),
                        action: {
                            requestedBlockAnchor = anchor
                            showingTOC = false
                        }
                    ) {
                        Text("H\(heading.level)")
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentTertiary)
                    }
                }
            }
            .padding(DS.Space.sm)
        }
        .frame(width: DS.Size.menuWidth)
        .frame(maxHeight: DS.Size.toolDetailMaxHeight)
    }

    @ViewBuilder private func content(item: InspectorSelection) -> some View {
        if let preview = cached?.preview {
            switch preview {
            case let .source(lines):
                if tab.fileViewMode == .rendered && tab.isMarkdownFile {
                    if lines.isEmpty || lines.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                        InspectorMessage("空白 Markdown 文档")
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                MarkdownStreamView(text: lines.joined(separator: "\n"), isStreaming: false)
                                    .frame(maxWidth: DS.Size.readingMaxWidth, alignment: .leading)
                                    .padding(.horizontal, DS.Space.xxxl)
                                    .padding(.vertical, DS.Space.xxl)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .scrollEdgeEffectStyle(.soft, for: .all)
                            .environment(\.markdownWorkspaceRoot, controller.root)
                            .environment(\.openWorkspaceFile, { link in
                                controller.openFile(link.relativePath, pin: true, mode: link.startLine != nil ? .raw : nil)
                            })
                            .onChange(of: requestedBlockAnchor) { _, target in
                                guard let target else { return }
                                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced)) {
                                    proxy.scrollTo(target, anchor: .top)
                                }
                                requestedBlockAnchor = nil
                            }
                        }
                    }
                } else {
                    WorkspaceSourceReader(lines: lines, selection: $selection)
                        .padding(.horizontal, DS.Space.md)
                        .padding(.top, DS.Space.sm)
                }
            case let .diff(sections):
                WorkspaceDiffReader(sections: sections, split: tab.splitDiff, selection: $selection) { step in
                    controller.jumpToTranscript(.tool(step))
                }
                .padding(.horizontal, DS.Space.md)
                .padding(.top, DS.Space.sm)
            default:
                InspectorMediaView(preview: preview) { controller.open(item, reveal: true) }
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
