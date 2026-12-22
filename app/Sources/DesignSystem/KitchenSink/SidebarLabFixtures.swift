import Foundation

enum SidebarLabPreset: String, CaseIterable, Identifiable, Sendable {
    case reference = "默认置顶文件夹"
    case mixedPinned = "文件夹 + 单聊混排置顶"
    case worstCase = "四类 CLI 与长标题压力"
    case missingDir = "目录失效恢复"

    var id: String { rawValue }

    @MainActor func makeStore() -> WorkbenchStore {
        switch self {
        case .reference:
            return Samples.store()
        case .mixedPinned:
            let store = Samples.store()
            if let pinnedTab = store.chats.first(where: { $0.title == "Run Project And Open Browser" }) {
                pinnedTab.isPinned = true
            }
            if let secondPinned = store.chats.first(where: { $0.title == "ACP JSON-RPC 传输层基准测试" }) {
                secondPinned.isPinned = true
            }
            store.expandedProjects = ["Sololab-Swift"]
            return store
        case .worstCase:
            return makeWorstCaseStore()
        case .missingDir:
            return makeMissingDirectoryStore()
        }
    }

    @MainActor private func makeWorstCaseStore() -> WorkbenchStore {
        let projects = [
            WorkspaceProject(name: "Agent OS", folderTint: .pine, isPinned: true),
            WorkspaceProject(name: "Sololab-Enterprise-Workspace-macOS", folderTint: .iris),
            WorkspaceProject(name: "Sololab-Rust", folderTint: .terracotta),
            WorkspaceProject(name: "π", folderTint: .cobalt)
        ]

        let chats: [Conversation] = [
            Conversation(
                "常驻置顶单聊：跨仓库发布前巡检清单",
                .pi,
                [.prose("单独置顶的聊天 Tab 直接停留在顶部分隔线上方，左侧直接识别 Pi CLI 图标。")],
                project: "Sololab-Rust",
                isPinned: true
            ),
            Conversation(
                "Swift macOS Design System Setup With AppKit Dynamic Colors And Concentric Radii",
                .agy,
                [.prose("长英文标题在右侧渐隐遮罩下的平滑过渡表现，悬停时浮现归档与置顶图标。")],
                project: "Sololab-Enterprise-Workspace-macOS"
            ),
            Conversation(
                "排查超长中英文混排标题在文件夹卡片内与悬停归档和置顶按钮并存时的边缘渐隐表现",
                .codex,
                [.question("允许执行 ds-validate --ci", ["允许一次", "拒绝"])],
                project: "Sololab-Enterprise-Workspace-macOS"
            ),
            Conversation(
                "正在流式生成多段代码与工具时间线会话",
                .grok,
                [.prose("运行中状态指示")],
                project: "Sololab-Enterprise-Workspace-macOS"
            ),
            Conversation("A", .pi, [.prose("极短单字符标题测试")], project: "π")
        ]
        chats[3].running = true

        return WorkbenchStore(
            chats: chats,
            projects: projects,
            expandedProjects: ["Sololab-Enterprise-Workspace-macOS", "π"]
        )
    }

    @MainActor private func makeMissingDirectoryStore() -> WorkbenchStore {
        let projects = [
            WorkspaceProject(name: "Agent OS", folderTint: .pine, isPinned: true),
            WorkspaceProject(name: "Legacy-Moved-Repo", folderTint: .terracotta, directoryMissing: true),
            WorkspaceProject(name: "Sololab-Swift", folderTint: .neutral)
        ]
        let chats = [
            Conversation(
                "移动目录前的历史架构评审记录",
                .codex,
                [.prose("本地目录移动后保留历史会话，点击左侧文件夹内的「定位」即可恢复绑定。")],
                project: "Legacy-Moved-Repo"
            ),
            Conversation(
                "Swift macOS Design System Setup",
                .agy,
                [.prose("正常项目文件夹会话。")],
                project: "Sololab-Swift"
            )
        ]
        return WorkbenchStore(
            chats: chats,
            projects: projects,
            expandedProjects: ["Legacy-Moved-Repo", "Sololab-Swift"]
        )
    }
}
