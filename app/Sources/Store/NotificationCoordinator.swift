import AppKit
import Foundation
import Observation
import SololabCore
@preconcurrency import UserNotifications

enum NotificationAuthorizationState: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case unavailable

    var statusLabel: String {
        switch self {
        case .notDetermined: "待授权"
        case .authorized: "已授权"
        case .denied: "系统已拒绝"
        case .unavailable: "仅打包应用可用"
        }
    }
}

struct NotificationPayload: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case replyCompleted
        case actionRequired
        case test
    }

    let identifier: String
    let title: String
    let subtitle: String
    let body: String
    let chatID: UUID?
    let playSound: Bool
    let kind: Kind
}

@MainActor protocol NotificationDelivering: AnyObject {
    var isSupported: Bool { get }
    var onOpenChat: ((UUID) -> Void)? { get set }
    func authorizationState() async -> NotificationAuthorizationState
    func requestAuthorization() async -> NotificationAuthorizationState
    func deliver(_ payload: NotificationPayload) async -> Bool
    func removeDelivered(identifiers: [String])
    func removeDelivered(forChatID chatID: UUID)
}

@MainActor final class SystemNotificationBackend: NSObject, NotificationDelivering, UNUserNotificationCenterDelegate {
    private nonisolated static let chatIDUserInfoKey = "chatID"
    var onOpenChat: ((UUID) -> Void)?
    var onActivateWindow: (() -> Void)?

    static var isAppBundleEnvironment: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    var isSupported: Bool {
        Self.isAppBundleEnvironment
    }

    private var center: UNUserNotificationCenter? {
        guard isSupported else { return nil }
        return UNUserNotificationCenter.current()
    }

    override init() {
        super.init()
        if let center {
            center.delegate = self
        }
    }

    func authorizationState() async -> NotificationAuthorizationState {
        guard let center else { return .unavailable }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    func requestAuthorization() async -> NotificationAuthorizationState {
        guard let center else { return .unavailable }
        let current = await authorizationState()
        if current == .authorized || current == .denied {
            return current
        }
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            return granted ? .authorized : .denied
        } catch {
            return await authorizationState()
        }
    }

    func deliver(_ payload: NotificationPayload) async -> Bool {
        guard let center else { return false }
        let content = UNMutableNotificationContent()
        content.title = payload.title
        if !payload.subtitle.isEmpty {
            content.subtitle = payload.subtitle
        }
        content.body = payload.body
        if payload.playSound {
            content.sound = .default
        }
        if let chatID = payload.chatID {
            content.threadIdentifier = chatID.uuidString
            content.userInfo = [Self.chatIDUserInfoKey: chatID.uuidString]
        }
        let request = UNNotificationRequest(
            identifier: payload.identifier,
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }

    func removeDelivered(identifiers: [String]) {
        guard let center, !identifiers.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeDelivered(forChatID chatID: UUID) {
        guard isSupported else { return }
        let target = chatID.uuidString
        Task { @MainActor in
            guard let center = self.center else { return }
            let notifications = await center.deliveredNotifications()
            let ids = notifications.compactMap { item -> String? in
                guard item.request.content.userInfo[Self.chatIDUserInfoKey] as? String == target else {
                    return nil
                }
                return item.request.identifier
            }
            guard !ids.isEmpty else { return }
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    private func activateWorkbenchAndOpen(chatID: UUID?) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let onActivateWindow {
            onActivateWindow()
        } else {
            if let mainWindow = NSApplication.shared.windows.first(where: { window in
                !(window is NSPanel)
                    && !(window.identifier?.rawValue.localizedCaseInsensitiveContains("settings") ?? false)
            }) {
                if mainWindow.isMiniaturized {
                    mainWindow.deminiaturize(nil)
                }
                mainWindow.makeKeyAndOrderFront(nil)
            }
        }
        if let chatID {
            onOpenChat?(chatID)
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        notification.request.content.sound != nil ? [.banner, .list, .sound] : [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let chatID = (response.notification.request.content.userInfo[Self.chatIDUserInfoKey] as? String)
            .flatMap(UUID.init(uuidString:))
        await MainActor.run {
            self.activateWorkbenchAndOpen(chatID: chatID)
        }
    }
}

@Observable @MainActor final class NotificationCoordinator {
    private weak var store: WorkbenchStore?
    private let settings: AppSettings
    private let backend: any NotificationDelivering
    private let isWorkbenchVisible: () -> Bool
    private let updateDockBadge: (String?) -> Void

    private(set) var authorizationState: NotificationAuthorizationState = .notDetermined
    private(set) var lastTestResult: String?

    init(
        store: WorkbenchStore,
        settings: AppSettings,
        backend: (any NotificationDelivering)? = nil,
        isWorkbenchVisible: (() -> Bool)? = nil,
        updateDockBadge: ((String?) -> Void)? = nil
    ) {
        self.store = store
        self.settings = settings
        let resolvedBackend = backend ?? SystemNotificationBackend()
        self.backend = resolvedBackend
        self.isWorkbenchVisible = isWorkbenchVisible ?? Self.defaultWorkbenchVisible
        self.updateDockBadge = updateDockBadge ?? Self.defaultUpdateDockBadge

        resolvedBackend.onOpenChat = { [weak store, weak self] chatID in
            store?.revealChat(id: chatID)
            self?.syncDockBadge()
        }

        store.onChatRead = { [weak self] chatID in
            self?.backend.removeDelivered(forChatID: chatID)
            self?.syncDockBadge()
        }
        store.onAttentionStateChanged = { [weak self] in
            self?.syncDockBadge()
        }

        if !resolvedBackend.isSupported {
            authorizationState = .unavailable
        }
        syncDockBadge()
    }

    private static func defaultWorkbenchVisible() -> Bool {
        guard NSApplication.shared.isActive else { return false }
        guard let keyWindow = NSApplication.shared.keyWindow else { return false }
        if keyWindow is NSPanel { return false }
        if keyWindow.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true {
            return false
        }
        return keyWindow.isVisible && !keyWindow.isMiniaturized
    }

    private static func defaultUpdateDockBadge(_ label: String?) {
        guard SystemNotificationBackend.isAppBundleEnvironment else { return }
        NSApplication.shared.dockTile.badgeLabel = label
    }

    func prepare() async {
        await refreshAuthorizationState()
        if settings.notificationsEnabled && authorizationState == .notDetermined {
            authorizationState = await backend.requestAuthorization()
        }
        syncDockBadge()
    }

    func refreshAuthorizationState() async {
        authorizationState = await backend.authorizationState()
    }

    func requestAuthorizationIfNeeded() async {
        authorizationState = await backend.requestAuthorization()
    }

    func isActivelyViewing(_ chat: Conversation) -> Bool {
        guard let store else { return false }
        return store.current.id == chat.id && isWorkbenchVisible()
    }

    func handleReplyCompleted(for chat: Conversation, succeeded: Bool) {
        let activelyViewing = isActivelyViewing(chat)
        if !activelyViewing {
            store?.markChatUnread(chat)
        } else {
            store?.markChatRead(chat)
        }
        syncDockBadge()

        guard settings.notificationsEnabled, settings.notifyOnReplyComplete else { return }
        if settings.notifyOnlyWhenInactive && activelyViewing { return }

        let payload = NotificationPayload(
            identifier: Self.replyIdentifier(chatID: chat.id),
            title: succeeded ? "对话已完成" : "对话已结束",
            subtitle: Self.chatSubtitle(for: chat),
            body: chat.latestReplyPreview ?? (succeeded ? "回复已生成，点击查看详情。" : "本轮执行已结束，点击查看详情。"),
            chatID: chat.id,
            playSound: settings.notificationSoundEnabled,
            kind: .replyCompleted
        )
        Task { await deliverWithAuthorization(payload) }
    }

    func handleActionRequired(for chat: Conversation, decision: PendingDecision) {
        syncDockBadge()

        guard settings.notificationsEnabled, settings.notifyOnActionRequired else { return }
        let activelyViewing = isActivelyViewing(chat)
        if settings.notifyOnlyWhenInactive && activelyViewing { return }

        let title = decision.category == .extensionQuestion ? "需要你回答问题" : "需要你的权限确认"
        let trimmedDetail = decision.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmedDetail.isEmpty ? "请返回 SoloLab 完成操作确认。" : trimmedDetail
        let payload = NotificationPayload(
            identifier: Self.decisionIdentifier(chatID: chat.id, token: decision.token),
            title: title,
            subtitle: Self.chatSubtitle(for: chat),
            body: body,
            chatID: chat.id,
            playSound: settings.notificationSoundEnabled,
            kind: .actionRequired
        )
        Task { await deliverWithAuthorization(payload) }
    }

    func handleDecisionResolved(for chat: Conversation, token: UInt64) {
        backend.removeDelivered(identifiers: [Self.decisionIdentifier(chatID: chat.id, token: token)])
        syncDockBadge()
    }

    func handleChatSelected(_ chat: Conversation) {
        store?.markChatRead(chat)
        backend.removeDelivered(forChatID: chat.id)
        syncDockBadge()
    }

    func handleWorkbenchBecameActive() {
        if let current = store?.current {
            store?.markChatRead(current)
            backend.removeDelivered(forChatID: current.id)
        }
        syncDockBadge()
        Task { await refreshAuthorizationState() }
    }

    @discardableResult
    func sendTestNotification() async -> Bool {
        let payload = NotificationPayload(
            identifier: "sololab.test.\(UUID().uuidString)",
            title: "SoloLab 通知测试",
            subtitle: "桌面通知已就绪",
            body: "当对话完成或需要你的权限确认时，你将在这里收到提醒。",
            chatID: store?.current.id,
            playSound: settings.notificationSoundEnabled,
            kind: .test
        )
        let delivered = await deliverWithAuthorization(payload)
        if delivered {
            lastTestResult = "已发送测试通知"
        } else {
            switch authorizationState {
            case .denied:
                lastTestResult = "系统通知权限已关闭，请在 macOS 系统设置中允许 SoloLab 通知。"
            case .unavailable:
                lastTestResult = "当前通过命令行直接运行，需通过 .app 应用包启动才可发送系统通知。"
            default:
                lastTestResult = "测试通知发送失败，请检查系统通知权限。"
            }
        }
        return delivered
    }

    func openSystemNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func syncDockBadge() {
        let count = store?.attentionCount ?? 0
        updateDockBadge(count > 0 ? "\(count)" : nil)
    }

    @discardableResult
    private func deliverWithAuthorization(_ payload: NotificationPayload) async -> Bool {
        guard backend.isSupported else {
            authorizationState = .unavailable
            return false
        }
        if authorizationState == .notDetermined {
            authorizationState = await backend.requestAuthorization()
        } else {
            authorizationState = await backend.authorizationState()
        }
        guard authorizationState == .authorized else { return false }
        return await backend.deliver(payload)
    }

    private static func chatSubtitle(for chat: Conversation) -> String {
        if let project = chat.project, !project.isEmpty {
            return "\(chat.agent.rawValue) · \(project) · \(chat.title)"
        }
        return "\(chat.agent.rawValue) · \(chat.title)"
    }

    static func replyIdentifier(chatID: UUID) -> String {
        "sololab.reply.\(chatID.uuidString)"
    }

    static func decisionIdentifier(chatID: UUID, token: UInt64) -> String {
        "sololab.decision.\(chatID.uuidString).\(token)"
    }
}
