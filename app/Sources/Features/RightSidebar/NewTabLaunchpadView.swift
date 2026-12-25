import SwiftUI

struct NewTabLaunchpadView: View {
    @Bindable var controller: RightSidebarController
    let chat: Conversation
    let store: WorkbenchStore
    let isEmptyPanel: Bool
    let showTreeToggle: Bool
    let isTreePresented: Bool
    let toggleTree: () -> Void
    @FocusState private var searchFocused: Bool
    @State private var hoveredPath: String?
    @State private var isCompactStage = false

    private var hasWorkspace: Bool {
        controller.workspace?.path != nil && !controller.missing
    }

    private var isFiltering: Bool {
        !controller.launchpadQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private struct QuickEntry: Identifiable {
        var id: String { path }
        let path: String
        let stats: FileLineStats?
        let status: GitFileChange.Status?
    }

    private var quickEntries: [QuickEntry] {
        var entries: [QuickEntry] = []
        var seen: Set<String> = []
        for change in controller.session.changes where !change.restored {
            if seen.insert(change.path).inserted {
                entries.append(QuickEntry(path: change.path, stats: change.stats,
                                          status: controller.gitStatuses[change.path]))
            }
        }
        for file in controller.git.files where file.status != .deleted {
            if seen.insert(file.path).inserted {
                entries.append(QuickEntry(path: file.path, stats: file.stats, status: file.status))
            }
        }
        for doc in controller.commonRootFiles {
            if seen.insert(doc).inserted {
                entries.append(QuickEntry(path: doc, stats: nil, status: controller.gitStatuses[doc]))
            }
        }
        return Array(entries.prefix(10))
    }

    var body: some View {
        VStack(spacing: 0) {
            subheader
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xl) {
                    headerText
                    if hasWorkspace {
                        SearchField("搜索工作区文件…", text: $controller.launchpadQuery, focus: $searchFocused) {
                            if let first = controller.launchpadMatches.first {
                                controller.openFile(first.path, pin: true)
                            }
                        }
                    }
                    if isFiltering && hasWorkspace {
                        searchResultsSection
                    } else {
                        featureCardsSection
                        workspaceFilesSection
                    }
                }
                .padding(.horizontal, isCompactStage ? DS.Space.lg : DS.Space.xxl)
                .padding(.vertical, isCompactStage ? DS.Space.xl : DS.Space.xxxl)
                .frame(maxWidth: DS.Size.launchpadMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
        }
        .onGeometryChange(for: Bool.self, of: { $0.size.width < DS.Size.launchpadCompactThreshold }) { compact in
            isCompactStage = compact
        }
        .background(DS.Color.surfaceCanvas)
        .onAppear {
            if !isEmptyPanel && hasWorkspace {
                searchFocused = true
            }
        }
        .accessibilityIdentifier("workbench-launchpad")
    }

    private var subheader: some View {
        HStack(spacing: DS.Space.xs) {
            Text(controller.workspaceName)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .lineLimit(1)
            Text("›")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentTertiary)
            Text(isEmptyPanel ? "工作台起始页" : "新标签页")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if showTreeToggle {
                IconButton("sidebar.trailing", label: isTreePresented ? "收起工作区目录树" : "展开工作区目录树", size: .mini, isActive: isTreePresented) {
                    toggleTree()
                }
                .help(isTreePresented ? "收起工作区目录树" : "展开工作区目录树")
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .frame(height: DS.Size.workbenchSubheaderHeight)
    }

    private var headerText: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text("打开功能或文件标签")
                .font(DS.Typography.title)
                .tracking(DS.Typography.titleTracking)
                .foregroundStyle(DS.Color.contentPrimary)
            Text("在同一排标签栏并列打开代码文档、变更对比或计划与会话大纲")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
        }
    }

    private var featureCardsSection: some View {
        let layout = isCompactStage
            ? AnyLayout(VStackLayout(spacing: DS.Space.sm))
            : AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.md))
        return layout {
            LaunchpadFeatureCard(
                title: "变更对比",
                systemImage: "plus.forwardslash.minus",
                badge: controller.totalChangeCount > 0 ? "\(controller.totalChangeCount) 文件" : "无改动",
                showAccentDot: false,
                subtitle: "审阅本会话净改动与 Git 未提交差异，支持单双栏对照与选行引用"
            ) {
                let targetScope: InspectorScope = controller.session.changes.isEmpty && !controller.git.files.isEmpty ? .git : .session
                controller.openChanges(scope: targetScope)
            }
            .accessibilityIdentifier("launchpad-open-changes")

            let outline = controller.session.outline
            let outlineBadge: String = {
                if let plan = outline.plan, !plan.entries.isEmpty {
                    return "计划 \(plan.completedCount)/\(plan.entries.count)"
                }
                return "\(outline.turns.count) 轮"
            }()
            LaunchpadFeatureCard(
                title: "会话大纲",
                systemImage: "list.bullet.indent",
                badge: outlineBadge,
                showAccentDot: outline.hasActivity,
                subtitle: "查看最新 ACP 任务计划全文、活跃子 Agent 动态与对话轮次跳转"
            ) {
                controller.openOutline()
            }
            .accessibilityIdentifier("launchpad-open-outline")
        }
    }

    @ViewBuilder private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            if controller.launchpadSearching {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("正在搜索工作区文件")
            } else if controller.launchpadMatches.isEmpty {
                Text("没有匹配的工作区文件")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .padding(.vertical, DS.Space.md)
            }
            if controller.launchpadTruncated {
                Text("已索引 20,000 个文件，请进一步缩小关键词")
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Color.contentSecondary)
            }
            ForEach(controller.launchpadMatches.prefix(40)) { node in
                SidebarRow(
                    InspectorLabel.path(node.path),
                    muted: node.ignored,
                    density: .compact,
                    truncation: .middle,
                    action: { controller.openFile(node.path, pin: true) }
                ) {
                    WorkspaceFileIcon(name: node.name, isDirectory: false, isExpanded: false, isSymbolic: node.symbolic)
                } trailing: {
                    if let status = controller.gitStatuses[node.path] {
                        WorkspaceGitStatusDot(status: status)
                    }
                }
                .help(node.path)
            }
        }
    }

    @ViewBuilder private var workspaceFilesSection: some View {
        if controller.workspace?.path == nil || controller.missing {
            let missing = controller.missing
            HStack(spacing: DS.Space.md) {
                Image(systemName: missing ? "folder.badge.questionmark" : "folder")
                    .font(DS.Typography.title)
                    .foregroundStyle(missing ? DS.Color.statusWarning : DS.Color.contentTertiary)
                Text(missing ? "原项目目录不可访问" : "当前会话未绑定工作目录")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                Spacer(minLength: 0)
                ActionButton(missing ? "重新定位目录" : "绑定项目目录", systemImage: "folder.badge.plus", size: .compact) {
                    guard let url = chooseProjectDirectory() else { return }
                    store.bindWorkspace(url, to: chat)
                    if controller.missing { controller.refresh() }
                }
            }
            .padding(DS.Space.lg)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md))
        } else if !quickEntries.isEmpty {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("最近改动与常用文件")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .padding(.horizontal, DS.Space.xs)
                ForEach(quickEntries) { entry in
                    let item = InspectorSelection(path: entry.path, source: .files)
                    let showReference = hoveredPath == entry.path
                    SidebarRow(
                        InspectorLabel.path(entry.path),
                        density: .compact,
                        truncation: .middle,
                        onHoverChange: { hovering in
                            if hovering {
                                hoveredPath = entry.path
                            } else if hoveredPath == entry.path {
                                hoveredPath = nil
                            }
                        },
                        action: { controller.openFile(entry.path, pin: true) }
                    ) {
                        WorkspaceFileIcon(name: (entry.path as NSString).lastPathComponent,
                                          isDirectory: false, isExpanded: false, isSymbolic: false)
                    } trailing: {
                        HStack(spacing: DS.Space.xs) {
                            if let stats = entry.stats {
                                DiffStatLabel(added: stats.added, removed: stats.removed)
                            } else if let status = entry.status {
                                WorkspaceGitStatusDot(status: status)
                            }
                            if showReference {
                                InspectorReferenceButton(item: item, controller: controller, chat: chat)
                            }
                        }
                    }
                    .help(entry.path)
                    .contextMenu { InspectorFileMenu(item: item, controller: controller, chat: chat) }
                }
            }
        }
    }
}

private struct LaunchpadFeatureCard: View {
    let title: String
    let systemImage: String
    let badge: String
    let showAccentDot: Bool
    let subtitle: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: systemImage)
                        .font(DS.Typography.controlSemibold)
                        .foregroundStyle(DS.Color.accent)
                    Text(title)
                        .font(DS.Typography.controlSemibold)
                        .foregroundStyle(DS.Color.contentPrimary)
                    Spacer(minLength: 0)
                    if showAccentDot {
                        InspectorDot(color: DS.Color.accent, label: "进行中")
                    }
                    Text(badge)
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Color.contentSecondary)
                }
                Text(subtitle)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DS.Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                hovering ? DS.Color.surfaceSelected : DS.Color.surfaceSunken,
                in: .rect(cornerRadius: DS.Radius.md)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
