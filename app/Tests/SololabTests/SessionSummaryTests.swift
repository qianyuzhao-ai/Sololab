import Darwin
import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor
struct SessionSummaryTests {
    // MARK: - Availability & Empty Session Guard

    @Test func availabilityDisablesEmptySessionAndEnablesPopulatedSessions() {
        let empty = Conversation("新聊天", .agy, project: "Sololab")
        #expect(SessionSummaryAvailability.canOpen(for: empty) == false)

        let withPrompt = Conversation("新聊天", .agy, [.prompt("你好", [])], project: "Sololab")
        #expect(SessionSummaryAvailability.canOpen(for: withPrompt) == true)

        let withNative = Conversation("历史会话", .codex, [], project: "Sololab")
        withNative.native = NativeSession(sessionId: "sess-1", cwd: "/tmp/demo")
        #expect(SessionSummaryAvailability.canOpen(for: withNative) == true)

        let running = Conversation("运行中", .grok, [], project: nil)
        running.running = true
        #expect(SessionSummaryAvailability.canOpen(for: running) == true)

        let syncing = Conversation("同步中", .pi, [], project: nil)
        syncing.syncing = true
        #expect(SessionSummaryAvailability.canOpen(for: syncing) == true)
    }

    // MARK: - Git Parsing & Workspace Inspection

    @Test func gitPorcelainV2ParsesBranchDirtyCountAndAheadBehind() {
        let output = """
        # branch.oid 86b5a66f1234567890abcdef
        # branch.head feat/summary
        # branch.upstream origin/feat/summary
        # branch.ab +2 -1
        1 .M N... 100644 100644 100644 abc def app/Sources/Window/Workbench.swift
        ? docs/V1/session-summary.md
        """
        let status = GitWorkspaceInspector.parsePorcelainV2(output)
        #expect(status == GitRepositoryStatus(
            branchName: "feat/summary",
            isDetachedHead: false,
            dirtyFileCount: 2,
            aheadCount: 2,
            behindCount: 1
        ))
        #expect(status?.pillLabel == "feat/summary · 2 改动 · ↑2 ↓1")
    }

    @Test func gitPorcelainV2ParsesDetachedHeadAndHeadFallback() {
        let detachedOutput = """
        # branch.oid c2232f5987654321
        # branch.head (detached)
        """
        let detached = GitWorkspaceInspector.parsePorcelainV2(detachedOutput)
        #expect(detached?.isDetachedHead == true)
        #expect(detached?.branchName == "c2232f5")
        #expect(detached?.pillLabel == "HEAD @ c2232f5")

        let refHead = GitWorkspaceInspector.parseHeadFileContent("ref: refs/heads/main\n")
        #expect(refHead?.branchName == "main")
        #expect(refHead?.isDetachedHead == false)

        let commitHead = GitWorkspaceInspector.parseHeadFileContent("b0b6527999999999\n")
        #expect(commitHead?.branchName == "b0b6527")
        #expect(commitHead?.isDetachedHead == true)

        let root = URL(fileURLWithPath: "/tmp/worktree-demo", isDirectory: true)
        let resolved = GitWorkspaceInspector.parseGitDirPointer("gitdir: ../.git/worktrees/demo\n", relativeTo: root)
        #expect(resolved?.path == "/tmp/.git/worktrees/demo")
    }

    @Test func gitInspectorHandlesMissingAndNonGitDirectories() async throws {
        #expect(await GitWorkspaceInspector.inspect(directory: nil) == .noWorkspace)
        #expect(await GitWorkspaceInspector.inspect(directory: "/tmp/does-not-exist-\(UUID().uuidString)") == .directoryMissing)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sololab-nongit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        #expect(await GitWorkspaceInspector.inspect(directory: tempDir.path) == .notARepository)
    }

    // MARK: - Session Usage & Runtime Status

    @Test func sessionUsageSummaryAggregatesTurnsContextAndHandlesMissingData() {
        let emptyUsageChat = Conversation("无用量", .agy, [.prompt("你好", []), .prose("回复")], project: nil)
        let emptySummary = SessionUsageSummary.build(chat: emptyUsageChat)
        #expect(emptySummary.turnCount == 1)
        #expect(emptySummary.hasTokenData == false)
        #expect(emptySummary.contextPercent == nil)
        #expect(emptySummary.costText == "—")

        let populated = Conversation(
            "有统计",
            .codex,
            [.prompt("一", []), .prose("答一"), .prompt("二", []), .prose("答二")],
            project: "Sololab",
            model: "gpt-5.4",
            modeId: "dangerously-skip-permissions"
        )
        populated.contextUsage = ContextUsage(used: 108_000, size: 200_000)
        populated.usage = [
            TurnUsage(
                completedAt: 1000,
                model: "gpt-5.4",
                input: 12_000,
                cachedRead: 8_000,
                output: 1_500,
                thought: 500,
                total: 13_500,
                cost: UsageCost(amount: 0.05, currency: "USD")
            ),
            TurnUsage(
                completedAt: 1020,
                model: "gpt-5.4",
                input: 20_000,
                cachedRead: 10_000,
                output: 2_500,
                thought: nil,
                total: 22_500,
                cost: UsageCost(amount: 0.07, currency: "USD")
            )
        ]

        let summary = SessionUsageSummary.build(chat: populated)
        #expect(summary.turnCount == 2)
        #expect(summary.hasTokenData == true)
        #expect(summary.contextPercent == 54)
        #expect(summary.totalTokensText == "36K")
        #expect(summary.inputTokensText == "32K")
        #expect(summary.cachedReadTokensText == "18K")
        #expect(summary.outputTokensText == "4K")
        #expect(summary.thoughtTokensText == "500*")
        #expect(summary.costText == "$0.12")
        #expect(summary.isCostEstimated == false)

        let runtimeStatus = SessionRuntimeStatus.resolve(for: populated)
        #expect(runtimeStatus.label == "已就绪")
        #expect(runtimeStatus.isFullAccessMode == true)
    }

    // MARK: - Command Extraction & Strict Single-Conversation Process Attribution

    @Test func commandExtractionUnwrapsShellAndTokenizesDevCommands() {
        let tool = ToolItem(
            id: "exec-1",
            kind: .execute,
            title: "执行命令",
            status: .completed,
            rawInputJSON: #"{"CommandLine":"/bin/zsh -lc \"cd web && NODE_ENV=development pnpm dev\""}"#
        )
        let records = ExecutedCommandRecord.extract(from: [.tool(tool)])
        #expect(records.count == 1)
        #expect(records[0].tokens == ["pnpm", "dev"])
    }

    @Test func processMatcherIsolatesExternalAndOtherChatProcessesAndFoldsSubtrees() {
        let workspace = "/tmp/react-app"
        let uid: uid_t = 501
        let selfPID: pid_t = 100
        let turnStart: TimeInterval = 1_700_000_100

        // 1. Pre-existing external terminal `pnpm dev` (must stay excluded via baseline)
        let externalDev = RawProcessInfo(
            pid: 2001, ppid: 1, pgid: 2001, uid: uid, startTime: turnStart - 60,
            executableName: "pnpm", arguments: ["pnpm", "dev"],
            cwd: workspace, listeningPorts: [5174]
        )
        // 2. Process already owned by another Sololab conversation in the same workspace
        let otherChatDev = RawProcessInfo(
            pid: 2002, ppid: 1, pgid: 2002, uid: uid, startTime: turnStart + 2,
            executableName: "pnpm", arguments: ["pnpm", "dev"],
            cwd: workspace, listeningPorts: [3000]
        )
        // 3. ACP adapter binary itself (must always be excluded)
        let acpProcess = RawProcessInfo(
            pid: 2003, ppid: selfPID, pgid: 2003, uid: uid, startTime: turnStart,
            executableName: "node", arguments: ["node", "/opt/homebrew/bin/codex-acp"],
            cwd: workspace, listeningPorts: []
        )
        // 4. Current conversation's `pnpm dev` -> `sh -c vite` -> `node .../vite` (:5173)
        let chatPnpm = RawProcessInfo(
            pid: 3001, ppid: 1, pgid: 3001, uid: uid, startTime: turnStart + 1,
            executableName: "pnpm", arguments: ["pnpm", "dev"],
            cwd: workspace, listeningPorts: []
        )
        let chatSh = RawProcessInfo(
            pid: 3002, ppid: 3001, pgid: 3001, uid: uid, startTime: turnStart + 1.1,
            executableName: "sh", arguments: ["sh", "-c", "vite --port 5173"],
            cwd: workspace, listeningPorts: []
        )
        let chatVite = RawProcessInfo(
            pid: 3003, ppid: 3002, pgid: 3001, uid: uid, startTime: turnStart + 1.2,
            executableName: "node", arguments: ["node", "/tmp/react-app/node_modules/.bin/vite", "--port", "5173"],
            cwd: workspace, listeningPorts: [5173]
        )

        let snapshot = [externalDev, otherChatDev, acpProcess, chatPnpm, chatSh, chatVite]
        let commands = [
            ExecutedCommandRecord(toolCallId: "t1", rawCommand: "pnpm dev", tokens: ["pnpm", "dev"], isRunning: false)
        ]

        let discovered = SessionProcessMatcher.discoverNewlyOwnedProcesses(
            in: snapshot,
            workspaceDirectory: workspace,
            baseline: [externalDev.identity],
            alreadyOwnedByChat: [],
            ownedByOtherChats: [otherChatDev.identity],
            commands: commands,
            turnStartedAt: turnStart,
            selfPID: selfPID,
            currentUID: uid
        )

        let discoveredPIDs = Set(discovered.map(\.pid))
        #expect(discoveredPIDs == [3001, 3002, 3003])

        let folded = SessionProcessMatcher.foldSubtrees(
            matched: discovered,
            allSnapshot: snapshot,
            stopStates: [:],
            selfPID: selfPID,
            currentUID: uid
        )
        #expect(folded.count == 1)
        #expect(folded[0].rootIdentity == chatPnpm.identity)
        #expect(folded[0].displayCommand == "pnpm dev")
        #expect(folded[0].childSummary == "vite")
        #expect(folded[0].listeningPorts == [5173])
        #expect(folded[0].memberIdentities.count == 3)
        #expect(folded[0].childCount == 2)
    }

    @Test func restartFallbackRejectsExternalProcessesOutsideWindowOrWithoutCommandMatch() {
        let workspace = "/tmp/react-app"
        let uid: uid_t = 501
        let selfPID: pid_t = 100
        let windowStart: TimeInterval = 1_700_000_200
        let windowEnd: TimeInterval = 1_700_000_260

        let tooEarly = RawProcessInfo(
            pid: 4001, ppid: 1, pgid: 4001, uid: uid, startTime: windowStart - 120,
            executableName: "pnpm", arguments: ["pnpm", "dev"],
            cwd: workspace, listeningPorts: [5173]
        )
        let unrelatedCommand = RawProcessInfo(
            pid: 4002, ppid: 1, pgid: 4002, uid: uid, startTime: windowStart + 10,
            executableName: "python3", arguments: ["python3", "-m", "http.server", "8080"],
            cwd: workspace, listeningPorts: [8080]
        )
        let matchingVite = RawProcessInfo(
            pid: 4003, ppid: 1, pgid: 4003, uid: uid, startTime: windowStart + 12,
            executableName: "node", arguments: ["node", "/tmp/react-app/node_modules/.bin/vite"],
            cwd: workspace, listeningPorts: [5173]
        )

        let commands = [
            ExecutedCommandRecord(toolCallId: "t1", rawCommand: "pnpm dev", tokens: ["pnpm", "dev"], isRunning: false)
        ]

        let recovered = SessionProcessMatcher.fallbackMatchAfterRestart(
            in: [tooEarly, unrelatedCommand, matchingVite],
            workspaceDirectory: workspace,
            commands: commands,
            conversationWindowStart: windowStart,
            conversationWindowEnd: windowEnd,
            ownedByOtherChats: [],
            selfPID: selfPID,
            currentUID: uid
        )

        #expect(recovered.map(\.pid) == [4003])
    }

    // MARK: - Live Process Monitor & Force-Kill Verification

    @Test func liveMonitorDiscoversAndForceStopsStubbornSubprocess() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sololab-proc-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let monitor = SessionProcessMonitor()
        let chatID = UUID()
        await monitor.recordTurnBaseline(for: chatID, workspaceDirectory: tempDir.path)

        // Spawn a detached subprocess that intentionally ignores SIGTERM to prove SIGKILL escalation works.
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "trap '' TERM; exec /bin/sleep 30"]
        child.currentDirectoryURL = tempDir
        try child.run()
        let pid = child.processIdentifier
        defer {
            if Darwin.kill(pid, 0) == 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }

        // Wait briefly for `exec /bin/sleep 30` to replace `/bin/sh`.
        try await Task.sleep(for: .milliseconds(150))

        let commands = [
            ExecutedCommandRecord(toolCallId: "sleep-1", rawCommand: "sleep 30", tokens: ["sleep", "30"], isRunning: false)
        ]
        let found = await monitor.activeProcesses(
            for: chatID,
            workspaceDirectory: tempDir.path,
            commands: commands,
            conversationWindowStart: nil,
            conversationWindowEnd: nil,
            stopStates: [:]
        )

        let target = try #require(found.first { $0.memberIdentities.contains { $0.pid == pid } })
        let stopResult = await monitor.stopProcess(target, chatID: chatID, forceImmediately: false)
        #expect(stopResult == .stopped)

        // Reap our own child process handle and confirm the PID is completely gone.
        child.waitUntilExit()
        #expect(child.isRunning == false)

        let afterStop = await monitor.activeProcesses(
            for: chatID,
            workspaceDirectory: tempDir.path,
            commands: commands,
            conversationWindowStart: nil,
            conversationWindowEnd: nil,
            stopStates: [:]
        )
        #expect(afterStop.isEmpty)
    }
}
