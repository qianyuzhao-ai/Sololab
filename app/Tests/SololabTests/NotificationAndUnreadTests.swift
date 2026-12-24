import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor private final class MockNotificationBackend: NotificationDelivering {
    var isSupported = true
    var state: NotificationAuthorizationState = .authorized
    var requestResult: NotificationAuthorizationState = .authorized
    var onOpenChat: ((UUID) -> Void)?

    private(set) var requestCount = 0
    private(set) var delivered: [NotificationPayload] = []
    private(set) var removedIdentifiers: [[String]] = []
    private(set) var removedChatIDs: [UUID] = []

    func authorizationState() async -> NotificationAuthorizationState {
        state
    }

    func requestAuthorization() async -> NotificationAuthorizationState {
        requestCount += 1
        state = requestResult
        return state
    }

    func deliver(_ payload: NotificationPayload) async -> Bool {
        guard isSupported, state == .authorized else { return false }
        delivered.append(payload)
        return true
    }

    func removeDelivered(identifiers: [String]) {
        removedIdentifiers.append(identifiers)
    }

    func removeDelivered(forChatID chatID: UUID) {
        removedChatIDs.append(chatID)
    }
}

@MainActor
struct NotificationAndUnreadTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "dev.sololab.tests.notifications.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test func notificationSettingsPersistAcrossInstances() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.notificationsEnabled == true)
        #expect(settings.notifyOnReplyComplete == true)
        #expect(settings.notifyOnActionRequired == true)
        #expect(settings.notifyOnlyWhenInactive == true)
        #expect(settings.notificationSoundEnabled == true)

        settings.notificationsEnabled = false
        settings.notifyOnReplyComplete = false
        settings.notifyOnActionRequired = false
        settings.notifyOnlyWhenInactive = false
        settings.notificationSoundEnabled = false

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.notificationsEnabled == false)
        #expect(reloaded.notifyOnReplyComplete == false)
        #expect(reloaded.notifyOnActionRequired == false)
        #expect(reloaded.notifyOnlyWhenInactive == false)
        #expect(reloaded.notificationSoundEnabled == false)
    }

    @Test func unreadStatePersistsClearsOnSelectionAndExpandsCollapsedProject() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let dbURL = root.appendingPathComponent("workspace.db")
        let db = try WorkspaceDb(path: dbURL.path, legacyProjects: nil, legacySidebar: nil)
        let activeChat = Conversation("当前会话", .agy, [.prose("已读")], project: nil)
        let backgroundChat = Conversation("后台项目会话", .codex, [.prose("刚回复完成")], project: "Alpha")
        let store = WorkbenchStore(
            chats: [activeChat, backgroundChat],
            projects: [WorkspaceProject(name: "Alpha")],
            expandedProjects: [],
            database: db,
            unreadDefaults: defaults
        )
        store.persist(activeChat)
        store.persist(backgroundChat)
        // Persist active selection and collapsed folder state before relaunch.
        store.current = backgroundChat
        store.current = activeChat
        store.toggleProject("Alpha")
        store.toggleProject("Alpha")

        #expect(store.current === activeChat)
        #expect(store.isProjectExpanded("Alpha") == false)
        #expect(store.unreadCount == 0)

        store.markChatUnread(backgroundChat)
        #expect(backgroundChat.hasUnreadReply == true)
        #expect(store.unreadCount == 1)
        #expect(store.attentionCount == 1)

        // Relaunch restores unread state for non-current chats.
        let reloaded = WorkbenchStore.openWorkspace(at: dbURL, legacy: nil, unreadDefaults: defaults)
        let reloadedBg = reloaded.chats.first { $0.id == backgroundChat.id }
        #expect(reloadedBg?.hasUnreadReply == true)
        #expect(reloaded.unreadCount == 1)

        // Revealing the chat expands its collapsed folder, selects it, and marks it read.
        #expect(reloaded.isProjectExpanded("Alpha") == false)
        let revealed = reloaded.revealChat(id: backgroundChat.id)
        #expect(revealed?.id == backgroundChat.id)
        #expect(reloaded.isProjectExpanded("Alpha") == true)
        #expect(reloaded.current.id == backgroundChat.id)
        #expect(reloaded.current.hasUnreadReply == false)
        #expect(reloaded.unreadCount == 0)
    }

    @Test func replyCompletionMarksUnreadDeliversNotificationAndClearsOnFocus() async throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let currentChat = Conversation("前台会话", .agy, project: nil)
        let bgChat = Conversation("后台会话", .codex, [.prompt("帮我总结", []), .prose("这是最终总结回复。")], project: "Repo")
        let store = WorkbenchStore(chats: [currentChat, bgChat], projects: [WorkspaceProject(name: "Repo")], expandedProjects: [])
        let backend = MockNotificationBackend()
        var workbenchVisible = true
        var dockBadge: String?
        let coordinator = NotificationCoordinator(
            store: store,
            settings: settings,
            backend: backend,
            isWorkbenchVisible: { workbenchVisible },
            updateDockBadge: { dockBadge = $0 }
        )

        // 1. Background chat completes while user is on currentChat -> unread + notification + dock badge.
        coordinator.handleReplyCompleted(for: bgChat, succeeded: true)
        try await waitUntil { backend.delivered.count == 1 }
        #expect(bgChat.hasUnreadReply == true)
        #expect(dockBadge == "1")
        #expect(backend.delivered[0].kind == .replyCompleted)
        #expect(backend.delivered[0].title == "对话已完成")
        #expect(backend.delivered[0].subtitle == "Codex · Repo · 后台会话")
        #expect(backend.delivered[0].body == "这是最终总结回复。")
        #expect(backend.delivered[0].playSound == true)

        // 2. Clicking the notification reveals and selects the chat, clearing unread + badge + delivered notifications.
        backend.onOpenChat?(bgChat.id)
        #expect(store.current === bgChat)
        #expect(store.isProjectExpanded("Repo") == true)
        #expect(bgChat.hasUnreadReply == false)
        #expect(dockBadge == nil)
        #expect(backend.removedChatIDs.contains(bgChat.id))

        // 3. Active foreground chat completes -> stays read and suppresses notification by default.
        coordinator.handleReplyCompleted(for: bgChat, succeeded: true)
        try await Task.sleep(for: .milliseconds(30))
        #expect(bgChat.hasUnreadReply == false)
        #expect(backend.delivered.count == 1)

        // 4. Current chat completes while app is in background -> unread + notification, then cleared when active.
        workbenchVisible = false
        coordinator.handleReplyCompleted(for: bgChat, succeeded: true)
        try await waitUntil { backend.delivered.count == 2 }
        #expect(bgChat.hasUnreadReply == true)
        #expect(dockBadge == "1")

        workbenchVisible = true
        coordinator.handleWorkbenchBecameActive()
        #expect(bgChat.hasUnreadReply == false)
        #expect(dockBadge == nil)
    }

    @Test func actionRequiredNotificationHonorsCategorySettingsAndRemoval() async throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let chat = Conversation("重构脚本", .pi, project: "Tooling")
        let store = WorkbenchStore(chats: [chat])
        let backend = MockNotificationBackend()
        var dockBadge: String?
        let coordinator = NotificationCoordinator(
            store: store,
            settings: settings,
            backend: backend,
            isWorkbenchVisible: { false },
            updateDockBadge: { dockBadge = $0 }
        )

        let permission = PendingDecision(
            token: 42,
            category: .permission,
            title: "运行 swift test",
            options: [DecisionChoice(optionId: "allow", label: "允许一次", kind: "allow_once")]
        )
        chat.blocks = [.pendingDecision(permission)]
        coordinator.handleActionRequired(for: chat, decision: permission)
        try await waitUntil { backend.delivered.count == 1 }
        #expect(dockBadge == "1")
        #expect(backend.delivered[0].kind == .actionRequired)
        #expect(backend.delivered[0].title == "需要你的权限确认")
        #expect(backend.delivered[0].body == "运行 swift test")
        #expect(backend.delivered[0].identifier == NotificationCoordinator.decisionIdentifier(chatID: chat.id, token: 42))

        // Resolving decision removes its delivered notification.
        chat.blocks = []
        coordinator.handleDecisionResolved(for: chat, token: 42)
        #expect(backend.removedIdentifiers.last == [NotificationCoordinator.decisionIdentifier(chatID: chat.id, token: 42)])
        #expect(dockBadge == nil)

        // Extension question uses question title and respects sound toggle.
        settings.notificationSoundEnabled = false
        let question = PendingDecision(
            token: 99,
            category: .extensionQuestion,
            title: "是否继续发布到生产环境？",
            options: [DecisionChoice(optionId: "yes", label: "继续", kind: "")]
        )
        coordinator.handleActionRequired(for: chat, decision: question)
        try await waitUntil { backend.delivered.count == 2 }
        #expect(backend.delivered[1].title == "需要你回答问题")
        #expect(backend.delivered[1].playSound == false)

        // Disabling action notifications prevents delivery.
        settings.notifyOnActionRequired = false
        let ignored = PendingDecision(token: 100, category: .permission, title: "删除临时文件", options: [])
        coordinator.handleActionRequired(for: chat, decision: ignored)
        try await Task.sleep(for: .milliseconds(30))
        #expect(backend.delivered.count == 2)
    }

    @Test func testNotificationReportsAuthorizationStates() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let store = WorkbenchStore(chats: [])
        let backend = MockNotificationBackend()
        backend.state = .notDetermined
        backend.requestResult = .authorized
        let coordinator = NotificationCoordinator(
            store: store,
            settings: settings,
            backend: backend,
            isWorkbenchVisible: { true },
            updateDockBadge: { _ in }
        )

        let delivered = await coordinator.sendTestNotification()
        #expect(delivered == true)
        #expect(backend.requestCount == 1)
        #expect(backend.delivered.last?.kind == .test)

        backend.state = .denied
        let deniedResult = await coordinator.sendTestNotification()
        #expect(deniedResult == false)
        #expect(coordinator.authorizationState == .denied)
        #expect(coordinator.lastTestResult?.contains("系统通知权限已关闭") == true)
    }

    @Test func acpEngineFiresActionRequiredAndUnreadReplyEndToEnd() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        set -eu
        receive() { IFS= read -r line; }
        receive
        echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"promptCapabilities":{"embeddedContext":true}}}}'
        receive
        echo '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"notify-e2e-session"}}'
        receive
        echo '{"jsonrpc":"2.0","id":90,"method":"session/request_permission","params":{"sessionId":"notify-e2e-session","toolCall":{"toolCallId":"tc-1","title":"执行校验脚本","kind":"execute"},"options":[{"optionId":"allow","name":"允许一次","kind":"allow_once"},{"optionId":"reject","name":"拒绝","kind":"reject_once"}]}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"notify-e2e-session","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"全部校验通过。"}}}}'
        echo '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}'
        receive || true
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .agy)
        let runningChat = store.current
        let otherChat = Conversation("其他会话", .agy, project: nil)
        store.newUngroupedChat(agent: .agy)
        let anotherChat = store.current
        _ = otherChat

        let backend = MockNotificationBackend()
        let coordinator = NotificationCoordinator(
            store: store,
            settings: settings,
            backend: backend,
            isWorkbenchVisible: { true },
            updateDockBadge: { _ in }
        )
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        engine.onReplyCompleted = { chat, succeeded in
            coordinator.handleReplyCompleted(for: chat, succeeded: succeeded)
        }
        engine.onActionRequired = { chat, decision in
            coordinator.handleActionRequired(for: chat, decision: decision)
        }
        engine.onDecisionResolved = { chat, token in
            coordinator.handleDecisionResolved(for: chat, token: token)
        }

        // Send from runningChat, then switch focus to anotherChat before permission & reply arrive.
        store.current = runningChat
        runningChat.draft = "执行测试"
        engine.send(runningChat)
        store.current = anotherChat

        try await waitUntil { runningChat.waiting && backend.delivered.count == 1 }
        #expect(backend.delivered[0].kind == .actionRequired)
        #expect(backend.delivered[0].title == "需要你的权限确认")

        // Answer permission while keeping focus on anotherChat.
        engine.answer("允许一次", in: runningChat)
        try await waitUntil { !runningChat.running && backend.delivered.count == 2 }
        #expect(runningChat.hasUnreadReply == true)
        #expect(backend.delivered[1].kind == .replyCompleted)
        #expect(backend.delivered[1].body == "全部校验通过。")
        #expect(backend.removedIdentifiers.isEmpty == false)

        // Selecting runningChat clears unread state.
        store.current = runningChat
        #expect(runningChat.hasUnreadReply == false)
    }

    @Test func userStoppedTurnDoesNotMarkUnreadOrSendCompletionNotification() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        set -eu
        receive() { IFS= read -r line; }
        receive
        echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"promptCapabilities":{"embeddedContext":true}}}}'
        receive
        echo '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"stop-notify-session"}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"stop-notify-session","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"正在生成中"}}}}'
        receive
        echo '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"cancelled"}}'
        receive || true
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .agy)
        let chat = store.current
        store.newUngroupedChat(agent: .agy)
        let other = store.current

        let backend = MockNotificationBackend()
        let coordinator = NotificationCoordinator(
            store: store,
            settings: settings,
            backend: backend,
            isWorkbenchVisible: { true },
            updateDockBadge: { _ in }
        )
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        engine.onReplyCompleted = { chat, succeeded in
            coordinator.handleReplyCompleted(for: chat, succeeded: succeeded)
        }

        store.current = chat
        chat.draft = "开始执行"
        engine.send(chat)
        try await waitUntil { chat.blocks.contains(.prose("正在生成中")) }
        store.current = other

        engine.stop(chat)
        try await waitUntil { !chat.running }
        try await Task.sleep(for: .milliseconds(50))

        #expect(chat.hasUnreadReply == false)
        #expect(backend.delivered.isEmpty)
    }

    private func waitUntil(
        timeout: Duration = .seconds(5),
        _ predicate: () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !predicate() {
            if clock.now >= deadline {
                Issue.record("Timed out waiting for condition")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

extension NotificationAndUnreadTests {
    @Test func concurrentPiProjectsRouteIdenticalACPRequestsWithoutCrossing() async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        let store = workspace.store
        let engine = workspace.engine
        let first = workspace.chat
        let secondURL = workspace.root.appendingPathComponent("Second")
        try FileManager.default.createDirectory(at: secondURL, withIntermediateDirectories: true)
        try workspace.write("project-id", "alpha")
        try workspace.write("commands", "project-alpha")
        try workspace.write("Second/project-id", "beta")
        try workspace.write("Second/commands", "project-beta")
        store.addProject(secondURL)
        store.newChat(in: "Second", agent: .pi)
        let second = store.current
        #expect(!engine.browser.supports(.pi))
        let unavailable = await engine.browser.authorize(first)
        #expect(unavailable != nil && !engine.browser.owns(first))
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let backend = MockNotificationBackend()
        let coordinator = NotificationCoordinator(
            store: store, settings: AppSettings(defaults: defaults), backend: backend,
            isWorkbenchVisible: { false }, updateDockBadge: { _ in }
        )
        engine.onReplyCompleted = { coordinator.handleReplyCompleted(for: $0, succeeded: $1) }
        engine.onActionRequired = { coordinator.handleActionRequired(for: $0, decision: $1) }
        engine.onDecisionResolved = { coordinator.handleDecisionResolved(for: $0, token: $1) }

        var seen = Set<UInt64>()
        let rounds = 12
        for round in 1...rounds {
            let cancelFirst = round == rounds
            first.draft = "ask"
            second.draft = "ask"
            engine.send(first)
            engine.send(second)
            try await workspace.wait {
                first.waiting && second.waiting &&
                backend.delivered.filter { $0.kind == .actionRequired }.count == round * 2
            }
            guard case let .pendingDecision(left) = first.blocks.last,
                  case let .pendingDecision(right) = second.blocks.last else {
                Issue.record("Missing simultaneous extension questions")
                return
            }
            #expect(seen.insert(left.token).inserted)
            #expect(seen.insert(right.token).inserted)
            #expect(first.native?.sessionId == "alpha" && second.native?.sessionId == "beta")
            #expect(first.availableCommands.last?.name == "project-alpha")
            #expect(second.availableCommands.last?.name == "project-beta")
            let notices = backend.delivered.filter { $0.kind == .actionRequired }.suffix(2)
            let forLeft = try #require(notices.first { $0.chatID == first.id })
            let forRight = try #require(notices.first { $0.chatID == second.id })
            #expect(forLeft.identifier != forRight.identifier)
            #expect(forLeft.title == "需要你回答问题" && forRight.title == forLeft.title)
            store.toggleProject("Test")
            backend.onOpenChat?(try #require(forLeft.chatID))
            #expect(store.current === first && store.isProjectExpanded("Test"))
            backend.onOpenChat?(try #require(forRight.chatID))
            #expect(store.current === second)
            engine.answer(DecisionReply(token: left.token, optionId: "choice-1"), in: second)
            if cancelFirst {
                engine.stop(first)
                try await workspace.wait { !first.running }
                #expect(second.waiting && !engine.hasWarmLink(for: first))
            }
            engine.answer(DecisionReply(token: right.token, optionId: "choice-2"), in: second)
            try await workspace.wait { !second.running }
            #expect(second.usage.last?.total == 30)
            #expect(backend.removedIdentifiers.contains([forRight.identifier]))
            if !cancelFirst {
                #expect(first.waiting && !backend.removedIdentifiers.contains([forLeft.identifier]))
                engine.answer(DecisionReply(token: left.token, optionId: "choice-0"), in: first)
                try await workspace.wait { !first.running }
                #expect(first.usage.last?.total == 10)
            }
            #expect(backend.removedIdentifiers.contains([forLeft.identifier]))
            try await workspace.wait {
                backend.delivered.filter { $0.kind == .replyCompleted }.count == round * 2 - (cancelFirst ? 1 : 0)
            }
        }
        let leftAnswers = workspace.answers
        let rightAnswers = workspace.answers(in: secondURL)
        #expect(leftAnswers.count == rounds && rightAnswers.count == rounds)
        #expect((leftAnswers + rightAnswers).allSatisfy { $0["id"] as? Int == 7 })
        #expect(leftAnswers.dropLast().allSatisfy { $0["optionId"] as? String == "choice-0" })
        #expect(leftAnswers.last?["outcome"] as? String == "cancelled")
        #expect(rightAnswers.allSatisfy { $0["optionId"] as? String == "choice-2" })
        #expect(first.usage.compactMap(\.total).reduce(0, +) == UInt64((rounds - 1) * 10))
        #expect(second.usage.compactMap(\.total).reduce(0, +) == UInt64(rounds * 30))
        #expect(engine.hasWarmLink(for: second))
        let completed = backend.delivered.filter { $0.kind == .replyCompleted }
        #expect(completed.filter { $0.chatID == first.id }.allSatisfy { $0.body == "answered choice-0" })
        #expect(completed.filter { $0.chatID == second.id }.allSatisfy { $0.body == "answered choice-2" })
        #expect(second.hasUnreadReply)
        store.current = first
        backend.onOpenChat?(try #require(completed.last?.chatID))
        #expect(store.current === second && !second.hasUnreadReply)
    }
}
