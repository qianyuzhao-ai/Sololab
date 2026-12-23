import AppKit
import CoreGraphics
import SwiftUI

struct ActiveTextDraft: Equatable {
    let existingItemID: UUID?
    let origin: CGPoint
    var content: String
    let color: AnnotationPaletteColor
    let weight: AnnotationStrokeWeight
    let hasPillBackground: Bool
}

/// Interactive vector + redaction drawing layer mounted directly over the active selection crop.
struct AnnotationCanvasView: View {
    let baseCropImage: CGImage?
    let cropSize: CGSize
    @Bindable var document: AnnotationDocument
    let activeTool: AnnotationTool?
    let activeColor: AnnotationPaletteColor
    let activeWeight: AnnotationStrokeWeight
    let highlightFillEnabled: Bool
    let textPillBackgroundEnabled: Bool
    let redactionStyle: ScreenshotRedactionStyle
    let redactionGeometry: RedactionGeometryMode
    @Binding var activeTextDraft: ActiveTextDraft?
    let onCommitTextDraft: () -> Void

    @State private var draftItem: AnnotationItem?
    @State private var dragStartPoint: CGPoint?
    @State private var draggingItemOriginal: AnnotationItem?
    @State private var draggingUndoSnapshot: [AnnotationItem]?

    private var redactedBackdrop: CGImage? {
        guard let baseCropImage else { return nil }
        var redactions = document.items.filter(\.isRedaction)
        if let draftItem, draftItem.isRedaction {
            redactions.append(draftItem)
        }
        guard !redactions.isEmpty else { return nil }
        return ScreenshotImageComposer.render(
            baseCrop: baseCropImage,
            cropLogicalSize: cropSize,
            items: redactions,
            includeMarkup: false
        )
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let redactedBackdrop {
                Image(decorative: redactedBackdrop, scale: 1.0)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: cropSize.width, height: cropSize.height)
                    .allowsHitTesting(false)
            }

            Canvas { context, _ in
                let allItems = document.items + (draftItem.map { [$0] } ?? [])
                for item in allItems {
                    guard !item.isRedaction else { continue }
                    if let editingID = activeTextDraft?.existingItemID, item.id == editingID {
                        continue
                    }
                    context.withCGContext { cgContext in
                        ScreenshotImageComposer.drawMarkupItem(item, in: cgContext)
                    }
                }

                if let selected = document.selectedItem {
                    let box = selected.boundingBox.insetBy(dx: -3, dy: -3)
                    let outline = Path(roundedRect: box, cornerRadius: DS.Radius.cell)
                    context.stroke(
                        outline,
                        with: .color(DS.Color.accent),
                        style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                    )
                }
            }
            .frame(width: cropSize.width, height: cropSize.height)
            .allowsHitTesting(false)

            if activeTool != nil || !document.items.isEmpty {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(drawingGesture)
                    .onTapGesture(count: 2) { location in
                        handleDoubleTap(at: location)
                    }
            }

            if let textDraftBinding = Binding($activeTextDraft) {
                InlineAnnotationTextEditor(
                    draft: textDraftBinding,
                    maxWidth: max(120, cropSize.width - textDraftBinding.wrappedValue.origin.x - DS.Space.md),
                    onCommit: onCommitTextDraft
                )
                .position(
                    x: min(
                        max(80, textDraftBinding.wrappedValue.origin.x + 80),
                        max(80, cropSize.width - 80)
                    ),
                    y: min(
                        max(20, textDraftBinding.wrappedValue.origin.y + 18),
                        max(20, cropSize.height - 20)
                    )
                )
            }
        }
        .frame(width: cropSize.width, height: cropSize.height)
        .clipped()
    }

    private var drawingGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let start = clampPoint(value.startLocation)
                let current = clampPoint(value.location)

                if dragStartPoint == nil {
                    if activeTextDraft != nil {
                        onCommitTextDraft()
                    }
                    dragStartPoint = start

                    // When no drawing tool is active, allow selecting and moving existing items.
                    if activeTool == nil {
                        if let hit = document.hitTestTopmost(at: start) {
                            document.selectedID = hit.id
                            draggingItemOriginal = hit
                            draggingUndoSnapshot = document.items
                        } else {
                            document.selectedID = nil
                        }
                        return
                    }

                    // Text tool creates an inline editor on click rather than dragging.
                    if activeTool == .text {
                        return
                    }
                }

                if let original = draggingItemOriginal, activeTool == nil {
                    let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
                    document.replaceItem(original.translated(by: delta), recordUndo: false)
                    return
                }

                guard let tool = activeTool else { return }
                let shiftHeld = NSEvent.modifierFlags.contains(.shift)
                draftItem = buildDraftItem(
                    tool: tool,
                    start: start,
                    current: current,
                    existingDraft: draftItem,
                    shiftHeld: shiftHeld
                )
            }
            .onEnded { value in
                defer {
                    dragStartPoint = nil
                    draggingItemOriginal = nil
                    draggingUndoSnapshot = nil
                    draftItem = nil
                }

                let start = clampPoint(value.startLocation)
                let current = clampPoint(value.location)

                if let snapshot = draggingUndoSnapshot, activeTool == nil {
                    document.pushUndoSnapshot(snapshot)
                    return
                }

                guard let tool = activeTool else { return }

                if tool == .text {
                    activeTextDraft = ActiveTextDraft(
                        existingItemID: nil,
                        origin: start,
                        content: "",
                        color: activeColor,
                        weight: activeWeight,
                        hasPillBackground: textPillBackgroundEnabled
                    )
                    return
                }

                if tool == .counter {
                    let distance = hypot(current.x - start.x, current.y - start.y)
                    let target: CGPoint? = distance >= 16 ? current : nil
                    let item = AnnotationItem(
                        kind: .counter(number: document.nextCounterNumber, anchor: start, target: target),
                        color: activeColor,
                        weight: activeWeight
                    )
                    document.add(item)
                    return
                }

                guard let finished = draftItem else { return }
                if isMeaningful(finished) {
                    document.add(finished)
                }
            }
    }

    private func handleDoubleTap(at location: CGPoint) {
        guard let hit = document.hitTestTopmost(at: location),
              case .text(let origin, let content, let hasPill) = hit.kind else {
            return
        }
        document.selectedID = hit.id
        activeTextDraft = ActiveTextDraft(
            existingItemID: hit.id,
            origin: origin,
            content: content,
            color: hit.color,
            weight: hit.weight,
            hasPillBackground: hasPill
        )
    }

    private func buildDraftItem(
        tool: AnnotationTool,
        start: CGPoint,
        current: CGPoint,
        existingDraft: AnnotationItem?,
        shiftHeld: Bool
    ) -> AnnotationItem? {
        switch tool {
        case .rectangle:
            let rect = constrainedRect(from: start, to: current, square: shiftHeld)
            return AnnotationItem(
                kind: .rectangle(rect: rect, highlightFill: highlightFillEnabled),
                color: activeColor,
                weight: activeWeight
            )
        case .ellipse:
            let rect = constrainedRect(from: start, to: current, square: shiftHeld)
            return AnnotationItem(
                kind: .ellipse(rect: rect),
                color: activeColor,
                weight: activeWeight
            )
        case .arrow:
            let end = shiftHeld ? snappedAnglePoint(from: start, to: current) : current
            return AnnotationItem(
                kind: .arrow(start: start, end: end),
                color: activeColor,
                weight: activeWeight
            )
        case .freehand:
            if shiftHeld {
                return AnnotationItem(
                    kind: .freehand(points: [start, snappedAnglePoint(from: start, to: current)]),
                    color: activeColor,
                    weight: activeWeight
                )
            }
            var points: [CGPoint] = []
            if case .freehand(let existing) = existingDraft?.kind {
                points = existing
            } else {
                points = [start]
            }
            if let last = points.last, hypot(current.x - last.x, current.y - last.y) >= 2.0 {
                points.append(current)
            }
            return AnnotationItem(
                kind: .freehand(points: points),
                color: activeColor,
                weight: activeWeight
            )
        case .counter:
            let distance = hypot(current.x - start.x, current.y - start.y)
            let target: CGPoint? = distance >= 16 ? current : nil
            return AnnotationItem(
                kind: .counter(number: document.nextCounterNumber, anchor: start, target: target),
                color: activeColor,
                weight: activeWeight
            )
        case .text:
            return nil
        case .redact:
            switch redactionGeometry {
            case .rectangle:
                let rect = constrainedRect(from: start, to: current, square: false)
                return AnnotationItem(
                    kind: .redaction(style: redactionStyle, rect: rect, brushPoints: []),
                    color: activeColor,
                    weight: activeWeight
                )
            case .brush:
                var points: [CGPoint] = []
                if case .redaction(_, _, let existing) = existingDraft?.kind {
                    points = existing
                } else {
                    points = [start]
                }
                if let last = points.last, hypot(current.x - last.x, current.y - last.y) >= 3.0 {
                    points.append(current)
                }
                return AnnotationItem(
                    kind: .redaction(style: redactionStyle, rect: nil, brushPoints: points),
                    color: activeColor,
                    weight: activeWeight
                )
            }
        }
    }

    private func isMeaningful(_ item: AnnotationItem) -> Bool {
        switch item.kind {
        case .rectangle(let rect, _), .ellipse(let rect):
            return rect.width >= 4 || rect.height >= 4
        case .arrow(let start, let end):
            return hypot(end.x - start.x, end.y - start.y) >= 6
        case .freehand(let points):
            return !points.isEmpty
        case .counter:
            return true
        case .text(_, let content, _):
            return !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .redaction(_, let rect, let points):
            if let rect { return rect.width >= 4 && rect.height >= 4 }
            return !points.isEmpty
        }
    }

    private func constrainedRect(from start: CGPoint, to end: CGPoint, square: Bool) -> CGRect {
        var dx = end.x - start.x
        var dy = end.y - start.y
        if square {
            let side = max(abs(dx), abs(dy))
            dx = dx >= 0 ? side : -side
            dy = dy >= 0 ? side : -side
        }
        return CGRect(
            x: min(start.x, start.x + dx),
            y: min(start.y, start.y + dy),
            width: abs(dx),
            height: abs(dy)
        )
    }

    private func snappedAnglePoint(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return end }
        let angle = atan2(dy, dx)
        let step = CGFloat.pi / 4
        let snapped = round(angle / step) * step
        return CGPoint(x: start.x + cos(snapped) * length, y: start.y + sin(snapped) * length)
    }

    private func clampPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(0, point.x), cropSize.width),
            y: min(max(0, point.y), cropSize.height)
        )
    }
}

/// Native AppKit single/multi-line inline text field supporting Chinese/Japanese IME marked text smoothly.
private struct InlineAnnotationTextEditor: NSViewRepresentable {
    @Binding var draft: ActiveTextDraft
    let maxWidth: CGFloat
    let onCommit: () -> Void

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineAnnotationTextEditor
        init(_ parent: InlineAnnotationTextEditor) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.draft.content = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onCommit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.draft.content = ""
                parent.onCommit()
                return true
            }
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = true
        field.bezelStyle = .roundedBezel
        field.focusRingType = .none
        field.placeholderString = "输入批注文字（⏎ 完成）"
        field.font = DS.Typography.editorNSFont
        field.textColor = DS.Color.editorNSTextColor
        field.delegate = context.coordinator
        field.stringValue = draft.content
        DispatchQueue.main.async {
            field.window?.makeFirstResponder(field)
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != draft.content {
            nsView.stringValue = draft.content
        }
        nsView.preferredMaxLayoutWidth = maxWidth
    }
}
