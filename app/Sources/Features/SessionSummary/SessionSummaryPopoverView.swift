import AppKit
import SololabCore
import SwiftUI

struct SessionSummaryPopoverView: View {
    let chat: Conversation
    let store: WorkbenchStore
    let projectInfo: WorkspaceProject?
    let controller: SessionSummaryController
    var engine: RustCoreEngineClient? = nil
    let showGitChanges: () -> Void

    @State private var copiedPath = false
    @State private var copiedSessionID = false
    @State private var hasWarmLink = false

    private var resolvedWorkspacePath: String? {
        if let path = projectInfo?.path, !path.isEmpty {
            return (path as NSString).expandingTildeInPath
        }
        if let cwd = chat.native?.cwd, !cwd.isEmpty {
            return (cwd as NSString).expandingTildeInPath
        }
        return nil
    }

    private var workspaceSummary: SessionWorkspaceSummary {
        SessionWorkspaceSummary(
            projectName: chat.project,
            fullPath: resolvedWorkspacePath,
            abbreviatedPath: resolvedWorkspacePath.map(SessionWorkspaceSummary.abbreviateHomePath),
            directoryMissing: projectInfo?.directoryMissing == true,
            gitState: controller.gitState
        )
    }

    private var usageSummary: SessionUsageSummary {
        SessionUsageSummary.build(chat: chat, persistedSamples: store.usageSamples)
    }

    private var runtimeStatus: SessionRuntimeStatus {
        SessionRuntimeStatus.resolve(for: chat)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            headerBar
            workspaceCard
            sessionUsageCard
            backgroundProcessesCard
        }
        .padding(DS.Space.lg)
        .frame(width: DS.Size.summaryPopoverWidth)
        .frame(maxHeight: DS.Size.summaryPopoverMaxHeight)
        .onAppear {
            refreshWarmLinkState()
        }
        .onChange(of: chat.running) { _, _ in
            refreshWarmLinkState()
        }
    }

    private func refreshWarmLinkState() {
        hasWarmLink = !chat.running && !chat.waiting && (engine?.hasWarmLink(for: chat) == true)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: DS.Space.sm) {
            Text("会话摘要")
                .font(DS.Typography.controlSemibold)
                .foregroundStyle(DS.Color.contentPrimary)

            Spacer(minLength: 0)

            if controller.isRefreshing {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("正在刷新会话摘要")
            } else {
                IconButton("arrow.clockwise", label: "刷新会话摘要") {
                    controller.refreshNow(for: chat, workspacePath: resolvedWorkspacePath)
                }
                .help("重新探测 Git 状态与本对话后台进程")
            }
        }
    }

    // MARK: - Section 1: Workspace & Git

    private var workspaceCard: some View {
        let workspace = workspaceSummary

        return VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.sm) {
                Text("工作区与 Git")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                Spacer(minLength: DS.Space.sm)

                gitStatusAccessory(workspace.gitState)
            }

            HStack(spacing: DS.Space.sm) {
                Image(systemName: workspace.directoryMissing ? "folder.badge.questionmark" : "folder")
                    .font(DS.Typography.control)
                    .foregroundStyle(
                        workspace.directoryMissing ? DS.Color.statusWarning : DS.Color.contentSecondary
                    )
                    .accessibilityHidden(true)

                Text(workspace.displayTitle)
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
            }

            if let abbreviated = workspace.abbreviatedPath, let fullPath = workspace.fullPath {
                HStack(spacing: DS.Space.xs) {
                    Text(abbreviated)
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(fullPath)

                    Spacer(minLength: DS.Space.xs)

                    IconButton(copiedPath ? "checkmark" : "doc.on.doc", label: copiedPath ? "已复制工作目录" : "复制工作目录") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(fullPath, forType: .string)
                        copiedPath = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copiedPath = false
                        }
                    }
                    .help("复制路径")

                    if !workspace.directoryMissing && FileManager.default.fileExists(atPath: fullPath) {
                        IconButton("folder.badge.gearshape", label: "在访达中显示目录") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: fullPath)])
                        }
                        .help("在访达中显示")
                    }
                }
            } else {
                Text("未绑定项目目录，当前在独立会话环境中运行。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
            }
        }
        .padding(DS.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    @ViewBuilder
    private func gitStatusAccessory(_ state: GitWorkspaceState) -> some View {
        switch state {
        case .noWorkspace:
            EmptyView()
        case .directoryMissing:
            Text("目录不可访问")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.statusWarning)
        case .loading:
            Text("探测中…")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentTertiary)
        case .notARepository:
            Text("非 Git 仓库")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentTertiary)
        case let .repository(status):
            let branch = GitRepositoryStatus(
                branchName: status.branchName, isDetachedHead: status.isDetachedHead,
                dirtyFileCount: 0, aheadCount: status.aheadCount, behindCount: status.behindCount
            )
            ContextPill(branch.pillLabel, systemImage: "arrow.triangle.branch")
                .help(status.detailTooltip)
            if status.dirtyFileCount > 0 {
                Button(action: showGitChanges) {
                    Text("· \(status.dirtyFileCount) 改动")
                        .font(DS.Typography.captionMedium)
                        .monospacedDigit()
                        .foregroundStyle(DS.Color.accent)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("在右侧栏查看 Git 未提交改动")
                .accessibilityLabel("查看 \(status.dirtyFileCount) 个未提交改动")
                .accessibilityIdentifier("summary-git-changes")
            }
        case let .unavailable(reason):
            Text("Git 不可用")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentTertiary)
                .help(reason)
        }
    }

    // MARK: - Section 2: Session Metadata, Context Window & Token Usage

    private var sessionUsageCard: some View {
        let usage = usageSummary
        let status = runtimeStatus

        return VStack(alignment: .leading, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.sm) {
                    AgentBadge(agent: chat.agent, model: chat.model, showsName: true, isRunning: chat.running)

                    Spacer(minLength: DS.Space.xs)

                    if hasWarmLink, let engine {
                        Text("连接已就绪 · 可直接追问")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.statusSuccess)
                            .help("后台驻留活跃 ACP 连接，连续追问零冷启动")

                        ActionButton("释放连接", variant: .secondary, size: .compact) {
                            engine.releaseSession(chat)
                            hasWarmLink = false
                            Task {
                                try? await Task.sleep(for: .milliseconds(120))
                                refreshWarmLinkState()
                            }
                        }
                        .fixedSize()
                        .help("关闭后台驻留的 ACP 进程，释放终端锁方便直接续接")
                    } else if !status.isWarning, !chat.running, !chat.waiting, !chat.syncing,
                              chat.native != nil, (chat.agent == .codex || chat.agent == .agy) {
                        Text("已释放终端锁")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .help("当前未占用终端会话锁，可在终端打开或在此直接发送续接")
                    } else {
                        Text(status.label)
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(status.isWarning ? DS.Color.statusWarning : DS.Color.contentSecondary)
                    }
                }

                HStack(spacing: DS.Space.xs) {
                    Text(sessionConfigLine(status: status))
                        .font(DS.Typography.caption)
                        .foregroundStyle(
                            status.isFullAccessMode ? DS.Color.statusWarning : DS.Color.contentSecondary
                        )
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: DS.Space.xs)

                    if let sessionID = chat.native?.sessionId, !sessionID.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(sessionID, forType: .string)
                            copiedSessionID = true
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                copiedSessionID = false
                            }
                        } label: {
                            HStack(spacing: DS.Space.xxs) {
                                Text(copiedSessionID ? "已复制 ID" : "ID \(abbreviatedSessionID(sessionID))")
                                    .font(DS.Typography.code)
                                    .foregroundStyle(DS.Color.contentTertiary)
                                Image(systemName: copiedSessionID ? "checkmark" : "doc.on.doc")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.contentTertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("点击复制完整会话 ID：\(sessionID)")
                        .accessibilityLabel("复制会话 ID")
                    }
                }
            }

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)

            contextMeterSection(usage: usage)

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)

            tokenUsageSection(usage: usage)
        }
        .padding(DS.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private func contextMeterSection(usage: SessionUsageSummary) -> some View {
        let ratio: Double = {
            guard let ctx = usage.contextUsage, ctx.size > 0 else { return 0 }
            return min(1.0, max(0.0, Double(ctx.used) / Double(ctx.size)))
        }()
        let barColor: Color = {
            guard let pct = usage.contextPercent else { return DS.Color.surfaceSelected }
            if pct >= 85 { return DS.Color.statusDanger }
            if pct >= 65 { return DS.Color.statusWarning }
            return DS.Color.accent
        }()

        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                Text("上下文占用")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                Spacer(minLength: DS.Space.sm)

                if let ctx = usage.contextUsage, let pct = usage.contextPercent, ctx.size > 0 {
                    Text("\(pct)%")
                        .font(DS.Typography.controlSemibold.monospacedDigit())
                        .foregroundStyle(barColor)

                    Text("\(UsageFormat.tokens(Double(ctx.used))) / \(UsageFormat.tokens(Double(ctx.size)))")
                        .font(DS.Typography.caption.monospacedDigit())
                        .foregroundStyle(DS.Color.contentSecondary)
                        .help("\(ctx.used.formatted()) / \(ctx.size.formatted()) tokens")
                } else {
                    Text("暂未上报")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                }
            }

            GeometryReader { bounds in
                Capsule(style: .continuous)
                    .fill(DS.Color.surfaceSelected)
                    .overlay(alignment: .leading) {
                        if usage.contextPercent != nil {
                            Capsule(style: .continuous)
                                .fill(barColor)
                                .frame(width: max(DS.Space.xs, bounds.size.width * ratio))
                        }
                    }
            }
            .frame(height: DS.Space.xs)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("上下文占用")
            .accessibilityValue(usage.contextPercent.map { "\($0)%" } ?? "暂未上报")
        }
    }

    private func tokenUsageSection(usage: SessionUsageSummary) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                Text("Token 消耗")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                Spacer(minLength: DS.Space.sm)

                if usage.hasTokenData {
                    Text(usage.totalTokensText)
                        .font(DS.Typography.controlSemibold.monospacedDigit())
                        .foregroundStyle(DS.Color.contentPrimary)

                    Text("\(usage.turnCount) 轮")
                        .font(DS.Typography.caption.monospacedDigit())
                        .foregroundStyle(DS.Color.contentSecondary)

                    if usage.costText != "—" {
                        Text(usage.isCostEstimated ? "估算 \(usage.costText)" : usage.costText)
                            .font(DS.Typography.caption.monospacedDigit())
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                } else {
                    Text("\(usage.turnCount) 轮 · 暂无上报")
                        .font(DS.Typography.caption.monospacedDigit())
                        .foregroundStyle(DS.Color.contentTertiary)
                }
            }

            if usage.hasTokenData {
                HStack(spacing: DS.Space.md) {
                    Text("输入 \(usage.inputTokensText)")
                    Text("缓存 \(usage.cachedReadTokensText)")
                    Text("输出 \(usage.outputTokensText)")
                    if let thought = usage.thoughtTokensText {
                        Text("推理 \(thought)")
                    }
                    Spacer(minLength: 0)
                }
                .font(DS.Typography.caption.monospacedDigit())
                .foregroundStyle(DS.Color.contentSecondary)
                .lineLimit(1)
            }
        }
    }

    // MARK: - Section 3: Active Background Processes (Strict This-Conversation Only)

    private var backgroundProcessesCard: some View {
        let processes = controller.activeProcesses

        return VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.sm) {
                Text("本对话后台进程")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                if !processes.isEmpty {
                    Text("\(processes.count)")
                        .font(DS.Typography.captionMedium.monospacedDigit())
                        .foregroundStyle(DS.Color.contentPrimary)
                }

                Spacer(minLength: 0)

                if processes.count >= 2 {
                    Button("全部停止") {
                        controller.stopAllProcesses(in: chat, workspacePath: resolvedWorkspacePath)
                    }
                    .buttonStyle(.plain)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.statusDanger)
                    .help("停止并强制清理本对话启动的全部活跃后台进程")
                }
            }

            if processes.isEmpty {
                Text("当前对话无活跃后台进程")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, DS.Space.xs)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.sm) {
                        ForEach(processes) { process in
                            processRow(process)
                        }
                    }
                }
                .frame(maxHeight: DS.Size.summaryProcessListMaxHeight)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(DS.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private func processRow(_ process: ManagedBackgroundProcess) -> some View {
        let isStopping = process.stopState == .stopping

        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.sm) {
                if isStopping {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: DS.Size.agentDot, height: DS.Size.agentDot)
                } else {
                    Circle()
                        .fill(DS.Color.statusSuccess)
                        .frame(width: DS.Size.voiceRecDot, height: DS.Size.voiceRecDot)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    HStack(spacing: DS.Space.xs) {
                        Text(process.displayCommand)
                            .font(DS.Typography.controlMedium)
                            .foregroundStyle(DS.Color.contentPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if let child = process.childSummary {
                            Text("· \(child)")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentSecondary)
                                .lineLimit(1)
                        }
                    }

                    Text(processMetaLine(process))
                        .font(DS.Typography.caption.monospacedDigit())
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(1)
                }
                .help(process.detailTooltip)

                Spacer(minLength: DS.Space.xs)

                if let localURL = process.primaryLocalURL, let port = process.primaryPort {
                    IconButton("safari", label: "在浏览器打开 localhost:\(port)") {
                        NSWorkspace.shared.open(localURL)
                    }
                    .help("打开 \(localURL.absoluteString)")
                }

                ActionButton(
                    isStopping ? "强制停止" : "停止",
                    systemImage: "stop.fill",
                    variant: .destructive,
                    size: .compact
                ) {
                    controller.stopProcess(process, in: chat, workspacePath: resolvedWorkspacePath)
                }
                .fixedSize()
                .help(isStopping ? "立即发送 SIGKILL 强制结束进程树" : "停止进程树（1.5 秒未退出自动强制终止）")
            }

            if case let .failed(reason) = process.stopState {
                Text(reason)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.statusDanger)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, DS.Space.sm)
        .background(DS.Color.surfaceCanvas, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
    }

    // MARK: - Formatting Helpers

    private func sessionConfigLine(status: SessionRuntimeStatus) -> String {
        var parts: [String] = []
        if let effort = chat.thoughtLevelName, !effort.isEmpty {
            parts.append(effort)
        }
        if SessionCatalog.isNonDefaultSpeed(chat.speed),
           let speedLabel = (chat.speedName ?? chat.speed), !speedLabel.isEmpty {
            parts.append(speedLabel)
        }
        if let modeId = chat.modeId, !modeId.isEmpty {
            parts.append(ModeOption.localizedTitle(id: modeId, fallback: chat.modeName))
        } else if let mode = chat.modeName, !mode.isEmpty {
            parts.append(mode)
        } else if status.isFullAccessMode {
            parts.append("完全访问权限")
        }
        if parts.isEmpty {
            return "默认配置"
        }
        return parts.joined(separator: " · ")
    }

    private func abbreviatedSessionID(_ sessionID: String) -> String {
        guard sessionID.count > 8 else { return sessionID }
        return String(sessionID.prefix(8)) + "…"
    }

    private func processMetaLine(_ process: ManagedBackgroundProcess) -> String {
        var parts: [String] = [process.rootIdentity.pid > 0 ? "PID \(process.rootIdentity.pid)" : "ACP 协议托管"]
        if let port = process.primaryPort {
            let extra = process.listeningPorts.count > 1 ? " +\(process.listeningPorts.count - 1)" : ""
            parts.append(":\(port)\(extra)")
        }
        parts.append("运行 \(process.formattedUptime())")
        return parts.joined(separator: " · ")
    }
}
