import AppKit
import Carbon.HIToolbox
import Foundation
import Observation
import SwiftUI

/// Bridges programmatic text insertion from VoiceInputController directly into the active Composer NSTextView
/// without requiring Accessibility permissions or clobbering the user's clipboard.
@MainActor final class ComposerInsertionCenter {
    static let shared = ComposerInsertionCenter()

    private weak var activeTextView: NSTextView?
    private var activeChatID: UUID?
    private var isProgrammaticInsert = false
    var onUserComposerActivity: (() -> Void)?

    func register(textView: NSTextView, for chatID: UUID) {
        activeTextView = textView
        activeChatID = chatID
    }

    func unregister(textView: NSTextView) {
        if activeTextView === textView {
            activeTextView = nil
            activeChatID = nil
        }
    }

    func notifyUserTyped() {
        guard !isProgrammaticInsert else { return }
        onUserComposerActivity?()
    }

    func notifyUserSent() {
        onUserComposerActivity?()
    }

    @discardableResult
    func insertReference(_ reference: String, into chat: Conversation) -> Bool {
        guard !reference.isEmpty, !chat.isComposerLocked, !(chat.syncing && chat.blocks.isEmpty) else { return false }
        if let view = activeTextView, activeChatID == chat.id, view.isEditable, view.string == chat.draft {
            guard !view.hasMarkedText() else { return false }
            let text = view.string as NSString
            let range = view.selectedRange()
            guard range.location <= text.length, range.length <= text.length - range.location else { return false }
            let prefix = text.substring(to: range.location)
            let suffix = text.substring(from: NSMaxRange(range))
            let leading = prefix.last.map { !$0.isWhitespace } == true ? " " : ""
            let trailing = suffix.first.map { !$0.isWhitespace } == true ? " " : ""
            guard insertText(leading + reference + trailing, into: chat) else { return false }
        } else {
            if chat.draft.last.map({ !$0.isWhitespace }) == true { chat.draft += " " }
            chat.draft += reference
        }
        focus(chat)
        return true
    }

    func focus(_ chat: Conversation) {
        guard let view = activeTextView, activeChatID == chat.id, view.isEditable else { return }
        view.window?.makeFirstResponder(view)
    }

    /// Inserts `text` at the current cursor/selection range in the active chat's Composer editor.
    /// Never overwrites existing draft outside the selection and never clears attachments.
    @discardableResult
    func insertText(_ text: String, into chat: Conversation) -> Bool {
        guard !text.isEmpty else { return false }
        guard !chat.isComposerLocked, !(chat.syncing && chat.blocks.isEmpty) else {
            return false
        }

        if let textView = activeTextView, activeChatID == chat.id, textView.isEditable {
            let currentString = textView.string as NSString
            let rawRange = textView.selectedRange()
            let safeLocation = min(max(0, rawRange.location), currentString.length)
            let safeLength = min(max(0, rawRange.length), currentString.length - safeLocation)
            let clampedRange = NSRange(location: safeLocation, length: safeLength)

            let updated = currentString.replacingCharacters(in: clampedRange, with: text)
            let newCaret = safeLocation + (text as NSString).length

            isProgrammaticInsert = true
            textView.string = updated
            textView.setSelectedRange(NSRange(location: newCaret, length: 0))
            textView.scrollRangeToVisible(NSRange(location: newCaret, length: 0))
            chat.draft = updated
            isProgrammaticInsert = false
            return true
        }

        // Fallback when Editor NSView is not currently mounted (e.g., headless tests):
        // append to draft without overwriting existing content or files.
        isProgrammaticInsert = true
        chat.draft = Self.appendSafely(existing: chat.draft, inserted: text)
        isProgrammaticInsert = false
        return true
    }

    static func appendSafely(existing: String, inserted: String) -> String {
        guard !existing.isEmpty else { return inserted }
        if existing.hasSuffix(" ") || existing.hasSuffix("\n") {
            return existing + inserted
        }
        return existing + inserted
    }
}

@Observable @MainActor final class VoiceInputController {
    static let warningThresholdSeconds = 9 * 60       // 09:00
    static let maxSessionSeconds = 9 * 60 + 50        // 09:50 auto-finalize before 10m server hard cap

    private let store: WorkbenchStore
    private let settings: AppSettings
    private let secretStore: any SecretStore
    private let notchCoordinator: NotchCoordinator
    private let audioEngine: any AudioCaptureService
    private let sessionFactory: @Sendable () -> any GeminiTranscribeSessionProtocol
    private let insertionCenter: ComposerInsertionCenter
    private let pasteboard: NSPasteboard
    private let finalizationTimeout: Duration

    private(set) var phase: VoiceInputPhase = .idle {
        didSet {
            if phase != oldValue {
                transitionDate = .now
                updateNotchSnapshot()
            }
        }
    }
    private(set) var committedText = ""
    private(set) var interimText = ""
    private(set) var finalText = ""
    private(set) var elapsedSeconds = 0
    private(set) var audioLevel: Float = 0
    private(set) var trailingAudioLevel: Float = 0
    private(set) var transitionDate = Date.now

    private var activeSession: (any GeminiTranscribeSessionProtocol)?
    private var preRollBuffer = PreRollRingBuffer()
    private var handshakeCompleted = false
    private var sessionToken = UUID()

    private var elapsedTimerTask: Task<Void, Never>?
    private var finalizeWatchdogTask: Task<Void, Never>?
    private var autoDismissTask: Task<Void, Never>?
    private var trailingLevelTask: Task<Void, Never>?
    private var sessionTask: Task<Void, Never>?

    private var keyMonitor: Any?
    private var openVoiceSettings: (() -> Void)?

    @ObservationIgnored private var panel: NotchWindowPanel?
    @ObservationIgnored private var presentation: NotchPresentation?
    @ObservationIgnored private var hostView: NotchHostingView<VoiceNotchContainerView>?

    private func ensurePanel() -> NotchWindowPanel {
        if let panel { return panel }
        let created = NotchWindowPanel.makeFloatingPanel(allowsKeyFocus: false)
        created.onEscape = { [weak self] in self?.dismiss() }
        panel = created
        return created
    }

    var displayText: String {
        switch phase {
        case .completed, .copied:
            return finalText
        default:
            return VoiceTranscriptPostProcessor.combinedLiveText(committed: committedText, interim: interimText)
        }
    }

    var remainingWarningSeconds: Int? {
        guard phase == .listening, elapsedSeconds >= Self.warningThresholdSeconds else { return nil }
        return max(0, Self.maxSessionSeconds - elapsedSeconds)
    }

    var shortcutDisplayLabel: String {
        settings.shortcuts.binding(for: .toggleVoiceInput).displayString
    }

    init(
        store: WorkbenchStore,
        settings: AppSettings,
        secretStore: any SecretStore = KeychainSecretStore(),
        notchCoordinator: NotchCoordinator = NotchCoordinator(),
        audioEngine: any AudioCaptureService = AudioCaptureEngine(),
        sessionFactory: @escaping @Sendable () -> any GeminiTranscribeSessionProtocol = { GeminiTranscribeClient() },
        insertionCenter: ComposerInsertionCenter = .shared,
        pasteboard: NSPasteboard = .general,
        finalizationTimeout: Duration = .seconds(4)
    ) {
        self.store = store
        self.settings = settings
        self.secretStore = secretStore
        self.notchCoordinator = notchCoordinator
        self.audioEngine = audioEngine
        self.sessionFactory = sessionFactory
        self.insertionCenter = insertionCenter
        self.pasteboard = pasteboard
        self.finalizationTimeout = finalizationTimeout

        notchCoordinator.isVoiceActive = { [weak self] in
            self?.phase.isActive == true
        }
        notchCoordinator.isVoiceRecordingOrFinalizing = { [weak self] in
            self?.phase.isRecordingOrFinalizing == true
        }
        notchCoordinator.dismissVoiceIfStatic = { [weak self] in
            guard let self, self.phase.isActive, !self.phase.isRecordingOrFinalizing else {
                return false
            }
            self.dismiss()
            return true
        }
        insertionCenter.onUserComposerActivity = { [weak self] in
            self?.handleUserComposerActivity()
        }
    }

    // MARK: - Lifecycle & Keyboard Monitor

    func start(openVoiceSettings: @escaping () -> Void) {
        self.openVoiceSettings = openVoiceSettings
        guard keyMonitor == nil else { return }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalKeyDown(event)
        }
    }

    func stop() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        openVoiceSettings = nil
        teardownSessionAndHardware()
        clearPanelImmediately()
        phase = .idle
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        if settings.shortcuts.isRecording {
            return event
        }

        if event.keyCode == UInt16(kVK_Escape), phase.isActive {
            dismiss()
            return nil
        }

        guard settings.voiceInputEnabled, !event.isARepeat else {
            return event
        }

        let binding = settings.shortcuts.binding(for: .toggleVoiceInput)
        guard binding.matches(event: event) else {
            return event
        }

        handleShortcutTrigger()
        return nil
    }

    // MARK: - Public User Actions

    func handleShortcutTrigger() {
        guard settings.voiceInputEnabled else { return }
        switch phase {
        case .idle, .completed, .copied, .error:
            startRecordingSession()
        case .listening:
            finishRecording()
        case .preparing, .finalizing:
            break
        }
    }

    func startRecordingSession() {
        guard settings.voiceInputEnabled else { return }
        teardownSessionAndHardware()

        let token = UUID()
        sessionToken = token
        committedText = ""
        interimText = ""
        finalText = ""
        elapsedSeconds = 0
        audioLevel = 0
        trailingAudioLevel = 0
        handshakeCompleted = false
        preRollBuffer.clear()

        notchCoordinator.prepareForVoicePresentation()
        presentNotchIfNeeded()
        phase = .preparing
        announceAccessibility("语音输入已准备")

        sessionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runWarmupAndConnect(token: token)
        }
    }

    func finishRecording() {
        guard phase == .listening else { return }
        let token = sessionToken

        elapsedTimerTask?.cancel()
        elapsedTimerTask = nil
        audioLevel = 0
        trailingAudioLevel = 0

        let trailingPCM = audioEngine.stop()
        phase = .finalizing

        let session = activeSession
        Task { [weak self] in
            if let trailingPCM, !trailingPCM.isEmpty {
                try? await session?.sendAudio(trailingPCM)
            }
            try? await session?.sendAudioStreamEnd()
            await MainActor.run { [weak self] in
                guard let self, self.sessionToken == token, self.phase == .finalizing else { return }
                self.startFinalizationWatchdog(token: token)
            }
        }
    }

    func copyTranscript() {
        let text = phase == .completed || phase == .copied ? finalText : VoiceTranscriptPostProcessor.normalizeFinalText(displayText)
        guard !text.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        finalText = text
        phase = .copied
        announceAccessibility("已复制到剪贴板")
        scheduleAutoDismissIfConfigured()
    }

    func insertPartialTextAndComplete() {
        let normalized = VoiceTranscriptPostProcessor.normalizeFinalText(displayText)
        guard !normalized.isEmpty else {
            dismiss()
            return
        }
        deliverFinalText(normalized)
    }

    func openVoiceSettingsPanel() {
        dismiss()
        NSApp.activate()
        openVoiceSettings?()
    }

    func openSystemMicrophoneSettings() {
        VoiceSettings.openSystemMicrophoneSettings()
    }

    func handleUserComposerActivity() {
        if phase == .completed || phase == .copied {
            dismiss()
        }
    }

    func dismiss() {
        teardownSessionAndHardware()
        phase = .idle
        dismissNotchAnimated()
    }

    // MARK: - Internal Session Orchestration

    private func runWarmupAndConnect(token: UUID) async {
        // 1. Verify API key from Keychain (strictly isolated from CLI credentials).
        let apiKey: String?
        do {
            apiKey = try secretStore.loadSecret(account: KeychainSecretStore.geminiAPIKeyAccount)
        } catch {
            guard sessionToken == token else { return }
            phase = .error(.connectionFailed(error.localizedDescription))
            return
        }

        guard let apiKey, !apiKey.isEmpty else {
            guard sessionToken == token else { return }
            phase = .error(.missingAPIKey)
            return
        }

        // 2. Verify or request macOS microphone permission.
        switch audioEngine.permissionState() {
        case .denied:
            guard sessionToken == token else { return }
            phase = .error(.microphoneDenied)
            return
        case .notDetermined:
            let granted = await audioEngine.requestPermission()
            guard sessionToken == token else { return }
            if !granted {
                phase = .error(.microphoneDenied)
                return
            }
        case .authorized:
            break
        }

        // 3. Build transcription config.
        let activeProject = store.current.project
        let vocab = settings.resolvedVoiceVocabulary(
            workspaceProject: activeProject,
            agents: AgentPicker.orderedAgents
        )
        let config = VoiceTranscribeConfig(
            apiKey: apiKey,
            mode: settings.voiceTranscriptionMode,
            languageCodes: settings.resolvedVoiceLanguageCodes,
            customVocabulary: vocab
        )

        let session = sessionFactory()
        activeSession = session

        // 4. Start microphone capture immediately with 500ms pre-roll buffer so opening words aren't clipped.
        let deviceUID = settings.voiceMicrophoneUID.isEmpty ? nil : settings.voiceMicrophoneUID
        do {
            try audioEngine.start(
                deviceUID: deviceUID,
                onPCMChunk: { [weak self] chunk in
                    Task { @MainActor [weak self] in
                        self?.handleCapturedPCM(chunk, token: token)
                    }
                },
                onLevel: { [weak self] level in
                    Task { @MainActor [weak self] in
                        self?.handleAudioLevel(level, token: token)
                    }
                },
                onError: { [weak self] reason in
                    Task { @MainActor [weak self] in
                        self?.handleRuntimeFailure(reason: reason, isAudioError: true, token: token)
                    }
                }
            )
        } catch {
            guard sessionToken == token else { return }
            session.close()
            activeSession = nil
            phase = .error(.microphoneUnavailable(error.localizedDescription))
            return
        }

        // 5. Establish WebSocket + send setup handshake.
        do {
            try await session.connect(
                config: config,
                onEvent: { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handleServerEvent(event, token: token)
                    }
                },
                onDisconnect: { [weak self] reason in
                    Task { @MainActor [weak self] in
                        self?.handleServerDisconnect(reason: reason, token: token)
                    }
                }
            )
        } catch {
            guard sessionToken == token else { return }
            _ = audioEngine.stop()
            session.close()
            activeSession = nil
            phase = .error(.connectionFailed(error.localizedDescription))
            return
        }

        guard sessionToken == token, phase == .preparing else {
            _ = audioEngine.stop()
            session.close()
            return
        }

        // 6. Flush pre-roll PCM audio and enter listening state.
        handshakeCompleted = true
        let preRollChunks = preRollBuffer.drain()
        for chunk in preRollChunks {
            try? await session.sendAudio(chunk)
        }

        guard sessionToken == token else { return }
        phase = .listening
        playSoundFeedback(started: true)
        announceAccessibility("正在聆听")
        startElapsedTimer(token: token)
    }

    private func handleCapturedPCM(_ chunk: Data, token: UUID) {
        guard sessionToken == token else { return }
        if !handshakeCompleted {
            preRollBuffer.append(chunk)
            return
        }
        guard phase == .listening, let session = activeSession else { return }
        Task {
            try? await session.sendAudio(chunk)
        }
    }

    private func handleAudioLevel(_ level: Float, token: UUID) {
        guard sessionToken == token, phase == .listening else { return }
        audioLevel = level
        trailingLevelTask?.cancel()
        trailingLevelTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, self.sessionToken == token, self.phase == .listening else { return }
            self.trailingAudioLevel = level
        }
    }

    private func handleServerEvent(_ event: GeminiTranscribeEvent, token: UUID) {
        guard sessionToken == token else { return }
        switch event {
        case .setupComplete:
            break
        case .interim(let text):
            interimText = text
        case .final(let text, _):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                committedText = VoiceTranscriptPostProcessor.combinedLiveText(
                    committed: committedText,
                    interim: trimmed
                )
            }
            interimText = ""
            if phase == .finalizing {
                completeFinalization(token: token)
            }
        case .turnComplete:
            if phase == .finalizing {
                completeFinalization(token: token)
            }
        case .serverError(let message):
            handleRuntimeFailure(reason: message, isAudioError: false, token: token)
        }
    }

    private func handleServerDisconnect(reason: String?, token: UUID) {
        guard sessionToken == token else { return }
        if phase == .finalizing {
            completeFinalization(token: token)
            return
        }
        if phase == .listening || phase == .preparing {
            handleRuntimeFailure(reason: reason ?? "网络连接已断开", isAudioError: false, token: token)
        }
    }

    private func handleRuntimeFailure(reason: String, isAudioError: Bool, token: UUID) {
        guard sessionToken == token, phase.isRecordingOrFinalizing else { return }
        teardownSessionAndHardware()
        let partial = VoiceTranscriptPostProcessor.normalizeFinalText(
            VoiceTranscriptPostProcessor.combinedLiveText(committed: committedText, interim: interimText)
        )
        if !partial.isEmpty {
            committedText = partial
            interimText = ""
            phase = .error(.disconnectedWithPartial(reason))
        } else if isAudioError {
            phase = .error(.microphoneUnavailable(reason))
        } else {
            phase = .error(.connectionFailed(reason))
        }
    }

    private func startElapsedTimer(token: UUID) {
        elapsedTimerTask?.cancel()
        elapsedTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.sessionToken == token, self.phase == .listening else {
                    return
                }
                self.elapsedSeconds += 1
                if self.elapsedSeconds >= Self.maxSessionSeconds {
                    self.finishRecording()
                    return
                }
            }
        }
    }

    private func startFinalizationWatchdog(token: UUID) {
        finalizeWatchdogTask?.cancel()
        finalizeWatchdogTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.finalizationTimeout)
            guard !Task.isCancelled, self.sessionToken == token, self.phase == .finalizing else { return }
            self.completeFinalization(token: token)
        }
    }

    private func completeFinalization(token: UUID) {
        guard sessionToken == token, phase == .finalizing else { return }
        finalizeWatchdogTask?.cancel()
        finalizeWatchdogTask = nil
        activeSession?.close()
        activeSession = nil

        let merged = VoiceTranscriptPostProcessor.combinedLiveText(committed: committedText, interim: interimText)
        let normalized = VoiceTranscriptPostProcessor.normalizeFinalText(merged)
        guard !normalized.isEmpty else {
            phase = .error(.emptyTranscript)
            return
        }
        deliverFinalText(normalized)
    }

    private func deliverFinalText(_ normalized: String) {
        finalText = normalized
        committedText = normalized
        interimText = ""

        let inserted = insertionCenter.insertText(normalized, into: store.current)
        if inserted {
            store.persist(store.current)
            phase = .completed
            playSoundFeedback(started: false)
            announceAccessibility("已填入输入框，共 \(normalized.count) 字")
        } else {
            pasteboard.clearContents()
            pasteboard.setString(normalized, forType: .string)
            phase = .copied
            playSoundFeedback(started: false)
            announceAccessibility("当前输入框不可编辑，已复制到剪贴板")
        }
        scheduleAutoDismissIfConfigured()
    }

    private func scheduleAutoDismissIfConfigured() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        guard let delay = settings.voiceAutoDismissDelay.seconds else { return }
        let token = sessionToken
        autoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.sessionToken == token else { return }
            if self.phase == .completed || self.phase == .copied {
                self.dismiss()
            }
        }
    }

    private func teardownSessionAndHardware() {
        sessionToken = UUID()
        sessionTask?.cancel()
        sessionTask = nil
        elapsedTimerTask?.cancel()
        elapsedTimerTask = nil
        finalizeWatchdogTask?.cancel()
        finalizeWatchdogTask = nil
        autoDismissTask?.cancel()
        autoDismissTask = nil
        trailingLevelTask?.cancel()
        trailingLevelTask = nil
        _ = audioEngine.stop()
        activeSession?.close()
        activeSession = nil
        preRollBuffer.clear()
        handshakeCompleted = false
        audioLevel = 0
        trailingAudioLevel = 0
    }

    // MARK: - Notch Panel Presentation

    private func presentNotchIfNeeded() {
        guard NSApp != nil else { return }
        guard presentation == nil else {
            updateNotchSnapshot()
            return
        }
        guard let screen = NotchScreenGeometry.targetScreenForActiveWindow() else { return }
        let isNotched = NotchScreenGeometry.detectNotchedScreens().contains { $0.screen == screen }
        let housing = NotchScreenGeometry.housingSize(for: screen)
        let topClearance: CGFloat = isNotched ? max(housing.height + DS.Space.xs, DS.Space.xxl) : DS.Space.lg
        let contentHeight: CGFloat = 148
        let targetHeight = min(DS.Size.voiceNotchMaxHeight, max(DS.Size.voiceNotchMinHeight, topClearance + contentHeight))
        let panelSize = CGSize(width: DS.Size.voiceNotchWidth, height: targetHeight)

        let state = NotchPresentation()
        presentation = state
        let activePanel = ensurePanel()
        activePanel.ignoresMouseEvents = false

        let container = VoiceNotchContainerView(
            controller: self,
            presentation: state,
            housing: housing,
            panelSize: panelSize,
            topClearance: topClearance
        )
        let host = NotchHostingView(rootView: container)
        host.sizingOptions = []
        host.safeAreaRegions = []
        hostView = host

        let frameWidth = panelSize.width + DS.Radius.lg * 2
        let frameHeight = panelSize.height
        activePanel.setFrame(
            CGRect(
                x: screen.frame.midX - frameWidth / 2,
                y: screen.frame.maxY - frameHeight,
                width: frameWidth,
                height: frameHeight
            ),
            display: false
        )
        activePanel.contentView = host
        activePanel.orderFrontRegardless()
    }

    private func updateNotchSnapshot() {
        // VoiceNotchContainerView observes this @Observable controller directly.
    }

    private func dismissNotchAnimated() {
        guard let state = presentation else { return }
        presentation = nil
        state.didExpand = false
        panel?.ignoresMouseEvents = true
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced)) {
            state.visible = false
        } completion: { [weak self] in
            if self?.presentation == nil {
                self?.clearPanelImmediately()
            }
        }
    }

    private func clearPanelImmediately() {
        presentation = nil
        hostView = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private func playSoundFeedback(started: Bool) {
        guard settings.voiceSoundFeedbackEnabled else { return }
        let name = NSSound.Name(started ? "Tink" : "Pop")
        NSSound(named: name)?.play()
    }

    private func announceAccessibility(_ message: String) {
        guard let app = NSApp else { return }
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }
}

private struct VoiceNotchContainerView: View {
    let controller: VoiceInputController
    let presentation: NotchPresentation
    let housing: CGSize
    let panelSize: CGSize
    let topClearance: CGFloat

    var body: some View {
        VoiceNotchView(
            presentation: presentation,
            housing: housing,
            panelSize: panelSize,
            topClearance: topClearance,
            snapshot: VoiceNotchModelSnapshot(
                phase: controller.phase,
                displayText: controller.displayText,
                elapsedSeconds: controller.elapsedSeconds,
                remainingWarningSeconds: controller.remainingWarningSeconds,
                audioLevel: controller.audioLevel,
                trailingAudioLevel: controller.trailingAudioLevel,
                transitionDate: controller.transitionDate,
                shortcutLabel: controller.shortcutDisplayLabel
            ),
            actions: VoiceNotchActions(
                onStopRecording: { controller.finishRecording() },
                onCopyTranscript: { controller.copyTranscript() },
                onInsertPartial: { controller.insertPartialTextAndComplete() },
                onRetry: { controller.startRecordingSession() },
                onOpenVoiceSettings: { controller.openVoiceSettingsPanel() },
                onOpenMicrophoneSettings: { controller.openSystemMicrophoneSettings() },
                onDismiss: { controller.dismiss() }
            )
        )
    }
}

struct VoiceInputModifier: ViewModifier {
    let controller: VoiceInputController
    @Binding var selection: SettingsSection
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.onAppear {
            controller.start { [openSettings, $selection] in
                $selection.wrappedValue = .voice
                openSettings()
            }
        }
    }
}
