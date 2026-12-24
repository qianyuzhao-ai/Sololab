import SwiftUI

@main struct SololabApp: App {
    private let databaseURL: URL
    private let settings: AppSettings
    private let store: WorkbenchStore
    private let engine: RustCoreEngineClient
    private let notifications: NotificationCoordinator
    private let secretStore: KeychainSecretStore
    private let deepSeekSecretStore: KeychainSecretStore
    private let notchCoordinator: NotchCoordinator
    private let quota: QuotaController
    private let sessionSummary: SessionSummaryController
    private let voiceInput: VoiceInputController
    private let screenshot: ScreenshotController
    @State private var settingsSection = SettingsSection.general

    init() {
        let dbURL = URL.applicationSupportDirectory.appending(path: "Sololab/sololab.db")
        let appSettings = AppSettings()
        let workspace = WorkbenchStore.openWorkspace(
            at: dbURL,
            legacy: UserDefaults(suiteName: "dev.sololab.swift.preview")
        )
        workspace.preferredDefaultAgent = { appSettings.defaultAgent }
        workspace.preferredDefaultModelId = { appSettings.defaultModelId(for: $0) }
        workspace.preferredDefaultThoughtLevel = { appSettings.defaultThoughtLevel(for: $0) }
        workspace.preferredDefaultSpeed = { appSettings.defaultSpeed(for: $0) }
        workspace.preferredDefaultModeId = { appSettings.defaultModeId(for: $0) }
        if workspace.current.native == nil && workspace.current.blocks.isEmpty && workspace.current.agent != appSettings.defaultAgent {
            workspace.selectAgent(appSettings.defaultAgent)
        }
        databaseURL = dbURL
        settings = appSettings
        store = workspace
        let engineClient = RustCoreEngineClient(
            store: workspace,
            endpoints: Dictionary(uniqueKeysWithValues: Agent.allCases.map {
                ($0, appSettings.executableURL(for: $0))
            })
        )
        let notificationCoordinator = NotificationCoordinator(
            store: workspace,
            settings: appSettings
        )
        let keychain = KeychainSecretStore()
        let deepSeekKeychain = KeychainSecretStore(service: KeychainSecretStore.deepSeekService)
        let sharedNotchCoordinator = NotchCoordinator()
        let quotaController = QuotaController(
            store: workspace,
            engine: engineClient,
            notchCoordinator: sharedNotchCoordinator
        )
        let summaryController = SessionSummaryController()
        engineClient.onTurnWillStart = { [weak summaryController, weak workspace] chat in
            guard let workspace else { return }
            summaryController?.handleTurnWillStart(
                for: chat,
                workspacePath: workspace.resolvedWorkspacePath(for: chat)
            )
        }
        engineClient.onReplyCompleted = { [weak notificationCoordinator, weak quotaController, weak summaryController, weak workspace] chat, succeeded in
            notificationCoordinator?.handleReplyCompleted(for: chat, succeeded: succeeded)
            quotaController?.markDirty()
            if let workspace {
                summaryController?.handleTurnCompleted(
                    for: chat,
                    workspacePath: workspace.resolvedWorkspacePath(for: chat),
                    isCurrentChat: workspace.current.id == chat.id
                )
            }
        }
        engineClient.onActionRequired = { [weak notificationCoordinator] chat, decision in
            notificationCoordinator?.handleActionRequired(for: chat, decision: decision)
        }
        engineClient.onDecisionResolved = { [weak notificationCoordinator] chat, token in
            notificationCoordinator?.handleDecisionResolved(for: chat, token: token)
        }
        engine = engineClient
        notifications = notificationCoordinator
        secretStore = keychain
        deepSeekSecretStore = deepSeekKeychain
        notchCoordinator = sharedNotchCoordinator
        quota = quotaController
        sessionSummary = summaryController
        voiceInput = VoiceInputController(
            store: workspace,
            settings: appSettings,
            secretStore: keychain,
            notchCoordinator: sharedNotchCoordinator
        )
        screenshot = ScreenshotController(
            store: workspace,
            settings: appSettings,
            deepSeekSecretStore: deepSeekKeychain,
            notchCoordinator: sharedNotchCoordinator
        )
        // SwiftPM launches a bare executable without the app bundle's activation policy.
        if Bundle.main.bundleIdentifier == nil {
            NSApplication.shared.setActivationPolicy(.regular)
        }
    }

    var body: some Scene {
        Window("SoloLab", id: "workbench") {
            Workbench(
                store: store,
                engine: engine,
                settings: settings,
                notifications: notifications,
                quota: quota,
                sessionSummary: sessionSummary,
                onTriggerScreenshot: {
                    screenshot.triggerCapture(mode: .captureAndAnnotate, fromComposerToolbar: true)
                }
            )
                .modifier(QuotaMenu(controller: quota, selection: $settingsSection))
                .modifier(VoiceInputModifier(controller: voiceInput, selection: $settingsSection))
                .modifier(ScreenshotModifier(controller: screenshot, settings: settings, selection: $settingsSection))
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    sessionSummary.shutdown()
                    screenshot.stop()
                    voiceInput.stop()
                    quota.stop()
                    engine.shutdown()
                }
                .windowFullScreenBehavior(.enabled)
                .windowToolbarFullScreenVisibility(.visible)
        }
        .defaultSize(width: 1180, height: 800)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)

        Settings {
            SettingsView(
                settings: settings,
                store: store,
                engine: engine,
                notifications: notifications,
                secretStore: secretStore,
                deepSeekSecretStore: deepSeekSecretStore,
                databaseURL: databaseURL,
                selection: $settingsSection
            )
                .preferredColorScheme(settings.colorScheme)
        }
        .defaultSize(width: 780, height: 560)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
    }
}
