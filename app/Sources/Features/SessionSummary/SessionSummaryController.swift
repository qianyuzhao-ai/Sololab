import Foundation
import Observation
import SololabCore

@Observable @MainActor final class SessionSummaryController {
    var isPresented = false
    private(set) var isRefreshing = false
    private(set) var gitState: GitWorkspaceState = .noWorkspace
    private(set) var activeProcesses: [ManagedBackgroundProcess] = []
    private(set) var activeProcessCountsByChat: [UUID: Int] = [:]
    weak var engine: RustCoreEngineClient?

    private let monitor = SessionProcessMonitor()
    private var stopStatesByProcessID: [String: ProcessStopState] = [:]
    private var pollTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var postTurnProbeTasks: [UUID: Task<Void, Never>] = [:]
    private var activeChatID: UUID?

    func activeProcessCount(for chatID: UUID) -> Int {
        activeProcessCountsByChat[chatID] ?? 0
    }

    func handleTurnWillStart(for chat: Conversation, workspacePath: String?) {
        let chatID = chat.id
        Task { [monitor] in
            await monitor.recordTurnBaseline(for: chatID, workspaceDirectory: workspacePath)
        }
    }

    func handleTurnCompleted(for chat: Conversation, workspacePath: String?, isCurrentChat: Bool) {
        let commands = ExecutedCommandRecord.extract(from: chat.blocks)
        guard !commands.isEmpty else { return }

        let chatID = chat.id
        postTurnProbeTasks[chatID]?.cancel()
        postTurnProbeTasks[chatID] = Task { [weak self, weak chat] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, let chat, !Task.isCancelled else { return }
            await self.refreshProcessesOnly(
                for: chat,
                workspacePath: workspacePath,
                updateVisibleList: isCurrentChat && self.isPresented
            )
            self.postTurnProbeTasks[chatID] = nil
        }
    }

    func handleChatSelected(_ chat: Conversation, workspacePath: String?) {
        activeChatID = chat.id
        if !SessionSummaryAvailability.canOpen(for: chat) {
            setPresented(false, chat: chat, workspacePath: workspacePath)
            gitState = .noWorkspace
            activeProcesses = []
            return
        }

        if isPresented {
            startLiveSession(for: chat, workspacePath: workspacePath)
        } else {
            let commands = ExecutedCommandRecord.extract(from: chat.blocks)
            if !commands.isEmpty || activeProcessCount(for: chat.id) > 0 {
                Task { [weak self, weak chat] in
                    guard let self, let chat else { return }
                    await self.refreshProcessesOnly(
                        for: chat,
                        workspacePath: workspacePath,
                        updateVisibleList: false
                    )
                }
            }
        }
    }

    func setPresented(_ presented: Bool, chat: Conversation, workspacePath: String?) {
        if presented && !SessionSummaryAvailability.canOpen(for: chat) {
            isPresented = false
            stopPolling()
            return
        }
        guard isPresented != presented else {
            if presented && activeChatID != chat.id {
                startLiveSession(for: chat, workspacePath: workspacePath)
            }
            return
        }
        isPresented = presented
        activeChatID = chat.id
        if presented {
            startLiveSession(for: chat, workspacePath: workspacePath)
        } else {
            stopPolling()
        }
    }

    func toggle(for chat: Conversation, workspacePath: String?) {
        setPresented(!isPresented, chat: chat, workspacePath: workspacePath)
    }

    func refreshNow(for chat: Conversation, workspacePath: String?) {
        guard SessionSummaryAvailability.canOpen(for: chat) else { return }
        activeChatID = chat.id
        refreshTask?.cancel()
        refreshTask = Task { [weak self, weak chat] in
            guard let self, let chat else { return }
            await self.performFullRefresh(for: chat, workspacePath: workspacePath)
        }
    }

    func stopProcess(
        _ process: ManagedBackgroundProcess,
        in chat: Conversation,
        workspacePath: String?
    ) {
        if stopStatesByProcessID[process.id] == .stopping {
            Task { [monitor] in
                await monitor.requestImmediateForceKill(processID: process.id)
            }
            return
        }

        stopStatesByProcessID[process.id] = .stopping
        applyStopStatesToVisibleList()

        let chatID = chat.id
        let engineRef = engine
        Task { [weak self, weak chat] in
            guard let self else { return }
            var stoppedByAcp = false
            if let taskID = process.acpTaskID, let chat, let engineRef {
                stoppedByAcp = await engineRef.stopBackgroundTask(taskID, in: chat)
            }
            let result: ProcessStopResult
            if stoppedByAcp && process.rootIdentity.pid <= 0 {
                result = .stopped
            } else {
                let signalOutcome = await self.monitor.stopProcess(
                    process,
                    chatID: chatID,
                    forceImmediately: false
                )
                result = stoppedByAcp ? .stopped : signalOutcome
            }
            switch result {
            case .stopped:
                self.stopStatesByProcessID.removeValue(forKey: process.id)
            case let .failed(reason):
                self.stopStatesByProcessID[process.id] = .failed(reason)
            }
            if let chat {
                await self.refreshProcessesOnly(
                    for: chat,
                    workspacePath: workspacePath,
                    updateVisibleList: self.activeChatID == chatID && self.isPresented
                )
            } else {
                self.applyStopStatesToVisibleList()
            }
        }
    }

    func stopAllProcesses(in chat: Conversation, workspacePath: String?) {
        let targets = activeProcesses
        for target in targets {
            stopProcess(target, in: chat, workspacePath: workspacePath)
        }
    }

    func shutdown() {
        stopPolling()
        for task in postTurnProbeTasks.values {
            task.cancel()
        }
        postTurnProbeTasks.removeAll()
    }

    private func startLiveSession(for chat: Conversation, workspacePath: String?) {
        stopPolling()
        activeChatID = chat.id
        gitState = workspacePath == nil ? .noWorkspace : .loading

        refreshTask = Task { [weak self, weak chat] in
            guard let self, let chat else { return }
            await self.performFullRefresh(for: chat, workspacePath: workspacePath)
        }

        pollTask = Task { [weak self, weak chat] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self, let chat, self.isPresented, self.activeChatID == chat.id else { return }
                await self.refreshProcessesOnly(
                    for: chat,
                    workspacePath: workspacePath,
                    updateVisibleList: true
                )
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
    }

    private func performFullRefresh(for chat: Conversation, workspacePath: String?) async {
        let targetChatID = chat.id
        isRefreshing = true
        defer {
            if activeChatID == targetChatID {
                isRefreshing = false
            }
        }

        let commands = ExecutedCommandRecord.extract(from: chat.blocks)
        let window = conversationTimeWindow(for: chat)
        let currentStopStates = stopStatesByProcessID

        async let inspectedGit = GitWorkspaceInspector.inspect(directory: workspacePath)
        async let scannedProcesses = monitor.activeProcesses(
            for: targetChatID,
            workspaceDirectory: workspacePath,
            commands: commands,
            conversationWindowStart: window.start,
            conversationWindowEnd: window.end,
            stopStates: currentStopStates
        )

        let (resolvedGit, scanned) = await (inspectedGit, scannedProcesses)
        guard !Task.isCancelled else { return }
        let resolvedProcesses = mergeAcpBackgroundTasks(
            into: scanned,
            for: chat,
            workspacePath: workspacePath
        )

        activeProcessCountsByChat[targetChatID] = resolvedProcesses.count
        guard activeChatID == targetChatID else { return }
        gitState = resolvedGit
        activeProcesses = resolvedProcesses
        pruneObsoleteStopStates(aliveIDs: Set(resolvedProcesses.map(\.id)))
    }

    private func refreshProcessesOnly(
        for chat: Conversation,
        workspacePath: String?,
        updateVisibleList: Bool
    ) async {
        let targetChatID = chat.id
        let commands = ExecutedCommandRecord.extract(from: chat.blocks)
        let window = conversationTimeWindow(for: chat)
        let scanned = await monitor.activeProcesses(
            for: targetChatID,
            workspaceDirectory: workspacePath,
            commands: commands,
            conversationWindowStart: window.start,
            conversationWindowEnd: window.end,
            stopStates: stopStatesByProcessID
        )
        guard !Task.isCancelled else { return }
        let resolvedProcesses = mergeAcpBackgroundTasks(
            into: scanned,
            for: chat,
            workspacePath: workspacePath
        )

        activeProcessCountsByChat[targetChatID] = resolvedProcesses.count
        if updateVisibleList && activeChatID == targetChatID {
            activeProcesses = resolvedProcesses
            pruneObsoleteStopStates(aliveIDs: Set(resolvedProcesses.map(\.id)))
        }
    }

    private func mergeAcpBackgroundTasks(
        into scanned: [ManagedBackgroundProcess],
        for chat: Conversation,
        workspacePath: String?
    ) -> [ManagedBackgroundProcess] {
        guard let acpTasks = engine?.activeBackgroundTasks(for: chat), !acpTasks.isEmpty else {
            return scanned
        }
        var merged = scanned
        var matchedTaskIDs = Set<String>()
        for idx in merged.indices {
            if let task = acpTasks.first(where: { candidate in
                guard candidate.canStop else { return false }
                if let pid = candidate.pid, pid > 0 {
                    let targetPID = pid_t(pid)
                    if merged[idx].rootIdentity.pid == targetPID
                        || merged[idx].memberIdentities.contains(where: { $0.pid == targetPID }) {
                        return true
                    }
                }
                let cleanTaskCmd = candidate.command.trimmingCharacters(in: .whitespacesAndNewlines)
                return !cleanTaskCmd.isEmpty && (
                    merged[idx].fullCommandLine.contains(cleanTaskCmd)
                        || cleanTaskCmd.contains(merged[idx].displayCommand)
                )
            }) {
                merged[idx].acpTaskID = task.taskId
                matchedTaskIDs.insert(task.taskId)
            }
        }
        for task in acpTasks where !matchedTaskIDs.contains(task.taskId) {
            let syntheticID = "acp-task:\(task.taskId)"
            let pidVal = task.pid.map { pid_t($0) } ?? 0
            let identity = ProcessIdentity(pid: pidVal, startTimeMillis: 0)
            merged.append(ManagedBackgroundProcess(
                id: syntheticID,
                rootIdentity: identity,
                memberIdentities: pidVal > 0 ? [identity] : [],
                pgid: pidVal,
                displayCommand: task.command,
                childSummary: "ACP 后台终端",
                fullCommandLine: task.command,
                workingDirectory: workspacePath ?? chat.native?.cwd ?? "",
                listeningPorts: [],
                startedAt: Date(timeIntervalSince1970: chat.localCreationTime ?? Date().timeIntervalSince1970),
                childCount: 0,
                stopState: stopStatesByProcessID[syntheticID] ?? .running,
                acpTaskID: task.canStop ? task.taskId : nil
            ))
        }
        return merged
    }

    private func applyStopStatesToVisibleList() {
        activeProcesses = activeProcesses.map { item in
            var copy = item
            copy.stopState = stopStatesByProcessID[item.id] ?? .running
            return copy
        }
    }

    private func pruneObsoleteStopStates(aliveIDs: Set<String>) {
        stopStatesByProcessID = stopStatesByProcessID.filter { id, state in
            aliveIDs.contains(id) || state == .stopping
        }
    }

    private func conversationTimeWindow(for chat: Conversation) -> (start: TimeInterval?, end: TimeInterval?) {
        let usageTimes = chat.usage.map(\.completedAt)
        let candidatesStart = [chat.localCreationTime, usageTimes.min()].compactMap { $0 }
        let start = candidatesStart.min()
        let end: TimeInterval? = chat.running ? nil : (chat.lastReplyAt ?? usageTimes.max())
        return (start, end)
    }
}
