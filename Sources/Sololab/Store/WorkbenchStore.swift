import Foundation
import Observation
import SwiftUI

// MARK: - Layout & Workspace Models

enum WorkbenchLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case focus
    case split
    case grid

    var id: String { rawValue }

    var label: String {
        switch self {
        case .focus: return "Focus"
        case .split: return "Split"
        case .grid: return "Grid"
        }
    }

    var icon: String {
        switch self {
        case .focus: return "rectangle"
        case .split: return "rectangle.split.2x1"
        case .grid: return "square.grid.2x2"
        }
    }

    var shortcutDigit: String {
        switch self {
        case .focus: return "1"
        case .split: return "2"
        case .grid: return "3"
        }
    }
}

struct WorkspaceProject: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var path: String
    var branch: String
    var symbol: String

    init(id: UUID = UUID(), name: String, path: String, branch: String = "main", symbol: String = "folder") {
        self.id = id
        self.name = name
        self.path = path
        self.branch = branch
        self.symbol = symbol
    }
}

struct WorkbenchToast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let icon: String
    let accent: Color
}

// MARK: - Individual Observable Session (Isolated Fine-Grained Re-renders)

@Observable
@MainActor
final class AgentSession: Identifiable {
    let id: UUID
    var workspaceId: UUID
    var title: String
    var agentProfileId: UUID
    var status: ACPSessionStatus
    var messages: [ConversationMessage]
    var planSteps: [ACPPlanStep]
    var contextFiles: [String]
    var draftInput: String
    var activeTurnStartedAt: Date?
    var totalInputTokens: Int
    var totalOutputTokens: Int
    var lastLatencyMs: Int
    var isPinned: Bool
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        workspaceId: UUID,
        title: String,
        agentProfileId: UUID,
        status: ACPSessionStatus = .idle,
        messages: [ConversationMessage] = [],
        planSteps: [ACPPlanStep] = [],
        contextFiles: [String] = [],
        draftInput: String = "",
        totalInputTokens: Int = 0,
        totalOutputTokens: Int = 0,
        lastLatencyMs: Int = 0,
        isPinned: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.title = title
        self.agentProfileId = agentProfileId
        self.status = status
        self.messages = messages
        self.planSteps = planSteps
        self.contextFiles = contextFiles
        self.draftInput = draftInput
        self.totalInputTokens = totalInputTokens
        self.totalOutputTokens = totalOutputTokens
        self.lastLatencyMs = lastLatencyMs
        self.isPinned = isPinned
        self.updatedAt = updatedAt
    }

    var pendingPermission: ACPPermissionRequest? {
        for message in messages.reversed() {
            if let req = message.permissionRequest, req.decision == nil {
                return req
            }
        }
        return nil
    }

    var latestPreviewText: String {
        if let req = pendingPermission {
            return "Awaiting approval: \(req.command)"
        }
        if let last = messages.last {
            if !last.content.isEmpty {
                let singleLine = last.content
                    .replacingOccurrences(of: "#", with: "")
                    .replacingOccurrences(of: "`", with: "")
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return String(singleLine.prefix(140))
            }
            if !last.reasoning.isEmpty {
                return last.reasoning
            }
            if let tool = last.toolCalls.last {
                return "\(tool.kind.label): \(tool.title)"
            }
        }
        return "Ready for prompt via local ACP CLI"
    }

    var allToolCalls: [ACPToolCall] {
        messages.flatMap(\.toolCalls)
    }
}

// MARK: - Main Workbench Store

@Observable
@MainActor
final class WorkbenchStore {
    var workspaces: [WorkspaceProject]
    var agentProfiles: [ACPAgentProfile]
    var sessions: [AgentSession]

    var selectedSessionId: UUID?
    var splitSessionIds: [UUID] = []
    var layoutMode: WorkbenchLayoutMode = .focus
    var appearance: AppearancePreference = .system

    var isSidebarVisible: Bool = true
    var isInspectorVisible: Bool = true
    var isCommandPalettePresented: Bool = false
    var isRegistrySheetPresented: Bool = false

    var isBroadcastEnabled: Bool = true
    var broadcastDraft: String = ""
    var toast: WorkbenchToast?

    private let transport: any ACPTransport
    private var runningTasks: [UUID: Task<Void, Never>] = [:]
    private var toastDismissTask: Task<Void, Never>?

    init(transport: any ACPTransport = MockACPTransport()) {
        self.transport = transport

        let profiles = ACPAgentProfile.builtInProfiles
        self.agentProfiles = profiles

        let sololabWorkspace = WorkspaceProject(
            name: "Sololab-Swift",
            path: "/Users/qianyu/Developer/Sololab-Swift",
            branch: "main",
            symbol: "sparkles.rectangle.stack"
        )
        let bridgeWorkspace = WorkspaceProject(
            name: "ACP-Stdio-Bridge",
            path: "/Users/qianyu/Developer/acp-stdio-bridge",
            branch: "feat/ndjson-framing",
            symbol: "point.3.connected.trianglepath.dotted"
        )
        self.workspaces = [sololabWorkspace, bridgeWorkspace]

        let claude = profiles[0]
        let codex = profiles[1]
        let gemini = profiles[2]
        let opencode = profiles[3]

        let session1 = AgentSession(
            workspaceId: sololabWorkspace.id,
            title: "Fluid Workbench & Motion Craft",
            agentProfileId: claude.id,
            messages: [
                ConversationMessage(
                    role: .user,
                    content: "帮我设计 Sololab macOS 多 Agent 工作台的交互动效体系，让切换分栏、展开思考链、以及审批工具调用都有苹果原生级的顺滑手感。",
                    timestamp: Date().addingTimeInterval(-420)
                ),
                ConversationMessage(
                    role: .assistant,
                    content: """
                    ### macOS Fluid Motion System

                    已为 Sololab 建立了一套克制、可随时打断（interruptible）的弹簧动效规范：

                    - **默认 UI 过渡采用临界阻尼弹簧**：`response: 0.24–0.34, dampingFraction: 0.94–1.0`，避免不必要的回弹干扰阅读专注力。
                    - **按下即反馈（Zero-Latency Press）**：所有核心按钮在 Pointer-down 瞬间施加 `scaleEffect(0.97)`，配合 `0.20s` 轻弹恢复，消除「等待松手才响应」的迟滞感。
                    - **高频快捷键零动画**：`⌘K` 命令面板保持瞬间呼出与关闭，不拖慢每天触发上百次的操作节律。

                    ```swift
                    enum SololabMotion {
                        static let snappy = Animation.spring(response: 0.24, dampingFraction: 1.0)
                        static let fluid  = Animation.spring(response: 0.34, dampingFraction: 0.94)
                        static let tactile = Animation.spring(response: 0.20, dampingFraction: 0.84)
                    }
                    ```

                    你可以点击顶部 **Split** 切换到双栏并排模式，或发送包含 **「运行测试」** 的消息来体验实时 ACP 权限审批卡片。
                    """,
                    reasoning: "Evaluating macOS native window physics: sidebar vibrancy should stay anchored while content transitions with critically damped springs. Concentric radii (18pt composer shell → 10pt inner controls) and scroll-edge fade masks eliminate harsh 1px separators.",
                    isReasoningComplete: true,
                    reasoningDurationSeconds: 1.4,
                    toolCalls: [
                        ACPToolCall(
                            title: "Read DesignTokens.swift",
                            kind: .read,
                            status: .completed,
                            targetPath: "Sources/Sololab/DesignSystem/DesignTokens.swift",
                            outputPreview: "Verified adaptive Light/Dark semantic palette and native NSVisualEffectView material backing.",
                            durationMs: 182
                        ),
                        ACPToolCall(
                            title: "Edit MotionTokens.swift",
                            kind: .edit,
                            status: .completed,
                            targetPath: "Sources/Sololab/DesignSystem/MotionTokens.swift",
                            outputPreview: "Added critically damped springs, TactileButtonStyle, BreathingStatusDot, and Reduce Motion fallbacks.",
                            addedLines: 48,
                            removedLines: 12,
                            durationMs: 310
                        )
                    ],
                    timestamp: Date().addingTimeInterval(-390),
                    agentName: claude.name,
                    agentAccent: claude.accent,
                    inputTokens: 840,
                    outputTokens: 312,
                    latencyMs: 1420
                )
            ],
            planSteps: [
                ACPPlanStep(title: "Calibrate adaptive Light & Dark tokens", detail: "DesignTokens.swift", status: .completed),
                ACPPlanStep(title: "Implement critically damped spring kit", detail: "MotionTokens.swift", status: .completed),
                ACPPlanStep(title: "Wire multi-agent Split & Grid views", detail: "WorkbenchRootView.swift", status: .completed)
            ],
            contextFiles: ["DesignTokens.swift", "MotionTokens.swift", "SessionPaneView.swift"],
            totalInputTokens: 840,
            totalOutputTokens: 312,
            lastLatencyMs: 1420,
            isPinned: true,
            updatedAt: Date().addingTimeInterval(-390)
        )

        let session2 = AgentSession(
            workspaceId: sololabWorkspace.id,
            title: "ACP Stdio Transport Architecture",
            agentProfileId: codex.id,
            messages: [
                ConversationMessage(
                    role: .user,
                    content: "设计下一阶段接入真实本地 ACP CLI 的进程管理与并发协议层，确保多个 CLI 并行输出时 UI 依然稳在 120fps。",
                    timestamp: Date().addingTimeInterval(-900)
                ),
                ConversationMessage(
                    role: .assistant,
                    content: """
                    ### Actor-Isolated Local ACP Runtime

                    为了在多 Agent 并行输出时保持零掉帧，真实 ACP Stdio 层将完全复用当前的 `ACPTransport` 协议：

                    - **独立 `Process` + `Pipe` 托管**：每个活跃 Session 对应一个隔离的本地 CLI 子进程，退出或关闭标签时发送 `session/cancel` 并做优雅回收。
                    - **帧率对齐批处理**：stdout JSON-RPC 通知在后台 `actor` 内按 ~16ms 合并 token delta，再投递至对应的 `@Observable` `AgentSession`，避免触发全局视图刷新。
                    - **细粒度权限挂起**：遇到 `session/request_permission` 时挂起该工具调用，其他并行 Agent 进程不受阻塞。

                    ```swift
                    protocol ACPTransport: Sendable {
                        func runTurn(sessionId: UUID, profile: ACPAgentProfile, prompt: String, ...) -> AsyncThrowingStream<ACPSessionEvent, Error>
                        func resolvePermission(requestId: UUID, decision: PermissionDecision) async
                        func cancelTurn(sessionId: UUID) async
                    }
                    ```
                    """,
                    reasoning: "Checking Swift 6 strict concurrency boundaries. Keeping ACPTransport Sendable and isolating each AgentSession as its own @Observable model prevents cross-pane invalidation during parallel streaming.",
                    isReasoningComplete: true,
                    reasoningDurationSeconds: 1.1,
                    toolCalls: [
                        ACPToolCall(
                            title: "Read ACPTransport.swift",
                            kind: .read,
                            status: .completed,
                            targetPath: "Sources/Sololab/ACP/ACPTransport.swift",
                            outputPreview: "Protocol signature is transport-agnostic — ready for LocalStdioACPTransport drop-in.",
                            durationMs: 124
                        )
                    ],
                    timestamp: Date().addingTimeInterval(-860),
                    agentName: codex.name,
                    agentAccent: codex.accent,
                    inputTokens: 610,
                    outputTokens: 248,
                    latencyMs: 1180
                )
            ],
            planSteps: [
                ACPPlanStep(title: "Define Sendable ACPTransport contract", detail: "ACPTransport.swift", status: .completed),
                ACPPlanStep(title: "Validate Swift 6 actor isolation", detail: "MockACPTransport.swift", status: .completed),
                ACPPlanStep(title: "Prepare JSON-RPC NDJSON stdio runner", detail: "Phase 2", status: .pending)
            ],
            contextFiles: ["ACPModels.swift", "ACPTransport.swift"],
            totalInputTokens: 610,
            totalOutputTokens: 248,
            lastLatencyMs: 1180,
            updatedAt: Date().addingTimeInterval(-860)
        )

        let session3 = AgentSession(
            workspaceId: sololabWorkspace.id,
            title: "Visual Hierarchy & Dark Surface Audit",
            agentProfileId: gemini.id,
            messages: [
                ConversationMessage(
                    role: .user,
                    content: "审视一下多栏并行视图的视觉留白、边框层次和浅深双主题的耐看度。",
                    timestamp: Date().addingTimeInterval(-1600)
                ),
                ConversationMessage(
                    role: .assistant,
                    content: """
                    ### Surface & Hierarchy Notes

                    耐看的桌面工作台靠的不是炫技渐变，而是**克制的灰度阶梯与精准的边缘光**：

                    1. **浅色模式**：采用温润中性灰画布 (`#F8F8F7`) 搭配纯白卡片 (`#FFFFFF`) 与柔散环境影，长时间阅读不刺眼。
                    2. **深色模式**：采用低对比碳黑阶梯 (`#131315` → `#1B1B1E` → `#232327`)，并在浮层卡片顶部加一条 `0.75pt` 极淡高光边，模拟真实材质受光。
                    3. **等宽数字对齐**：所有计时器、Token 计数与 diff 统计启用 `.monospacedDigit()`，流式增长时数字不会左右抖动。
                    """,
                    reasoning: "Auditing contrast ratios across Light and Dark surfaces to make sure muted metadata stays legible without competing with primary code & prose.",
                    isReasoningComplete: true,
                    reasoningDurationSeconds: 0.9,
                    toolCalls: [
                        ACPToolCall(
                            title: "Search color tokens",
                            kind: .search,
                            status: .completed,
                            targetPath: "Sources/Sololab/DesignSystem/",
                            outputPreview: "Verified 6 calibrated AgentAccent hues and semantic status tokens across Aqua & DarkAqua.",
                            durationMs: 96
                        )
                    ],
                    timestamp: Date().addingTimeInterval(-1560),
                    agentName: gemini.name,
                    agentAccent: gemini.accent,
                    inputTokens: 520,
                    outputTokens: 210,
                    latencyMs: 940
                )
            ],
            planSteps: [
                ACPPlanStep(title: "Audit light/dark neutral ramps", detail: "DesignTokens.swift", status: .completed),
                ACPPlanStep(title: "Check tabular numeric alignment", detail: "SessionPaneView.swift", status: .completed)
            ],
            contextFiles: ["DesignTokens.swift"],
            totalInputTokens: 520,
            totalOutputTokens: 210,
            lastLatencyMs: 940,
            updatedAt: Date().addingTimeInterval(-1560)
        )

        let session4 = AgentSession(
            workspaceId: bridgeWorkspace.id,
            title: "NDJSON Framing Benchmark",
            agentProfileId: opencode.id,
            messages: [
                ConversationMessage(
                    role: .user,
                    content: "帮我准备一个轻量基准脚本，用来测试本地 ACP CLI 高频流式输出时的解析延迟。",
                    timestamp: Date().addingTimeInterval(-2400)
                ),
                ConversationMessage(
                    role: .assistant,
                    content: """
                    ### Lightweight Framing Benchmark

                    已准备好最小基准思路：通过模拟 2,000 次/秒的 `session/update` NDJSON 行写入管道，测量解码到 UI 批次提交的 P99 延迟（目标 `< 2ms`）。随时可以发送指令让我展开实现。
                    """,
                    reasoning: "Keeping benchmark footprint tiny so it can run inside `swift test` without external fixtures.",
                    isReasoningComplete: true,
                    reasoningDurationSeconds: 0.6,
                    toolCalls: [],
                    timestamp: Date().addingTimeInterval(-2380),
                    agentName: opencode.name,
                    agentAccent: opencode.accent,
                    inputTokens: 290,
                    outputTokens: 98,
                    latencyMs: 640
                )
            ],
            planSteps: [],
            contextFiles: ["Package.swift"],
            totalInputTokens: 290,
            totalOutputTokens: 98,
            lastLatencyMs: 640,
            updatedAt: Date().addingTimeInterval(-2380)
        )

        self.sessions = [session1, session2, session3, session4]
        self.selectedSessionId = session1.id
        self.splitSessionIds = [session1.id, session2.id]
    }

    // MARK: - Computed Queries

    var selectedSession: AgentSession? {
        guard let id = selectedSessionId else { return sessions.first }
        return sessions.first(where: { $0.id == id }) ?? sessions.first
    }

    var activeSessions: [AgentSession] {
        sessions.filter { $0.status.isActive }
    }

    var awaitingApprovalSessions: [AgentSession] {
        sessions.filter { $0.status == .awaitingApproval }
    }

    var splitSessions: [AgentSession] {
        let resolved = splitSessionIds.compactMap { id in
            sessions.first(where: { $0.id == id })
        }
        if resolved.isEmpty {
            return Array(sessions.prefix(2))
        }
        return resolved
    }

    func profile(for session: AgentSession) -> ACPAgentProfile {
        agentProfiles.first(where: { $0.id == session.agentProfileId }) ?? agentProfiles[0]
    }

    func workspace(for session: AgentSession) -> WorkspaceProject {
        workspaces.first(where: { $0.id == session.workspaceId }) ?? workspaces[0]
    }

    func sessions(in workspace: WorkspaceProject) -> [AgentSession] {
        sessions
            .filter { $0.workspaceId == workspace.id }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    // MARK: - Navigation & Layout Actions

    func selectSession(_ session: AgentSession, switchToFocusIfGrid: Bool = false) {
        selectedSessionId = session.id
        if layoutMode == .split && !splitSessionIds.contains(session.id) {
            if splitSessionIds.count >= 2 {
                splitSessionIds[0] = session.id
            } else {
                splitSessionIds.append(session.id)
            }
        } else if layoutMode == .grid && switchToFocusIfGrid {
            layoutMode = .focus
        }
    }

    func toggleInSplit(_ session: AgentSession) {
        if let idx = splitSessionIds.firstIndex(of: session.id) {
            if splitSessionIds.count > 1 {
                splitSessionIds.remove(at: idx)
            }
        } else {
            if splitSessionIds.count >= 3 {
                splitSessionIds.removeLast()
            }
            splitSessionIds.append(session.id)
        }
        if layoutMode != .split {
            layoutMode = .split
        }
    }

    func createSession(in workspace: WorkspaceProject? = nil, agent: ACPAgentProfile? = nil) -> AgentSession {
        let targetWorkspace = workspace ?? (selectedSession.map { self.workspace(for: $0) } ?? workspaces[0])
        let targetAgent = agent ?? agentProfiles.first(where: \.isEnabled) ?? agentProfiles[0]

        let newSession = AgentSession(
            workspaceId: targetWorkspace.id,
            title: "New \(targetAgent.name) Session",
            agentProfileId: targetAgent.id,
            contextFiles: ["Package.swift"]
        )
        sessions.insert(newSession, at: 0)
        selectedSessionId = newSession.id

        if layoutMode == .split {
            if splitSessionIds.count < 3 {
                splitSessionIds.append(newSession.id)
            } else {
                splitSessionIds[splitSessionIds.count - 1] = newSession.id
            }
        }
        showToast("Started \(targetAgent.name) in \(targetWorkspace.name)", icon: targetAgent.symbol, accent: targetAgent.accent.color)
        return newSession
    }

    func switchAgent(for session: AgentSession, to profile: ACPAgentProfile) {
        session.agentProfileId = profile.id
        showToast("Switched pane to \(profile.name)", icon: profile.symbol, accent: profile.accent.color)
    }

    func addAgentProfile(_ profile: ACPAgentProfile) {
        agentProfiles.append(profile)
        showToast("Registered \(profile.name) (\(profile.command))", icon: "checkmark.circle.fill", accent: profile.accent.color)
    }

    func updateAgentProfile(_ profile: ACPAgentProfile) {
        if let idx = agentProfiles.firstIndex(where: { $0.id == profile.id }) {
            agentProfiles[idx] = profile
        }
    }

    func deleteAgentProfile(_ profile: ACPAgentProfile) {
        guard agentProfiles.count > 1 else { return }
        agentProfiles.removeAll(where: { $0.id == profile.id })
        let fallback = agentProfiles[0]
        for session in sessions where session.agentProfileId == profile.id {
            session.agentProfileId = fallback.id
        }
    }

    // MARK: - ACP Streaming Execution

    func sendPrompt(_ rawPrompt: String, to session: AgentSession) {
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        // Cancel existing turn if user interrupts mid-stream
        if session.status.isActive {
            cancelSession(session)
        }

        let agent = profile(for: session)
        let project = workspace(for: session)

        if session.messages.isEmpty || session.title.hasPrefix("New ") {
            let candidate = prompt.replacingOccurrences(of: "\n", with: " ")
            session.title = candidate.count > 36 ? String(candidate.prefix(36)) + "…" : candidate
        }

        let userMessage = ConversationMessage(role: .user, content: prompt)
        session.messages.append(userMessage)
        session.draftInput = ""
        session.updatedAt = Date()
        session.activeTurnStartedAt = Date()
        session.status = .thinking

        let assistantMessage = ConversationMessage(
            role: .assistant,
            content: "",
            reasoning: "",
            isReasoningComplete: false,
            agentName: agent.name,
            agentAccent: agent.accent
        )
        session.messages.append(assistantMessage)
        let assistantId = assistantMessage.id

        let stream = transport.runTurn(
            sessionId: session.id,
            profile: agent,
            prompt: prompt,
            workspacePath: project.path,
            contextFiles: session.contextFiles
        )

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                for try await event in stream {
                    await MainActor.run {
                        self.apply(event: event, to: session, assistantMessageId: assistantId)
                    }
                }
            } catch {
                await MainActor.run {
                    session.status = .error(error.localizedDescription)
                    session.activeTurnStartedAt = nil
                }
            }
            await MainActor.run {
                _ = self.runningTasks.removeValue(forKey: session.id)
            }
        }
        runningTasks[session.id] = task
    }

    func broadcastPromptToSplitPanes() {
        let prompt = broadcastDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        let targets = splitSessions
        broadcastDraft = ""
        for session in targets {
            sendPrompt(prompt, to: session)
        }
        showToast("Dispatched to \(targets.count) parallel agents", icon: "paperplane.fill", accent: SololabPalette.statusRunning)
    }

    func cancelSession(_ session: AgentSession) {
        runningTasks[session.id]?.cancel()
        runningTasks.removeValue(forKey: session.id)
        session.status = .idle
        session.activeTurnStartedAt = nil
        if let idx = session.messages.indices.last, session.messages[idx].role == .assistant {
            session.messages[idx].isReasoningComplete = true
            if session.messages[idx].content.isEmpty {
                session.messages[idx].content = "_Generation stopped._"
            }
        }
        Task {
            await transport.cancelTurn(sessionId: session.id)
        }
    }

    func resolvePermission(for session: AgentSession, requestId: UUID, decision: PermissionDecision) {
        if let msgIdx = session.messages.lastIndex(where: { $0.permissionRequest?.id == requestId }) {
            session.messages[msgIdx].permissionRequest?.decision = decision
        }
        Task {
            await transport.resolvePermission(requestId: requestId, decision: decision)
        }
    }

    /// Demo action to experience true multi-agent parallel streaming + interactive ACP permission flow.
    func triggerParallelDemo() {
        let targets = Array(sessions.prefix(3))
        guard !targets.isEmpty else { return }
        if layoutMode == .focus {
            splitSessionIds = Array(targets.prefix(2).map(\.id))
            layoutMode = .split
        }
        let prompts = [
            "优化多 Agent 分栏切换时的弹簧动效，并运行测试验证交互状态。",
            "检查 ACP 并发流式管道在多 CLI 同时输出时的背压处理并 run test。",
            "对比浅色与深色模式下卡片层级、文字对比度与等宽数字排版的耐看度。"
        ]
        for (idx, session) in targets.enumerated() {
            let prompt = prompts[idx % prompts.count]
            sendPrompt(prompt, to: session)
        }
        showToast("Launched 3 parallel ACP agents", icon: "sparkles", accent: SololabPalette.statusRunning)
    }

    // MARK: - Event Reducer

    private func apply(event: ACPSessionEvent, to session: AgentSession, assistantMessageId: UUID) {
        guard let msgIndex = session.messages.firstIndex(where: { $0.id == assistantMessageId }) else { return }

        switch event {
        case .turnStarted:
            session.status = .thinking

        case .planUpdated(let steps):
            session.planSteps = steps

        case .thoughtDelta(let chunk):
            session.status = .thinking
            session.messages[msgIndex].reasoning += chunk

        case .thoughtFinished(let seconds):
            session.messages[msgIndex].isReasoningComplete = true
            session.messages[msgIndex].reasoningDurationSeconds = seconds

        case .toolCallStarted(let call):
            session.messages[msgIndex].toolCalls.append(call)
            session.status = call.status == .awaitingApproval ? .awaitingApproval : .runningTool(call.title)

        case .toolCallUpdated(let updated):
            if let toolIdx = session.messages[msgIndex].toolCalls.firstIndex(where: { $0.id == updated.id }) {
                session.messages[msgIndex].toolCalls[toolIdx] = updated
            }
            if updated.status == .running {
                session.status = .runningTool(updated.title)
            }

        case .permissionRequested(let request):
            session.messages[msgIndex].permissionRequest = request
            session.status = .awaitingApproval

        case .permissionResolved(let requestId, let decision):
            if session.messages[msgIndex].permissionRequest?.id == requestId {
                session.messages[msgIndex].permissionRequest?.decision = decision
            }
            session.status = .thinking

        case .messageDelta(let delta):
            session.status = .streaming
            session.messages[msgIndex].content += delta
            session.updatedAt = Date()

        case .usageUpdated(let input, let output, let latencyMs):
            session.messages[msgIndex].inputTokens = input
            session.messages[msgIndex].outputTokens = output
            session.messages[msgIndex].latencyMs = latencyMs
            session.lastLatencyMs = latencyMs

        case .turnCompleted:
            session.messages[msgIndex].isReasoningComplete = true
            session.totalInputTokens += session.messages[msgIndex].inputTokens
            session.totalOutputTokens += session.messages[msgIndex].outputTokens
            session.status = .idle
            session.activeTurnStartedAt = nil
            session.updatedAt = Date()

        case .turnCancelled:
            session.messages[msgIndex].isReasoningComplete = true
            session.status = .idle
            session.activeTurnStartedAt = nil
        }
    }

    // MARK: - Subtle Toast Feedback

    func showToast(_ message: String, icon: String, accent: Color = SololabPalette.inkPrimary) {
        toastDismissTask?.cancel()
        toast = WorkbenchToast(message: message, icon: icon, accent: accent)
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.toast = nil
            }
        }
    }
}
