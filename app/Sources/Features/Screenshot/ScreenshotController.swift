import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Observation
import SwiftUI

/// Lightweight Carbon global hotkey manager (requires no Accessibility permissions).
@MainActor final class ScreenshotGlobalHotKeyManager {
    private static let signature: OSType = 0x534C5343 // 'SLSC'
    private static weak var sharedInstance: ScreenshotGlobalHotKeyManager?

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]

    init() {
        Self.sharedInstance = self
    }

    func register(bindings: [(id: UInt32, binding: ShortcutBinding, handler: () -> Void)]) {
        unregisterAll()
        guard !bindings.isEmpty else { return }

        if eventHandlerRef == nil {
            var eventType = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            let callback: EventHandlerUPP = { _, eventRef, _ in
                guard let eventRef else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr, hotKeyID.signature == ScreenshotGlobalHotKeyManager.signature else {
                    return noErr
                }
                let triggeredID = hotKeyID.id
                Task { @MainActor in
                    ScreenshotGlobalHotKeyManager.sharedInstance?.dispatch(id: triggeredID)
                }
                return noErr
            }
            InstallEventHandler(
                GetApplicationEventTarget(),
                callback,
                1,
                &eventType,
                nil,
                &eventHandlerRef
            )
        }

        for entry in bindings {
            let carbonMods = carbonModifiers(from: entry.binding.modifiers)
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: entry.id)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(entry.binding.keyCode),
                carbonMods,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs[entry.id] = ref
                handlers[entry.id] = entry.handler
            }
        }
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        handlers.removeAll()
    }

    private func dispatch(id: UInt32) {
        handlers[id]?()
    }

    private func carbonModifiers(from modifiers: ShortcutModifiers) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }
}

@Observable @MainActor final class ScreenshotController {
    private let store: WorkbenchStore
    private let settings: AppSettings
    private let deepSeekSecretStore: any SecretStore
    private let notchCoordinator: NotchCoordinator
    private let captureService: any ScreenCaptureProviding
    private let translateService: any DeepSeekTranslateService
    private let insertionCenter: ComposerInsertionCenter

    private(set) var phase: ScreenshotPhase = .idle
    private(set) var triggerMode: ScreenshotTriggerMode = .captureAndAnnotate
    private(set) var capturedFrames: [CapturedDisplayFrame] = []
    private(set) var activeDisplayID: CGDirectDisplayID?
    private(set) var selectionRect: CGRect?

    let annotationDocument = AnnotationDocument()
    var activeTool: AnnotationTool?
    var activeColor: AnnotationPaletteColor = .red
    var activeWeight: AnnotationStrokeWeight = .medium
    var highlightFillEnabled = false
    var textPillBackgroundEnabled = true
    var redactionStyle: ScreenshotRedactionStyle
    var redactionGeometry: RedactionGeometryMode = .rectangle
    var activeTextDraft: ActiveTextDraft?

    private(set) var translationState: ScreenshotTranslationState = .idle
    private(set) var translationLanguage: ScreenshotTranslationLanguage
    private(set) var translationDisplayMode: ScreenshotTranslationDisplayMode
    private(set) var quickTranslatePinned = false
    private(set) var overlayStatusBanner: String?

    private var hoverDisplayID: CGDirectDisplayID?
    private var hoverLocalPoint: CGPoint?

    /// Cached crop for standalone `⇧⌥A` quick-translate mode (overlay already dismissed).
    private var quickTranslateRawCrop: CGImage?
    private var quickTranslateLogicalSize: CGSize = .zero

    private var translationTask: Task<Void, Never>?
    private var bannerResetTask: Task<Void, Never>?
    private var localKeyMonitor: Any?
    private let globalHotKeyManager = ScreenshotGlobalHotKeyManager()
    private var openScreenshotSettings: (() -> Void)?
    private var didHideMainWindowForCapture = false
    private weak var hiddenMainWindow: NSWindow?

    @ObservationIgnored private var overlayPanels: [CGDirectDisplayID: ScreenshotOverlayWindowPanel] = [:]
    @ObservationIgnored private var floatingPanel: ScreenshotFloatingPanel?

    var isTranslationEnabled: Bool {
        settings.screenshotTranslationEnabled
    }

    var canAttachToCurrentConversation: Bool {
        store.current.canAttachFiles
    }

    var canInsertTextIntoCurrentConversation: Bool {
        !store.current.isComposerLocked && !(store.current.syncing && store.current.blocks.isEmpty)
    }

    init(
        store: WorkbenchStore,
        settings: AppSettings,
        deepSeekSecretStore: any SecretStore = KeychainSecretStore(service: KeychainSecretStore.deepSeekService),
        notchCoordinator: NotchCoordinator = NotchCoordinator(),
        captureService: any ScreenCaptureProviding = ScreenCaptureService(),
        translateService: any DeepSeekTranslateService = DeepSeekTranslateClient(),
        insertionCenter: ComposerInsertionCenter = .shared
    ) {
        self.store = store
        self.settings = settings
        self.deepSeekSecretStore = deepSeekSecretStore
        self.notchCoordinator = notchCoordinator
        self.captureService = captureService
        self.translateService = translateService
        self.insertionCenter = insertionCenter
        self.redactionStyle = settings.screenshotRedactionStyle
        self.translationLanguage = settings.screenshotTargetLanguage
        self.translationDisplayMode = settings.screenshotTranslationDisplayMode

        notchCoordinator.isScreenshotActive = { [weak self] in
            self?.phase.isOverlayActive == true
        }
    }

    // MARK: - Lifecycle & Hotkeys

    func start(openScreenshotSettings: @escaping () -> Void) {
        self.openScreenshotSettings = openScreenshotSettings
        let protectedFiles = Set(store.chats.flatMap(\.files).map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        ScreenshotCacheStore.pruneExpiredCache(protectedPaths: protectedFiles)

        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.handleLocalKeyDown(event)
            }
        }
        syncGlobalHotKeys()
    }

    func stop() {
        cancel()
        globalHotKeyManager.unregisterAll()
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    func syncGlobalHotKeys() {
        guard settings.screenshotGlobalHotkeysEnabled else {
            globalHotKeyManager.unregisterAll()
            return
        }
        var bindings: [(id: UInt32, binding: ShortcutBinding, handler: () -> Void)] = [
            (
                id: 1,
                binding: settings.shortcuts.binding(for: .captureScreenshot),
                handler: { [weak self] in
                    self?.triggerCapture(mode: .captureAndAnnotate, fromComposerToolbar: false)
                }
            )
        ]
        if settings.screenshotTranslationEnabled {
            bindings.append((
                id: 2,
                binding: settings.shortcuts.binding(for: .translateScreenshot),
                handler: { [weak self] in
                    self?.triggerCapture(mode: .quickTranslate, fromComposerToolbar: false)
                }
            ))
        }
        globalHotKeyManager.register(bindings: bindings)
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        guard !settings.shortcuts.isRecording else { return event }

        let captureBinding = settings.shortcuts.binding(for: .captureScreenshot)
        if captureBinding.matches(event: event) {
            if phase.isOverlayActive {
                cancel()
            } else {
                triggerCapture(mode: .captureAndAnnotate, fromComposerToolbar: false)
            }
            return nil
        }

        if settings.screenshotTranslationEnabled {
            let translateBinding = settings.shortcuts.binding(for: .translateScreenshot)
            if translateBinding.matches(event: event) {
                if phase.isOverlayActive {
                    cancel()
                } else {
                    triggerCapture(mode: .quickTranslate, fromComposerToolbar: false)
                }
                return nil
            }
        }

        if phase.isOverlayActive && handleOverlayKeyEvent(event) {
            return nil
        }
        return event
    }

    // MARK: - Trigger & Capture Flow

    func triggerCapture(mode: ScreenshotTriggerMode, fromComposerToolbar: Bool) {
        if mode == .quickTranslate && !settings.screenshotTranslationEnabled {
            return
        }

        dismissFloatingPanel()
        translationTask?.cancel()
        translationState = .idle
        quickTranslateRawCrop = nil
        quickTranslatePinned = false

        guard captureService.preflightPermission() else {
            _ = captureService.requestPermission()
            phase = .permissionRequired
            presentPermissionPanel()
            return
        }

        notchCoordinator.prepareForScreenshotPresentation()

        var excludedWindowNumbers: Set<Int> = []
        if fromComposerToolbar && settings.screenshotHideMainWindowOnToolbarTrigger {
            if let keyWindow = NSApp?.windows.first(where: { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }) {
                excludedWindowNumbers.insert(keyWindow.windowNumber)
                hiddenMainWindow = keyWindow
                didHideMainWindowForCapture = true
                keyWindow.orderOut(nil)
            }
        }

        triggerMode = mode
        redactionStyle = settings.screenshotRedactionStyle
        translationLanguage = settings.screenshotTargetLanguage
        translationDisplayMode = settings.screenshotTranslationDisplayMode

        Task { @MainActor in
            if didHideMainWindowForCapture {
                try? await Task.sleep(for: .milliseconds(90))
            }
            do {
                let frames = try await captureService.captureAllDisplays(excludingWindowNumbers: excludedWindowNumbers)
                self.beginSelectionSession(with: frames)
            } catch ScreenCaptureError.permissionDenied {
                self.restoreHiddenWindowIfNeeded()
                self.phase = .permissionRequired
                self.presentPermissionPanel()
            } catch {
                self.restoreHiddenWindowIfNeeded()
                self.phase = .idle
            }
        }
    }

    /// Entry point also used directly in unit tests with synthetic display frames.
    func beginSelectionSession(with frames: [CapturedDisplayFrame]) {
        guard !frames.isEmpty else {
            cancel()
            return
        }
        capturedFrames = frames
        activeDisplayID = nil
        selectionRect = nil
        activeTool = nil
        activeTextDraft = nil
        annotationDocument.clearAll()
        translationState = .idle
        overlayStatusBanner = nil
        phase = .selecting
        presentOverlayPanels()
    }

    // MARK: - Selection State

    func updateHoverLocation(_ point: CGPoint, on displayID: CGDirectDisplayID) {
        hoverDisplayID = displayID
        hoverLocalPoint = point
    }

    func beginFreshSelection(on displayID: CGDirectDisplayID) {
        commitActiveTextDraft()
        translationTask?.cancel()
        translationState = .idle
        annotationDocument.clearAll()
        activeTool = nil
        activeDisplayID = displayID
        selectionRect = nil
        phase = .selecting
    }

    func updateSelectionRect(_ rect: CGRect, on displayID: CGDirectDisplayID) {
        activeDisplayID = displayID
        selectionRect = rect.standardized
    }

    func clearSelection() {
        selectionRect = nil
        activeDisplayID = nil
        phase = .selecting
    }

    func finishInitialSelection(_ rect: CGRect, on displayID: CGDirectDisplayID) {
        let std = rect.standardized
        guard std.width >= 8, std.height >= 8 else {
            clearSelection()
            return
        }
        activeDisplayID = displayID
        selectionRect = std

        if triggerMode == .quickTranslate {
            launchStandaloneQuickTranslate(rect: std, on: displayID)
        } else {
            phase = .editing
        }
    }

    func toggleTool(_ tool: AnnotationTool) {
        commitActiveTextDraft()
        if activeTool == tool {
            activeTool = nil
        } else {
            activeTool = tool
            annotationDocument.selectedID = nil
        }
    }

    func setRedactionStyle(_ style: ScreenshotRedactionStyle) {
        redactionStyle = style
        settings.screenshotRedactionStyle = style
    }

    func commitActiveTextDraft() {
        guard let draft = activeTextDraft else { return }
        activeTextDraft = nil
        let trimmed = draft.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existingID = draft.existingItemID {
            if trimmed.isEmpty {
                annotationDocument.selectedID = existingID
                annotationDocument.deleteSelected()
            } else {
                let updated = AnnotationItem(
                    id: existingID,
                    kind: .text(origin: draft.origin, content: trimmed, hasPillBackground: draft.hasPillBackground),
                    color: draft.color,
                    weight: draft.weight
                )
                annotationDocument.replaceItem(updated, recordUndo: true)
            }
        } else if !trimmed.isEmpty {
            let item = AnnotationItem(
                kind: .text(origin: draft.origin, content: trimmed, hasPillBackground: draft.hasPillBackground),
                color: draft.color,
                weight: draft.weight
            )
            annotationDocument.add(item)
        }
    }

    // MARK: - Overlay Keyboard Shortcuts

    func handleOverlayKeyEvent(_ event: NSEvent) -> Bool {
        // When typing inside inline annotation NSTextField, let it own regular keys (only intercept Esc/Cmd+Z).
        if activeTextDraft != nil {
            if event.keyCode == UInt16(kVK_Escape) {
                activeTextDraft = nil
                return true
            }
            return false
        }

        let mods = ShortcutModifiers(nsFlags: event.modifierFlags)
        switch event.keyCode {
        case UInt16(kVK_Escape):
            if phase == .translatingInplace {
                closeInplaceTranslation()
            } else if annotationDocument.selectedID != nil {
                annotationDocument.selectedID = nil
            } else {
                cancel()
            }
            return true

        case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
            if phase == .editing || phase == .translatingInplace {
                performPrimaryConfirm()
                return true
            }
            return false

        case UInt16(kVK_Delete), UInt16(kVK_ForwardDelete):
            if annotationDocument.selectedID != nil {
                annotationDocument.deleteSelected()
                return true
            }
            return false

        case UInt16(kVK_ANSI_Z) where mods == [.command]:
            annotationDocument.undo()
            return true

        case UInt16(kVK_ANSI_Z) where mods == [.command, .shift]:
            annotationDocument.redo()
            return true

        case UInt16(kVK_ANSI_C) where mods == [.command]:
            if phase == .editing || phase == .translatingInplace {
                copyScreenshotToPasteboard()
                return true
            }
            return false

        case UInt16(kVK_ANSI_C) where mods.isEmpty:
            if phase == .selecting, let displayID = hoverDisplayID, let point = hoverLocalPoint,
               let frame = capturedFrames.first(where: { $0.displayID == displayID }),
               let hex = frame.samplePixelHex(at: point) {
                copyStringToPasteboard(hex)
                showOverlayBanner("已复制色值 \(hex)")
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(420))
                    if self.phase == .selecting {
                        self.cancel()
                    }
                }
                return true
            }
            return false

        case UInt16(kVK_ANSI_S) where mods == [.command]:
            if phase == .editing || phase == .translatingInplace {
                saveScreenshotToDisk()
                return true
            }
            return false

        case UInt16(kVK_LeftArrow), UInt16(kVK_RightArrow), UInt16(kVK_UpArrow), UInt16(kVK_DownArrow):
            if phase == .editing, let rect = selectionRect, let frame = activeDisplayFrame {
                let step: CGFloat = mods.contains(.shift) ? 10 : 1
                var dx: CGFloat = 0
                var dy: CGFloat = 0
                if event.keyCode == UInt16(kVK_LeftArrow) { dx = -step }
                if event.keyCode == UInt16(kVK_RightArrow) { dx = step }
                if event.keyCode == UInt16(kVK_UpArrow) { dy = -step }
                if event.keyCode == UInt16(kVK_DownArrow) { dy = step }
                let clampedX = min(max(0, rect.origin.x + dx), frame.localBounds.width - rect.width)
                let clampedY = min(max(0, rect.origin.y + dy), frame.localBounds.height - rect.height)
                selectionRect = CGRect(origin: CGPoint(x: clampedX, y: clampedY), size: rect.size)
                return true
            }
            return false

        default:
            if mods.isEmpty, phase == .editing || phase == .translatingInplace,
               let chars = event.charactersIgnoringModifiers,
               let tool = AnnotationTool.allCases.first(where: { $0.shortcutDigit == chars }) {
                toggleTool(tool)
                return true
            }
            return false
        }
    }

    // MARK: - Rendering (Dual Path: Full Export vs Redaction-First Translation)

    private var activeDisplayFrame: CapturedDisplayFrame? {
        guard let activeDisplayID else { return nil }
        return capturedFrames.first { $0.displayID == activeDisplayID }
    }

    /// Produces the final Retina image including both redactions and vector annotations.
    func composeFinalExportImage() -> CGImage? {
        commitActiveTextDraft()
        if phase == .quickTranslating, let rawCrop = quickTranslateRawCrop {
            return rawCrop
        }
        guard let frame = activeDisplayFrame,
              let rect = selectionRect,
              let rawCrop = frame.croppedCGImage(for: rect) else {
            return nil
        }
        return ScreenshotImageComposer.render(
            baseCrop: rawCrop,
            cropLogicalSize: rect.size,
            items: annotationDocument.items,
            includeMarkup: true
        )
    }

    /// Produces the Redaction-First image for DeepSeek Flash: bakes redactions ONLY and strips colored markups.
    func composeRedactedImageForTranslation() -> CGImage? {
        commitActiveTextDraft()
        if phase == .quickTranslating, let rawCrop = quickTranslateRawCrop {
            return rawCrop
        }
        guard let frame = activeDisplayFrame,
              let rect = selectionRect,
              let rawCrop = frame.croppedCGImage(for: rect) else {
            return nil
        }
        return ScreenshotImageComposer.render(
            baseCrop: rawCrop,
            cropLogicalSize: rect.size,
            items: annotationDocument.items,
            includeMarkup: false
        )
    }

    // MARK: - DeepSeek Flash Translation

    func toggleInplaceTranslation() {
        guard settings.screenshotTranslationEnabled else { return }
        if phase == .translatingInplace {
            closeInplaceTranslation()
        } else {
            phase = .translatingInplace
            startTranslation()
        }
    }

    func closeInplaceTranslation() {
        translationTask?.cancel()
        translationState = .idle
        if phase == .translatingInplace {
            phase = .editing
        } else if phase == .quickTranslating {
            cancel()
        }
    }

    func changeTranslationLanguage(_ language: ScreenshotTranslationLanguage) {
        guard language != translationLanguage else { return }
        translationLanguage = language
        settings.screenshotTargetLanguage = language
        startTranslation()
    }

    func changeTranslationDisplayMode(_ mode: ScreenshotTranslationDisplayMode) {
        guard mode != translationDisplayMode else { return }
        translationDisplayMode = mode
        settings.screenshotTranslationDisplayMode = mode
        startTranslation()
    }

    func retryTranslation() {
        startTranslation()
    }

    func toggleQuickTranslatePin() {
        quickTranslatePinned.toggle()
    }

    private func launchStandaloneQuickTranslate(rect: CGRect, on displayID: CGDirectDisplayID) {
        guard let frame = capturedFrames.first(where: { $0.displayID == displayID }),
              let rawCrop = frame.croppedCGImage(for: rect) else {
            cancel()
            return
        }

        quickTranslateRawCrop = rawCrop
        quickTranslateLogicalSize = rect.size
        let anchorGlobalRect = convertLocalRectToAppKitGlobal(rect, on: frame)

        // Immediately release fullscreen overlay so user can keep working while reading translation.
        dismissOverlayPanels()
        capturedFrames = []
        activeDisplayID = nil
        selectionRect = nil
        phase = .quickTranslating
        presentQuickTranslateFloatingCard(near: anchorGlobalRect, screenFrame: frame.visibleFrame)
        startTranslation()
    }

    func startTranslation() {
        translationTask?.cancel()
        guard let redactedImage = composeRedactedImageForTranslation() else {
            translationState = .failed(message: "无法读取选区图像。", partialText: "")
            return
        }

        let apiKey: String?
        do {
            apiKey = try deepSeekSecretStore.loadSecret(account: KeychainSecretStore.deepSeekAPIKeyAccount)
        } catch {
            translationState = .failed(message: error.localizedDescription, partialText: "")
            return
        }

        guard let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            translationState = .missingAPIKey
            return
        }

        let encoded: EncodedTranslationImage
        do {
            encoded = try ImageRedactionEncoder.encodeForTranslation(redactedImage)
        } catch {
            translationState = .failed(message: error.localizedDescription, partialText: "")
            return
        }

        let startedAt = Date.now
        translationState = .streaming(text: "", startedAt: startedAt)

        let config = DeepSeekTranslateConfig(
            apiKey: apiKey,
            targetLanguage: translationLanguage,
            displayMode: translationDisplayMode,
            preserveTerms: settings.parsedScreenshotPreserveTerms
        )

        let service = translateService
        translationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var accumulated = ""
            do {
                for try await event in service.streamTranslate(image: encoded, config: config) {
                    if Task.isCancelled { return }
                    switch event {
                    case .delta(let chunk):
                        accumulated += chunk
                        self.translationState = .streaming(text: accumulated, startedAt: startedAt)
                    case .completed(let usage, let finishReason):
                        let elapsed = max(0.1, Date.now.timeIntervalSince(startedAt))
                        let cleaned = accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.translationState = .completed(
                            text: cleaned,
                            durationSeconds: elapsed,
                            usage: usage,
                            truncated: finishReason == "length"
                        )
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                self.translationState = .failed(
                    message: error.localizedDescription,
                    partialText: accumulated
                )
            }
        }
    }

    // MARK: - Output Actions

    func performPrimaryConfirm() {
        if canAttachToCurrentConversation {
            attachScreenshotToComposer()
        } else {
            copyScreenshotToPasteboard()
        }
    }

    @discardableResult
    func attachScreenshotToComposer() -> URL? {
        guard let image = composeFinalExportImage(),
              let pngData = try? ImageRedactionEncoder.encodePNG(image) else {
            return nil
        }

        if settings.screenshotCopyWhenAttaching {
            writePNGDataToPasteboard(pngData)
        }

        guard canAttachToCurrentConversation else {
            writePNGDataToPasteboard(pngData)
            finishAndCleanup(activateSololab: false)
            return nil
        }

        do {
            let fileURL = try ScreenshotCacheStore.makeAttachmentURL()
            try pngData.write(to: fileURL, options: .atomic)
            _ = store.current.attachFiles([fileURL])
            finishAndCleanup(activateSololab: true)
            return fileURL
        } catch {
            writePNGDataToPasteboard(pngData)
            finishAndCleanup(activateSololab: false)
            return nil
        }
    }

    @discardableResult
    func copyScreenshotToPasteboard() -> Bool {
        guard let image = composeFinalExportImage(),
              let pngData = try? ImageRedactionEncoder.encodePNG(image) else {
            return false
        }
        writePNGDataToPasteboard(pngData)
        finishAndCleanup(activateSololab: false)
        return true
    }

    @discardableResult
    func saveScreenshotToDisk() -> URL? {
        guard let image = composeFinalExportImage(),
              let pngData = try? ImageRedactionEncoder.encodePNG(image) else {
            return nil
        }

        let directory = settings.resolvedScreenshotSaveDirectory
        let filename = ScreenshotCacheStore.makeExportFilename()
        let destination = directory.appending(path: filename)

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try pngData.write(to: destination, options: .atomic)
            finishAndCleanup(activateSololab: false)
            return destination
        } catch {
            // Fallback to NSSavePanel when target directory is unavailable.
            finishAndCleanup(activateSololab: true)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = filename
            panel.allowedContentTypes = [.png]
            if panel.runModal() == .OK, let url = panel.url {
                try? pngData.write(to: url, options: .atomic)
                return url
            }
            return nil
        }
    }

    func copyTranslationToPasteboard() {
        let text = translationState.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        copyStringToPasteboard(text)
    }

    @discardableResult
    func insertTranslationIntoComposer() -> Bool {
        let text = translationState.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let inserted = insertionCenter.insertText(text, into: store.current)
        if !inserted {
            copyStringToPasteboard(text)
        }
        finishAndCleanup(activateSololab: inserted)
        return inserted
    }

    @discardableResult
    func attachScreenshotAndTranslationToComposer() -> Bool {
        let text = translationState.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let image = composeFinalExportImage(),
              let pngData = try? ImageRedactionEncoder.encodePNG(image) else {
            return false
        }

        if settings.screenshotCopyWhenAttaching {
            writePNGDataToPasteboard(pngData)
        }

        var attached = false
        if canAttachToCurrentConversation, let fileURL = try? ScreenshotCacheStore.makeAttachmentURL() {
            if (try? pngData.write(to: fileURL, options: .atomic)) != nil {
                _ = store.current.attachFiles([fileURL])
                attached = true
            }
        }

        if !text.isEmpty {
            let inserted = insertionCenter.insertText(text, into: store.current)
            if !inserted {
                copyStringToPasteboard(text)
            }
        }

        finishAndCleanup(activateSololab: true)
        return attached
    }

    func openScreenshotSettingsPreservingDraft() {
        // Protect any drawn annotations onto clipboard before jumping to Settings.
        if let image = composeFinalExportImage(),
           let pngData = try? ImageRedactionEncoder.encodePNG(image) {
            writePNGDataToPasteboard(pngData)
        }
        finishAndCleanup(activateSololab: true)
        openScreenshotSettings?()
    }

    func openSystemScreenRecordingSettings() {
        cancel()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func cancel() {
        finishAndCleanup(activateSololab: didHideMainWindowForCapture)
    }

    private func finishAndCleanup(activateSololab: Bool) {
        translationTask?.cancel()
        translationTask = nil
        bannerResetTask?.cancel()
        bannerResetTask = nil
        dismissOverlayPanels()
        dismissFloatingPanel()
        capturedFrames = []
        activeDisplayID = nil
        selectionRect = nil
        activeTool = nil
        activeTextDraft = nil
        quickTranslateRawCrop = nil
        quickTranslatePinned = false
        overlayStatusBanner = nil
        translationState = .idle
        phase = .idle
        restoreHiddenWindowIfNeeded(activate: activateSololab)
        if activateSololab {
            NSApp?.activate(ignoringOtherApps: true)
        }
    }

    private func restoreHiddenWindowIfNeeded(activate: Bool = true) {
        guard didHideMainWindowForCapture else { return }
        didHideMainWindowForCapture = false
        if let window = hiddenMainWindow {
            hiddenMainWindow = nil
            if activate {
                window.makeKeyAndOrderFront(nil)
            } else {
                window.orderFront(nil)
            }
        }
    }

    // MARK: - Panels

    private func presentOverlayPanels() {
        guard NSApp != nil else { return }
        dismissOverlayPanels()

        let mouseLocation = NSEvent.mouseLocation
        var keyCandidate: ScreenshotOverlayWindowPanel?

        for frame in capturedFrames {
            let panel = ScreenshotOverlayWindowPanel.makeFullscreenPanel(for: frame.screenFrame)
            panel.onKeyEvent = { [weak self] event in
                self?.handleOverlayKeyEvent(event) == true
            }
            panel.onRightClickCancel = { [weak self] in
                self?.cancel()
            }

            let rootView = ScreenshotDisplayOverlayView(frame: frame, controller: self)
            let hosting = NSHostingView(rootView: rootView)
            hosting.frame = CGRect(origin: .zero, size: frame.screenFrame.size)
            panel.contentView = hosting
            panel.orderFrontRegardless()
            overlayPanels[frame.displayID] = panel

            if frame.screenFrame.contains(mouseLocation) {
                keyCandidate = panel
            }
        }

        (keyCandidate ?? overlayPanels.values.first)?.makeKeyAndOrderFront(nil)
    }

    private func dismissOverlayPanels() {
        for (_, panel) in overlayPanels {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        overlayPanels.removeAll()
    }

    private func presentPermissionPanel() {
        guard NSApp != nil else { return }
        dismissFloatingPanel()
        let screen = NSScreen.main ?? NSScreen.screens.first
        let centerFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let size = CGSize(width: DS.Size.translationCardWidth, height: 200)
        let origin = CGPoint(x: centerFrame.midX - size.width / 2, y: centerFrame.midY - size.height / 2)

        let panel = ScreenshotFloatingPanel.makeCardPanel(frame: CGRect(origin: origin, size: size))
        panel.onEscape = { [weak self] in self?.cancel() }
        let view = ScreenshotPermissionPromptView(
            onOpenSystemSettings: { [weak self] in self?.openSystemScreenRecordingSettings() },
            onDismiss: { [weak self] in self?.cancel() }
        )
        let host = NSHostingView(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        floatingPanel = panel
    }

    private func presentQuickTranslateFloatingCard(near globalRect: CGRect, screenFrame: CGRect) {
        guard NSApp != nil else { return }
        dismissFloatingPanel()

        let cardWidth = DS.Size.translationCardWidth
        let cardHeight: CGFloat = 280
        let gap = DS.Space.lg

        var x = globalRect.maxX + gap
        if x + cardWidth > screenFrame.maxX - gap {
            x = globalRect.minX - gap - cardWidth
        }
        if x < screenFrame.minX + gap {
            x = min(max(screenFrame.minX + gap, globalRect.midX - cardWidth / 2), screenFrame.maxX - cardWidth - gap)
        }
        let y = min(max(screenFrame.minY + gap, globalRect.midY - cardHeight / 2), screenFrame.maxY - cardHeight - gap)

        let panel = ScreenshotFloatingPanel.makeCardPanel(
            frame: CGRect(x: x, y: y, width: cardWidth, height: cardHeight)
        )
        panel.onEscape = { [weak self] in self?.cancel() }
        panel.onResignKey = { [weak self] in
            guard let self, self.phase == .quickTranslating, !self.quickTranslatePinned else { return }
            self.cancel()
        }

        let container = QuickTranslateFloatingContainer(controller: self)
        let host = NSHostingView(rootView: container)
        host.sizingOptions = [.preferredContentSize]
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        floatingPanel = panel
    }

    private func dismissFloatingPanel() {
        floatingPanel?.orderOut(nil)
        floatingPanel?.contentView = nil
        floatingPanel = nil
    }

    private func convertLocalRectToAppKitGlobal(_ localRect: CGRect, on frame: CapturedDisplayFrame) -> CGRect {
        let globalX = frame.screenFrame.minX + localRect.minX
        let globalY = frame.screenFrame.maxY - localRect.maxY
        return CGRect(x: globalX, y: globalY, width: localRect.width, height: localRect.height)
    }

    private func showOverlayBanner(_ text: String) {
        overlayStatusBanner = text
        bannerResetTask?.cancel()
        bannerResetTask = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled {
                overlayStatusBanner = nil
            }
        }
    }

    private func writePNGDataToPasteboard(_ pngData: Data) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(pngData, forType: .png)
    }

    private func copyStringToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}

private struct QuickTranslateFloatingContainer: View {
    @Bindable var controller: ScreenshotController

    var body: some View {
        ScreenshotTranslationCard(
            state: controller.translationState,
            targetLanguage: controller.translationLanguage,
            displayMode: controller.translationDisplayMode,
            isPinned: controller.quickTranslatePinned,
            hasRedactions: false,
            canInsertText: controller.canInsertTextIntoCurrentConversation,
            canAttachImage: controller.canAttachToCurrentConversation,
            actions: ScreenshotTranslationCardActions(
                onChangeLanguage: { controller.changeTranslationLanguage($0) },
                onChangeDisplayMode: { controller.changeTranslationDisplayMode($0) },
                onRetry: { controller.retryTranslation() },
                onCopyTranslation: { controller.copyTranslationToPasteboard() },
                onInsertTranslation: { controller.insertTranslationIntoComposer() },
                onAttachImageAndTranslation: { controller.attachScreenshotAndTranslationToComposer() },
                onOpenSettings: { controller.openScreenshotSettingsPreservingDraft() },
                onTogglePin: { controller.toggleQuickTranslatePin() },
                onClose: { controller.cancel() }
            )
        )
    }
}

struct ScreenshotModifier: ViewModifier {
    let controller: ScreenshotController
    let settings: AppSettings
    @Binding var selection: SettingsSection
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content
            .onAppear {
                controller.start { [openSettings, $selection] in
                    $selection.wrappedValue = .screenshot
                    openSettings()
                }
            }
            .onChange(of: settings.screenshotGlobalHotkeysEnabled) { _, _ in
                controller.syncGlobalHotKeys()
            }
            .onChange(of: settings.screenshotTranslationEnabled) { _, _ in
                controller.syncGlobalHotKeys()
            }
            .onChange(of: settings.shortcuts.bindings) { _, _ in
                controller.syncGlobalHotKeys()
            }
    }
}
