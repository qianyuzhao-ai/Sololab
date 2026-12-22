import Foundation

enum SidebarLabPreset: String, CaseIterable, Identifiable, Sendable {
    case reference = "参考录屏复刻"
    case multiExpanded = "多文件夹展开"
    case worstCase = "极限长标题压力"
    case missingDir = "目录失效恢复"

    var id: String { rawValue }

    @MainActor func makeStore() -> WorkbenchStore {
        switch self {
        case .reference:
            return Samples.store()
        case .multiExpanded:
            let store = Samples.store()
            store.expandedProjects = ["Sololab-Swift", "qianyu-website"]
            return store
        case .worstCase:
            return makeWorstCaseStore()
        case .missingDir:
            return makeMissingDirectoryStore()
        }
    }

    @MainActor private func makeWorstCaseStore() -> WorkbenchStore {
        let projects = [
            WorkspaceProject(name: "Agent OS", folderTint: .pine, isPinnedRoot: true),
            WorkspaceProject(name: "Sololab-Enterprise-Workspace-macOS", folderTint: .iris),
            WorkspaceProject(name: "Sololab-Rust", folderTint: .terracotta),
            WorkspaceProject(name: "π", folderTint: .cobalt)
        ]

        var chats: [Conversation] = [
            Conversation(
                "Swift macOS Design System Setup With AppKit Dynamic Colors And Concentric Radii",
                .agy,
                [.prose("长英文标题在右侧渐隐遮罩下的平滑过渡表现，悬停时浮现归档与置顶图标。")],
                project: "Sololab-Enterprise-Workspace-macOS",
                isPinned: true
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
        chats[2].running = true

        for i in 1...12 {
            chats.append(
                Conversation(
                    "历史归档会话 #\(String(format: "%02d", i)) · Multi-Agent Session Replay",
                    Agent.allCases[i % Agent.allCases.count],
                    [.prose("历史内容 \(i)")],
                    project: "Sololab-Rust"
                )
            )
        }

        return WorkbenchStore(
            chats: chats,
            projects: projects,
            expandedProjects: ["Sololab-Enterprise-Workspace-macOS", "π"]
        )
    }

    @MainActor private func makeMissingDirectoryStore() -> WorkbenchStore {
        let projects = [
            WorkspaceProject(name: "Agent OS", folderTint: .pine, isPinnedRoot: true),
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
