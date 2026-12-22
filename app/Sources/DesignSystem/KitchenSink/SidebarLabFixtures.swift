import Foundation

enum SidebarLabPreset: String, CaseIterable, Identifiable, Sendable {
    case normal = "常规多项目"
    case worstCase = "极限压力"
    case missingDir = "目录失效与只读"
    case empty = "空项目与空检索"

    var id: String { rawValue }

    @MainActor func makeStore() -> WorkbenchStore {
        switch self {
        case .normal:
            return makeNormalStore()
        case .worstCase:
            return makeWorstCaseStore()
        case .missingDir:
            return makeMissingDirectoryStore()
        case .empty:
            return makeEmptyStore()
        }
    }

    @MainActor private func makeNormalStore() -> WorkbenchStore {
        let projects = [
            WorkspaceProject(
                name: "Sololab-Swift",
                branch: "main",
                path: "~/Developer/Sololab-Swift",
                files: [
                    .file("Sololab-Swift/DESIGN.md", "DESIGN.md", icon: "doc.richtext", gitBadge: "M"),
                    .file("Sololab-Swift/AGENTS.md", "AGENTS.md", icon: "doc.text"),
                    .folder("Sololab-Swift/app", "app", children: [
                        .file("Sololab-Swift/app/Package.swift", "Package.swift", icon: "shippingbox"),
                        .folder("Sololab-Swift/app/Sources", "Sources", children: [
                            .folder("Sololab-Swift/app/Sources/DesignSystem", "DesignSystem", children: [
                                .file("Sololab-Swift/app/Sources/DesignSystem/DesignTokens.generated.swift", "DesignTokens.generated.swift"),
                                .file("Sololab-Swift/app/Sources/DesignSystem/Components/SidebarRow.swift", "SidebarRow.swift", gitBadge: "+96 −0")
                            ]),
                            .folder("Sololab-Swift/app/Sources/Features", "Features", children: [
                                .file("Sololab-Swift/app/Sources/Features/Sidebar/Sidebar.swift", "Sidebar.swift", gitBadge: "+184 −36"),
                                .file("Sololab-Swift/app/Sources/Features/FocusSession/ConversationView.swift", "ConversationView.swift", gitBadge: "+12 −4"),
                                .file("Sololab-Swift/app/Sources/Features/Composer/Composer.swift", "Composer.swift")
                            ]),
                            .file("Sololab-Swift/app/Sources/SololabApp.swift", "SololabApp.swift")
                        ])
                    ]),
                    .folder("Sololab-Swift/scripts", "scripts", children: [
                        .file("Sololab-Swift/scripts/ds-theme.swift", "ds-theme.swift"),
                        .file("Sololab-Swift/scripts/ds-validate.swift", "ds-validate.swift", gitBadge: "M")
                    ])
                ]
            ),
            WorkspaceProject(
                name: "Orbit-Core",
                branch: "feat/acp-stdio",
                path: "~/Developer/Orbit-Core",
                files: [
                    .folder("Orbit-Core/Sources", "Sources", children: [
                        .file("Orbit-Core/Sources/ACPTransport.swift", "ACPTransport.swift", gitBadge: "+48 −11"),
                        .file("Orbit-Core/Sources/SessionStore.swift", "SessionStore.swift")
                    ]),
                    .file("Orbit-Core/CHANGELOG.md", "CHANGELOG.md", icon: "doc.text", gitBadge: "U")
                ]
            ),
            WorkspaceProject(
                name: "Specs",
                branch: "main",
                path: "~/Developer/Specs",
                files: [
                    .file("Specs/product-spec.md", "product-spec.md", icon: "doc.text"),
                    .file("Specs/acp-compatibility.md", "acp-compatibility.md", icon: "doc.text")
                ]
            )
        ]

        let c1 = Conversation("打磨多项目 Sidebar 与文件导航树", .codex, [
            .prompt("把项目文件目录树和对话会话整合进原生 macOS 侧边栏，顶部支持分段切换。", ["Sidebar.swift", "DESIGN.md"]),
            .activity("doc.text", "读取  Sidebar.swift", "84ms", "已检查侧栏布局与 44pt 顶栏对齐。"),
            .prose("已按 **多项目并列 + 顶部导航切换（对话 / 文件）** 重构侧边栏。点击顶部「文件」即可查看多项目可折叠目录树与 Git 变更行数。")
        ], project: "Sololab-Swift")

        let c2 = Conversation("运行 ds-validate 校验套件", .agy, [
            .prompt("验证新增 SidebarRow 与圆角 Token 是否符合规范。", []),
            .question("执行 swift scripts/ds-validate.swift --ci", ["允许一次", "拒绝"])
        ], project: "Sololab-Swift")

        let c3 = Conversation("重构 JSON-RPC 流式分帧器", .codex, [
            .prompt("排查高吞吐 stdout 分片粘包问题。", []),
            .activity("brain", "分析流式缓冲区边界", "1.6s", "定位换行分隔符切分逻辑。")
        ], project: "Orbit-Core")
        c3.running = true

        let c4 = Conversation("终端历史：初始化 ACP 握手协议", .pi, [
            .prompt("导出初始化握手字段说明。", []),
            .prose("此记录来自本地 Pi CLI 历史缓存，当前为只读预览。")
        ], project: "Orbit-Core", origin: .cliHistory)

        let c5 = Conversation("核对 V1 验收清单", .grok, [
            .prompt("检查 Phase 0 侧边栏与输入框验收项。", []),
            .prose("顶栏单行 44pt、无套娃边框、支持键盘 ⌘K 秒切。")
        ], project: "Specs")

        let store = WorkbenchStore(chats: [c1, c2, c3, c4, c5], projects: projects)
        store.expandedFolders.insert("Sololab-Swift/app/Sources")
        store.expandedFolders.insert("Sololab-Swift/app/Sources/Features")
        store.selectedFileID = "Sololab-Swift/app/Sources/Features/Sidebar/Sidebar.swift"
        return store
    }

    @MainActor private func makeWorstCaseStore() -> WorkbenchStore {
        let projects = [
            WorkspaceProject(
                name: "Sololab-Enterprise-Monorepo-macOS-Client",
                branch: "fix/acp-stdio-jsonrpc-reconnect-race-condition-v2",
                path: "~/Developer/Sololab-Enterprise-Monorepo-macOS-Client",
                files: [
                    .folder("Mono/app", "app", children: [
                        .folder("Mono/app/Sources", "Sources", children: [
                            .folder("Mono/app/Sources/Features", "Features", children: [
                                .folder("Mono/app/Sources/Features/FocusSession", "FocusSession", children: [
                                    .file(
                                        "Mono/app/Sources/Features/FocusSession/StreamingMarkdownAttributedBlockRendererView.swift",
                                        "StreamingMarkdownAttributedBlockRendererView.swift",
                                        gitBadge: "+1,284 −409"
                                    ),
                                    .file(
                                        "Mono/app/Sources/Features/FocusSession/ConversationScrollAnchorCoordinator.swift",
                                        "ConversationScrollAnchorCoordinator.swift",
                                        gitBadge: "+312 −88"
                                    )
                                ])
                            ])
                        ])
                    ]),
                    .file("Mono/A.swift", "A.swift", gitBadge: "U"),
                    .file("Mono/国际化多语言超长配置文件_zh-Hans-CN_Localizable.strings", "国际化多语言超长配置文件_zh-Hans-CN_Localizable.strings", icon: "doc.text", gitBadge: "M")
                ]
            ),
            WorkspaceProject(
                name: "π",
                branch: "v1",
                path: "~/Developer/π",
                files: [
                    .file("π/x.swift", "x.swift")
                ]
            ),
            WorkspaceProject(
                name: "Rust-Core-Engine",
                branch: "release/2026.12-rc4",
                path: "~/Developer/Rust-Core-Engine",
                files: (1...14).map { idx in
                    .file("Rust/module_\(idx)_dispatcher_worker.rs", "module_\(idx)_dispatcher_worker.rs", icon: "doc.text", gitBadge: idx.isMultiple(of: 3) ? "+\(idx * 14) −\(idx * 3)" : nil)
                }
            )
        ]

        var chats: [Conversation] = [
            Conversation(
                "排查超长中英文混排标题在 240pt 侧边栏下与右侧审批图标和运行指示器并存时的中间截断表现",
                .agy,
                [.question("允许写入 StreamingMarkdownAttributedBlockRendererView.swift", ["允许一次", "拒绝"])],
                project: "Sololab-Enterprise-Monorepo-macOS-Client"
            ),
            Conversation("A", .pi, [.prose("极短单字符标题测试")], project: "π"),
            Conversation(
                "并发流式输出与后台审批计数压力验证 (Session #01)",
                .codex,
                [.prose("运行中会话")],
                project: "Sololab-Enterprise-Monorepo-macOS-Client"
            ),
            Conversation(
                "进程意外退出后的历史恢复状态展示",
                .grok,
                [.note("连接已中断")],
                project: "Sololab-Enterprise-Monorepo-macOS-Client",
                origin: .interrupted
            ),
            Conversation(
                "来自本地终端 Codex CLI 的只读归档历史记录（含长分支路径）",
                .codex,
                [.prose("CLI 历史预览")],
                project: "Sololab-Enterprise-Monorepo-macOS-Client",
                origin: .cliHistory
            ),
            Conversation(
                "请求执行 cargo test --workspace --all-targets",
                .agy,
                [.question("执行 cargo test", ["允许一次", "拒绝"])],
                project: "Rust-Core-Engine"
            )
        ]
        chats[2].running = true

        for i in 1...16 {
            chats.append(
                Conversation(
                    "批量历史会话压力条目 #\(String(format: "%02d", i)) · Engine Worker Pool Benchmark",
                    Agent.allCases[i % Agent.allCases.count],
                    [.prose("历史内容 \(i)")],
                    project: "Rust-Core-Engine",
                    origin: i.isMultiple(of: 4) ? .cliHistory : .active
                )
            )
        }

        let store = WorkbenchStore(chats: chats, projects: projects)
        store.expandedFolders = [
            "Mono/app",
            "Mono/app/Sources",
            "Mono/app/Sources/Features",
            "Mono/app/Sources/Features/FocusSession"
        ]
        store.selectedFileID = "Mono/app/Sources/Features/FocusSession/StreamingMarkdownAttributedBlockRendererView.swift"
        return store
    }

    @MainActor private func makeMissingDirectoryStore() -> WorkbenchStore {
        let projects = [
            WorkspaceProject(
                name: "Legacy-CLI-Adapter",
                branch: "main",
                path: "~/ moved-folder/Legacy-CLI-Adapter",
                directoryMissing: true,
                files: []
            ),
            WorkspaceProject(
                name: "Sololab-Swift",
                branch: "main",
                path: "~/Developer/Sololab-Swift",
                files: [
                    .file("Sololab-Swift/DESIGN.md", "DESIGN.md", icon: "doc.richtext"),
                    .file("Sololab-Swift/app/Sources/Features/Sidebar/Sidebar.swift", "Sidebar.swift", gitBadge: "M")
                ]
            )
        ]
        let chats = [
            Conversation(
                "迁移前保存的旧项目架构讨论（目录已移动）",
                .codex,
                [.prose("虽然本地目录已移动，历史记录依然安全保留供只读查阅。点击左侧「定位」即可恢复。")],
                project: "Legacy-CLI-Adapter",
                origin: .cliHistory
            ),
            Conversation(
                "主工作区正常活跃会话",
                .agy,
                [.prose("正常项目不受失效目录影响。")],
                project: "Sololab-Swift"
            )
        ]
        return WorkbenchStore(chats: chats, projects: projects)
    }

    @MainActor private func makeEmptyStore() -> WorkbenchStore {
        let projects = [
            WorkspaceProject(name: "Fresh-macOS-App", branch: "main", files: [])
        ]
        let initial = Conversation("欢迎体验新工作区", .codex, [], project: "Fresh-macOS-App")
        return WorkbenchStore(chats: [initial], projects: projects)
    }
}
