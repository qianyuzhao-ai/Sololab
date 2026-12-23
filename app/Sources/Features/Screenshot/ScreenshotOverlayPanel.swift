import AppKit
import CoreGraphics
import SwiftUI

/// Borderless fullscreen panel that hosts one display's frozen screenshot, selection mask, and markup UI.
final class ScreenshotOverlayWindowPanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?
    var onRightClickCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        if let onRightClickCancel {
            onRightClickCancel()
            return
        }
        super.rightMouseDown(with: event)
    }

    static func makeFullscreenPanel(for screenFrame: CGRect) -> ScreenshotOverlayWindowPanel {
        let panel = ScreenshotOverlayWindowPanel(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setFrame(screenFrame, display: false)
        return panel
    }
}

/// Standalone floating draggable panel used by `⇧⌥A` quick-translate mode and permission prompts.
final class ScreenshotFloatingPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onResignKey: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }

    static func makeCardPanel(frame: CGRect) -> ScreenshotFloatingPanel {
        let panel = ScreenshotFloatingPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}

enum SelectionHandle: CaseIterable, Identifiable {
    case topLeft, top, topRight
    case left, right
    case bottomLeft, bottom, bottomRight

    var id: Self { self }

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    func resizedRect(from original: CGRect, delta: CGSize, in bounds: CGRect) -> CGRect {
        var minX = original.minX
        var maxX = original.maxX
        var minY = original.minY
        var maxY = original.maxY

        switch self {
        case .topLeft:
            minX += delta.width
            minY += delta.height
        case .top:
            minY += delta.height
        case .topRight:
            maxX += delta.width
            minY += delta.height
        case .left:
            minX += delta.width
        case .right:
            maxX += delta.width
        case .bottomLeft:
            minX += delta.width
            maxY += delta.height
        case .bottom:
            maxY += delta.height
        case .bottomRight:
            maxX += delta.width
            maxY += delta.height
        }

        let x0 = min(max(0, min(minX, maxX)), bounds.width)
        let x1 = min(max(0, max(minX, maxX)), bounds.width)
        let y0 = min(max(0, min(minY, maxY)), bounds.height)
        let y1 = min(max(0, max(minY, maxY)), bounds.height)
        return CGRect(x: x0, y: y0, width: max(12, x1 - x0), height: max(12, y1 - y0))
    }
}

/// Full-display frozen capture overlay with smart window detection, 8x pixel loupe, selection handles,
/// annotation canvas, floating toolbar, and in-place DeepSeek Flash translation card.
struct ScreenshotDisplayOverlayView: View {
    let frame: CapturedDisplayFrame
    @Bindable var controller: ScreenshotController

    @State private var hoverPoint: CGPoint?
    @State private var hoveredWindowRect: CGRect?
    @State private var isDrawingSelection = false
    @State private var selectionOriginPoint: CGPoint?
    @State private var activeSelectionBeforeMove: CGRect?
    @State private var activeHandleOriginRect: CGRect?
    @State private var draggingHandle: SelectionHandle?

    private var isActiveDisplay: Bool {
        controller.activeDisplayID == frame.displayID
    }

    private var activeSelection: CGRect? {
        guard isActiveDisplay else { return nil }
        return controller.selectionRect
    }

    private var baseCropForSelection: CGImage? {
        guard let rect = activeSelection else { return nil }
        return frame.croppedCGImage(for: rect)
    }

    var body: some View {
        let bounds = frame.localBounds

        ZStack(alignment: .topLeading) {
            // Frozen Retina frame
            Image(decorative: frame.image, scale: frame.scaleFactor)
                .resizable()
                .interpolation(.high)
                .frame(width: bounds.width, height: bounds.height)
                .allowsHitTesting(false)

            // Dim scrim outside selection (or full dim during initial window hover)
            scrimLayer(in: bounds)
                .allowsHitTesting(false)

            // Background gesture receiver for creating/redrawing selection
            Color.clear
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        hoverPoint = location
                        controller.updateHoverLocation(location, on: frame.displayID)
                        if activeSelection == nil {
                            hoveredWindowRect = frame.hitWindowRect(at: location)
                        }
                    case .ended:
                        hoverPoint = nil
                        hoveredWindowRect = nil
                    }
                }
                .gesture(selectionCreationGesture(in: bounds))

            // Hovered window highlight before selection starts
            if activeSelection == nil, let hoveredWindowRect {
                RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                    .strokeBorder(DS.Color.accent, lineWidth: DS.Size.guideLineWidth)
                    .frame(width: hoveredWindowRect.width, height: hoveredWindowRect.height)
                    .position(x: hoveredWindowRect.midX, y: hoveredWindowRect.midY)
                    .allowsHitTesting(false)
            }

            // Active selection frame, annotation canvas, handles, HUD, toolbar & translation card
            if let rect = activeSelection {
                activeSelectionContent(rect: rect, bounds: bounds)
            }

            // 8x Loupe while hovering before selection OR while actively dragging/resizing selection
            if shouldShowLoupe, let point = hoverPoint {
                loupeView(at: point, bounds: bounds)
                    .allowsHitTesting(false)
            }

            // Subtle toast feedback (e.g. color copied)
            if isActiveDisplay, let toast = controller.overlayStatusBanner {
                Text(toast)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.captureHudInk)
                    .padding(.horizontal, DS.Space.lg)
                    .padding(.vertical, DS.Space.sm)
                    .background(
                        DS.Color.captureHudBg,
                        in: .rect(cornerRadius: DS.Radius.full, style: .continuous)
                    )
                    .position(x: bounds.midX, y: DS.Space.xxxl + DS.Space.xl)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: bounds.width, height: bounds.height)
        .clipped()
    }

    private var shouldShowLoupe: Bool {
        if activeSelection == nil {
            return hoverPoint != nil
        }
        return (isDrawingSelection || draggingHandle != nil) && hoverPoint != nil
    }

    @ViewBuilder
    private func scrimLayer(in bounds: CGRect) -> some View {
        let cutout = activeSelection ?? hoveredWindowRect
        Canvas { context, size in
            var path = Path(CGRect(origin: .zero, size: size))
            if let cutout {
                path.addRect(cutout)
            }
            context.fill(path, with: .color(DS.Color.captureScrim), style: FillStyle(eoFill: true))
        }
    }

    @ViewBuilder
    private func activeSelectionContent(rect: CGRect, bounds: CGRect) -> some View {
        // Move entire selection when no drawing tool is active and clicking empty selection space
        if controller.activeTool == nil && controller.annotationDocument.items.isEmpty {
            Color.clear
                .contentShape(Rectangle())
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .gesture(selectionMoveGesture(in: bounds))
        }

        // Vector drawing & redaction canvas clipped to selection
        AnnotationCanvasView(
            baseCropImage: baseCropForSelection,
            cropSize: rect.size,
            document: controller.annotationDocument,
            activeTool: controller.activeTool,
            activeColor: controller.activeColor,
            activeWeight: controller.activeWeight,
            highlightFillEnabled: controller.highlightFillEnabled,
            textPillBackgroundEnabled: controller.textPillBackgroundEnabled,
            redactionStyle: controller.redactionStyle,
            redactionGeometry: controller.redactionGeometry,
            activeTextDraft: Binding(
                get: { controller.activeTextDraft },
                set: { controller.activeTextDraft = $0 }
            ),
            onCommitTextDraft: { controller.commitActiveTextDraft() }
        )
        .position(x: rect.midX, y: rect.midY)

        // Selection border
        Rectangle()
            .strokeBorder(DS.Color.captureSelectionBorder, lineWidth: 1)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)

        // 8 resize handles (hidden during quick drawing drag)
        if !isDrawingSelection && controller.phase != .selecting {
            ForEach(SelectionHandle.allCases) { handle in
                let pt = handle.point(in: rect)
                Circle()
                    .fill(DS.Color.captureSelectionBorder)
                    .overlay(
                        Circle()
                            .strokeBorder(DS.Color.accent, lineWidth: 1.5)
                    )
                    .frame(width: DS.Size.screenshotHandleSize, height: DS.Size.screenshotHandleSize)
                    .position(pt)
                    .gesture(handleResizeGesture(handle: handle, in: bounds))
            }
        }

        // Dimension badge at top-left of selection
        let pixelW = Int(round(rect.width * frame.scaleFactor))
        let pixelH = Int(round(rect.height * frame.scaleFactor))
        let badgeY = rect.minY >= 30 ? rect.minY - 16 : rect.minY + 16
        Text("\(Int(round(rect.width))) × \(Int(round(rect.height)))  (\(pixelW) × \(pixelH) px)")
            .font(DS.Typography.caption.monospacedDigit())
            .foregroundStyle(DS.Color.captureHudInk)
            .padding(.horizontal, DS.Space.md)
            .padding(.vertical, DS.Space.xs)
            .background(
                DS.Color.captureHudBg,
                in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
            )
            .position(
                x: min(max(92, rect.minX + 86), bounds.width - 92),
                y: min(max(18, badgeY), bounds.height - 18)
            )
            .allowsHitTesting(false)

        // Floating toolbar (visible once initial drag finishes in editing/translating mode)
        if !isDrawingSelection && (controller.phase == .editing || controller.phase == .translatingInplace) {
            let toolbarLayout = computedToolbarLayout(for: rect, in: bounds)
            ScreenshotToolbarView(
                activeTool: controller.activeTool,
                activeWeight: controller.activeWeight,
                activeColor: controller.activeColor,
                highlightFillEnabled: controller.highlightFillEnabled,
                textPillBackgroundEnabled: controller.textPillBackgroundEnabled,
                redactionStyle: controller.redactionStyle,
                redactionGeometry: controller.redactionGeometry,
                canUndo: controller.annotationDocument.canUndo,
                canRedo: controller.annotationDocument.canRedo,
                translationEnabled: controller.isTranslationEnabled,
                isTranslationVisible: controller.phase == .translatingInplace,
                canAttachToConversation: controller.canAttachToCurrentConversation,
                secondaryBarAbove: toolbarLayout.secondaryAbove,
                actions: ScreenshotToolbarActions(
                    onSelectTool: { controller.toggleTool($0) },
                    onSelectWeight: { controller.activeWeight = $0 },
                    onSelectColor: { controller.activeColor = $0 },
                    onToggleHighlightFill: { controller.highlightFillEnabled.toggle() },
                    onToggleTextPill: { controller.textPillBackgroundEnabled.toggle() },
                    onSelectRedactionStyle: { controller.setRedactionStyle($0) },
                    onSelectRedactionGeometry: { controller.redactionGeometry = $0 },
                    onUndo: { controller.annotationDocument.undo() },
                    onRedo: { controller.annotationDocument.redo() },
                    onToggleTranslate: { controller.toggleInplaceTranslation() },
                    onSave: { controller.saveScreenshotToDisk() },
                    onCopy: { controller.copyScreenshotToPasteboard() },
                    onCancel: { controller.cancel() },
                    onPrimaryConfirm: { controller.performPrimaryConfirm() }
                )
            )
            .position(toolbarLayout.center)
        }

        // In-place DeepSeek Flash translation card positioned beside selection
        if controller.phase == .translatingInplace {
            let cardPos = computedTranslationCardPosition(for: rect, in: bounds)
            ScreenshotTranslationCard(
                state: controller.translationState,
                targetLanguage: controller.translationLanguage,
                displayMode: controller.translationDisplayMode,
                isPinned: false,
                hasRedactions: controller.annotationDocument.hasRedactions,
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
                    onTogglePin: nil,
                    onClose: { controller.closeInplaceTranslation() }
                )
            )
            .position(cardPos)
        }
    }

    private func loupeView(at point: CGPoint, bounds: CGRect) -> some View {
        let patch = frame.loupePatch(centeredAt: point, pixelRadius: 7)
        let hex = frame.samplePixelHex(at: point) ?? "#000000"
        let loupeSize = DS.Size.screenshotLoupeSize
        let offsetX: CGFloat = (point.x + loupeSize + 24 > bounds.width) ? -(loupeSize / 2 + 20) : (loupeSize / 2 + 20)
        let offsetY: CGFloat = (point.y + loupeSize + 44 > bounds.height) ? -(loupeSize / 2 + 30) : (loupeSize / 2 + 24)
        let px = Int(round(point.x * frame.scaleFactor))
        let py = Int(round(point.y * frame.scaleFactor))

        return VStack(spacing: DS.Space.xs) {
            ZStack {
                if let patch {
                    Image(decorative: patch, scale: 1.0)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: loupeSize, height: loupeSize)
                }
                Rectangle()
                    .strokeBorder(DS.Color.accent, lineWidth: 1)
                    .frame(width: DS.Size.screenshotHandleSize, height: DS.Size.screenshotHandleSize)
            }
            .frame(width: loupeSize, height: loupeSize)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(DS.Color.captureSelectionBorder, lineWidth: 1)
            )

            VStack(spacing: DS.Space.xxs) {
                Text("\(hex)  (\(px), \(py))")
                    .font(DS.Typography.caption.monospacedDigit())
                    .foregroundStyle(DS.Color.captureHudInk)
                Text(activeSelection == nil ? "单击选中窗口 · 拖拽框选 · C 取色" : "松开完成选区")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.captureHudInk)
            }
            .padding(.horizontal, DS.Space.sm)
            .padding(.vertical, DS.Space.xs)
            .background(
                DS.Color.captureHudBg,
                in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
            )
        }
        .position(
            x: min(max(loupeSize / 2 + DS.Space.md, point.x + offsetX), bounds.width - loupeSize / 2 - DS.Space.md),
            y: min(max(loupeSize / 2 + DS.Space.md, point.y + offsetY), bounds.height - loupeSize / 2 - DS.Space.xxl)
        )
    }

    private func selectionCreationGesture(in bounds: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let start = clamp(value.startLocation, to: bounds)
                let current = clamp(value.location, to: bounds)
                hoverPoint = current

                if !isDrawingSelection {
                    if activeSelection != nil {
                        // Starting a brand-new selection outside resets previous annotations.
                        controller.beginFreshSelection(on: frame.displayID)
                    }
                    isDrawingSelection = true
                    selectionOriginPoint = start
                }

                let dist = hypot(current.x - start.x, current.y - start.y)
                if dist >= 6 {
                    let rect = CGRect(
                        x: min(start.x, current.x),
                        y: min(start.y, current.y),
                        width: abs(current.x - start.x),
                        height: abs(current.y - start.y)
                    )
                    controller.updateSelectionRect(rect, on: frame.displayID)
                }
            }
            .onEnded { value in
                defer {
                    isDrawingSelection = false
                    selectionOriginPoint = nil
                }
                let start = clamp(value.startLocation, to: bounds)
                let current = clamp(value.location, to: bounds)
                let dist = hypot(current.x - start.x, current.y - start.y)

                if dist < 6 {
                    // Single click selects hovered window if available.
                    if let windowRect = frame.hitWindowRect(at: start) {
                        controller.finishInitialSelection(windowRect, on: frame.displayID)
                    }
                    return
                }

                let rect = CGRect(
                    x: min(start.x, current.x),
                    y: min(start.y, current.y),
                    width: abs(current.x - start.x),
                    height: abs(current.y - start.y)
                )
                guard rect.width >= 8 && rect.height >= 8 else {
                    controller.clearSelection()
                    return
                }
                controller.finishInitialSelection(rect, on: frame.displayID)
            }
    }

    private func selectionMoveGesture(in bounds: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
            .onChanged { value in
                if activeSelectionBeforeMove == nil {
                    activeSelectionBeforeMove = controller.selectionRect
                }
                guard let base = activeSelectionBeforeMove else { return }
                let nextX = min(max(0, base.origin.x + value.translation.width), bounds.width - base.width)
                let nextY = min(max(0, base.origin.y + value.translation.height), bounds.height - base.height)
                controller.updateSelectionRect(
                    CGRect(origin: CGPoint(x: nextX, y: nextY), size: base.size),
                    on: frame.displayID
                )
            }
            .onEnded { _ in
                activeSelectionBeforeMove = nil
            }
    }

    private func handleResizeGesture(handle: SelectionHandle, in bounds: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if activeHandleOriginRect == nil {
                    activeHandleOriginRect = controller.selectionRect
                    draggingHandle = handle
                }
                guard let original = activeHandleOriginRect else { return }
                hoverPoint = clamp(value.location, to: bounds)
                let resized = handle.resizedRect(from: original, delta: value.translation, in: bounds)
                controller.updateSelectionRect(resized, on: frame.displayID)
            }
            .onEnded { _ in
                activeHandleOriginRect = nil
                draggingHandle = nil
            }
    }

    private func computedToolbarLayout(for rect: CGRect, in bounds: CGRect) -> (center: CGPoint, secondaryAbove: Bool) {
        let estimatedWidth: CGFloat = 560
        let mainHeight = DS.Size.screenshotToolbarHeight
        let subHeight = ScreenshotToolbarView.secondaryRowHeight
        let gap = ScreenshotToolbarView.rowSpacing
        let hasSecondary = controller.activeTool != nil
        let totalHeight = hasSecondary ? (mainHeight + gap + subHeight) : mainHeight
        let maxStackHeight = mainHeight + gap + subHeight
        let margin = DS.Space.md

        let x = min(
            max(estimatedWidth / 2 + margin, rect.midX),
            max(estimatedWidth / 2 + margin, bounds.width - estimatedWidth / 2 - margin)
        )

        // Prefer below selection; reserve space for the secondary row so toggling tools never shifts the main bar.
        let belowTop = rect.maxY + margin
        if belowTop + maxStackHeight <= bounds.height - margin {
            return (CGPoint(x: x, y: belowTop + totalHeight / 2), false)
        }

        // Flip above selection with secondary row stacked upwards so it never covers the selection.
        let aboveBottom = rect.minY - margin
        if aboveBottom - maxStackHeight >= margin {
            return (CGPoint(x: x, y: aboveBottom - totalHeight / 2), true)
        }

        // Fallback inside bottom of selection with secondary row opening upwards.
        let innerBottom = min(bounds.height - margin, max(maxStackHeight + margin, rect.maxY - margin))
        return (CGPoint(x: x, y: innerBottom - totalHeight / 2), true)
    }

    private func computedTranslationCardPosition(for rect: CGRect, in bounds: CGRect) -> CGPoint {
        let cardW = DS.Size.translationCardWidth
        let cardHalfW = cardW / 2
        let cardEstHalfH: CGFloat = 170
        let gap = DS.Space.lg

        let clampedY = min(
            max(cardEstHalfH + gap, rect.midY),
            max(cardEstHalfH + gap, bounds.height - cardEstHalfH - gap)
        )

        // 1. Right of selection
        let rightX = rect.maxX + gap + cardHalfW
        if rightX + cardHalfW <= bounds.width - gap {
            return CGPoint(x: rightX, y: clampedY)
        }
        // 2. Left of selection
        let leftX = rect.minX - gap - cardHalfW
        if leftX - cardHalfW >= gap {
            return CGPoint(x: leftX, y: clampedY)
        }
        // 3. Fallback inside top-right of screen clear of toolbar
        return CGPoint(
            x: max(cardHalfW + gap, bounds.width - cardHalfW - gap),
            y: min(clampedY, max(cardEstHalfH + gap, bounds.height - cardEstHalfH - DS.Size.screenshotToolbarHeight - DS.Space.xxl))
        )
    }

    private func clamp(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(0, point.x), bounds.width),
            y: min(max(0, point.y), bounds.height)
        )
    }
}

/// Native guidance card when macOS Screen Recording permission has not been granted yet.
struct ScreenshotPermissionPromptView: View {
    let onOpenSystemSettings: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: "rectangle.dashed.badge.record")
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Color.accent)
                    .accessibilityHidden(true)
                Text("需要屏幕录制权限")
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Color.contentPrimary)
                Spacer(minLength: 0)
                IconButton("xmark", label: "关闭提示") {
                    onDismiss()
                }
            }

            Text("SoloLab 需要「录屏与系统录音」权限以冻结当前画面，支持区域截图、矢量标注、打码脱敏与屏幕视觉翻译。授权后若系统提示，请重新打开 SoloLab 即可生效。")
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: DS.Space.sm) {
                Spacer(minLength: 0)
                ActionButton("取消", variant: .secondary, size: .compact) {
                    onDismiss()
                }
                .fixedSize()
                ActionButton("打开系统设置", variant: .primary, size: .compact) {
                    onOpenSystemSettings()
                }
                .fixedSize()
            }
        }
        .padding(DS.Space.xl)
        .frame(width: DS.Size.translationCardWidth)
        .dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                .strokeBorder(DS.Color.borderElevated, lineWidth: 0.5)
        )
        .dsShadow(DS.Shadow.floating)
    }
}
