import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation
import SwiftUI

enum AnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case rectangle
    case ellipse
    case arrow
    case freehand
    case counter
    case text
    case redact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rectangle: "矩形框"
        case .ellipse: "椭圆"
        case .arrow: "箭头"
        case .freehand: "画笔"
        case .counter: "序号"
        case .text: "文字"
        case .redact: "打码"
        }
    }

    var systemImage: String {
        switch self {
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .arrow: "arrow.up.right"
        case .freehand: "scribble"
        case .counter: "1.circle"
        case .text: "textformat"
        case .redact: "checkerboard.rectangle"
        }
    }

    var shortcutDigit: String {
        switch self {
        case .rectangle: "1"
        case .ellipse: "2"
        case .arrow: "3"
        case .freehand: "4"
        case .counter: "5"
        case .text: "6"
        case .redact: "7"
        }
    }

    var usesColorPalette: Bool {
        self != .redact
    }
}

enum AnnotationStrokeWeight: String, CaseIterable, Identifiable, Sendable {
    case thin
    case medium
    case thick

    var id: String { rawValue }

    var title: String {
        switch self {
        case .thin: "细"
        case .medium: "中"
        case .thick: "粗"
        }
    }

    var strokeWidth: CGFloat {
        switch self {
        case .thin: 2
        case .medium: 4
        case .thick: 7
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .thin: 13
        case .medium: 16
        case .thick: 22
        }
    }

    var badgeDiameter: CGFloat {
        switch self {
        case .thin: 20
        case .medium: 24
        case .thick: 30
        }
    }

    var mosaicBlockPixels: CGFloat {
        switch self {
        case .thin: 8
        case .medium: 14
        case .thick: 22
        }
    }

    var blurRadiusPixels: CGFloat {
        switch self {
        case .thin: 8
        case .medium: 14
        case .thick: 22
        }
    }

    var brushRedactionWidth: CGFloat {
        switch self {
        case .thin: 14
        case .medium: 22
        case .thick: 34
        }
    }

    var indicatorDotSize: CGFloat {
        switch self {
        case .thin: 4
        case .medium: 7
        case .thick: 10
        }
    }
}

enum AnnotationPaletteColor: String, CaseIterable, Identifiable, Sendable {
    case red
    case orange
    case yellow
    case green
    case blue
    case white

    var id: String { rawValue }

    var title: String {
        switch self {
        case .red: "警示红"
        case .orange: "活力橙"
        case .yellow: "高亮黄"
        case .green: "翠绿"
        case .blue: "电光蓝"
        case .white: "纯白"
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .red: DS.Color.statusDanger
        case .orange: DS.Color.folderOrange
        case .yellow: DS.Color.folderYellow
        case .green: DS.Color.statusSuccess
        case .blue: DS.Color.ghostEdge
        case .white: DS.Color.captureHudInk
        }
    }

    var cgColor: CGColor {
        switch self {
        case .red: CGColor(srgbRed: 0.92, green: 0.24, blue: 0.24, alpha: 1)
        case .orange: CGColor(srgbRed: 0.94, green: 0.48, blue: 0.19, alpha: 1)
        case .yellow: CGColor(srgbRed: 0.95, green: 0.76, blue: 0.12, alpha: 1)
        case .green: CGColor(srgbRed: 0.16, green: 0.74, blue: 0.40, alpha: 1)
        case .blue: CGColor(srgbRed: 0.29, green: 0.42, blue: 0.96, alpha: 1)
        case .white: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        }
    }

    var contrastTextCGColor: CGColor {
        switch self {
        case .yellow, .white:
            return CGColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 1)
        default:
            return CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        }
    }
}

enum RedactionGeometryMode: String, CaseIterable, Identifiable, Sendable {
    case rectangle
    case brush

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rectangle: "框选"
        case .brush: "涂抹"
        }
    }
}

enum AnnotationKind: Equatable, Sendable {
    case rectangle(rect: CGRect, highlightFill: Bool)
    case ellipse(rect: CGRect)
    case arrow(start: CGPoint, end: CGPoint)
    case freehand(points: [CGPoint])
    case counter(number: Int, anchor: CGPoint, target: CGPoint?)
    case text(origin: CGPoint, content: String, hasPillBackground: Bool)
    case redaction(style: ScreenshotRedactionStyle, rect: CGRect?, brushPoints: [CGPoint])
}

struct AnnotationItem: Identifiable, Equatable, Sendable {
    let id: UUID
    var kind: AnnotationKind
    var color: AnnotationPaletteColor
    var weight: AnnotationStrokeWeight

    init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        color: AnnotationPaletteColor,
        weight: AnnotationStrokeWeight
    ) {
        self.id = id
        self.kind = kind
        self.color = color
        self.weight = weight
    }

    var isRedaction: Bool {
        if case .redaction = kind { return true }
        return false
    }

    var boundingBox: CGRect {
        switch kind {
        case .rectangle(let rect, _), .ellipse(let rect):
            return rect.standardized
        case .arrow(let start, let end):
            return CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            ).insetBy(dx: -8, dy: -8)
        case .freehand(let points):
            return Self.pointsBounds(points).insetBy(dx: -weight.strokeWidth, dy: -weight.strokeWidth)
        case .counter(_, let anchor, let target):
            let r = weight.badgeDiameter / 2
            var box = CGRect(x: anchor.x - r, y: anchor.y - r, width: r * 2, height: r * 2)
            if let target {
                box = box.union(CGRect(x: target.x - 4, y: target.y - 4, width: 8, height: 8))
            }
            return box
        case .text(let origin, let content, _):
            let approxSize = Self.estimatedTextSize(content: content, fontSize: weight.fontSize)
            return CGRect(origin: origin, size: approxSize).insetBy(dx: -8, dy: -4)
        case .redaction(_, let rect, let points):
            if let rect {
                return rect.standardized
            }
            let half = weight.brushRedactionWidth / 2
            return Self.pointsBounds(points).insetBy(dx: -half, dy: -half)
        }
    }

    func hitTest(_ point: CGPoint, tolerance: CGFloat = 10) -> Bool {
        switch kind {
        case .rectangle(let rect, let fill):
            let r = rect.standardized
            if fill {
                return r.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
            }
            let outer = r.insetBy(dx: -tolerance, dy: -tolerance)
            let inner = r.insetBy(dx: tolerance, dy: tolerance)
            return outer.contains(point) && (inner.isNull || inner.isEmpty || !inner.contains(point))
        case .ellipse(let rect):
            let r = rect.standardized
            guard r.width > 1, r.height > 1 else { return false }
            let dx = (point.x - r.midX) / (r.width / 2)
            let dy = (point.y - r.midY) / (r.height / 2)
            let norm = hypot(dx, dy)
            let tolRatio = tolerance / max(8, min(r.width, r.height) / 2)
            return abs(norm - 1.0) <= tolRatio
        case .arrow(let start, let end):
            return Self.distanceFromPoint(point, toSegmentStart: start, end: end) <= max(tolerance, weight.strokeWidth + 6)
        case .freehand(let points):
            return Self.hitPolyline(point, points: points, threshold: max(tolerance, weight.strokeWidth + 6))
        case .counter(_, let anchor, let target):
            if hypot(point.x - anchor.x, point.y - anchor.y) <= weight.badgeDiameter / 2 + tolerance / 2 {
                return true
            }
            if let target {
                return Self.distanceFromPoint(point, toSegmentStart: anchor, end: target) <= tolerance
            }
            return false
        case .text:
            return boundingBox.insetBy(dx: -4, dy: -4).contains(point)
        case .redaction(_, let rect, let points):
            if let rect {
                return rect.standardized.insetBy(dx: -4, dy: -4).contains(point)
            }
            return Self.hitPolyline(point, points: points, threshold: weight.brushRedactionWidth / 2 + 4)
        }
    }

    func translated(by delta: CGSize) -> AnnotationItem {
        var copy = self
        switch kind {
        case .rectangle(let rect, let fill):
            copy.kind = .rectangle(rect: rect.offsetBy(dx: delta.width, dy: delta.height), highlightFill: fill)
        case .ellipse(let rect):
            copy.kind = .ellipse(rect: rect.offsetBy(dx: delta.width, dy: delta.height))
        case .arrow(let start, let end):
            copy.kind = .arrow(
                start: CGPoint(x: start.x + delta.width, y: start.y + delta.height),
                end: CGPoint(x: end.x + delta.width, y: end.y + delta.height)
            )
        case .freehand(let points):
            copy.kind = .freehand(points: points.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) })
        case .counter(let number, let anchor, let target):
            copy.kind = .counter(
                number: number,
                anchor: CGPoint(x: anchor.x + delta.width, y: anchor.y + delta.height),
                target: target.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
            )
        case .text(let origin, let content, let hasPill):
            copy.kind = .text(
                origin: CGPoint(x: origin.x + delta.width, y: origin.y + delta.height),
                content: content,
                hasPillBackground: hasPill
            )
        case .redaction(let style, let rect, let points):
            copy.kind = .redaction(
                style: style,
                rect: rect?.offsetBy(dx: delta.width, dy: delta.height),
                brushPoints: points.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
            )
        }
        return copy
    }

    static func estimatedTextSize(content: String, fontSize: CGFloat) -> CGSize {
        let lines = content.components(separatedBy: .newlines)
        let font = CTFontCreateWithName("SFPro-Semibold" as CFString, fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        var maxWidth: CGFloat = 24
        for line in lines {
            let lineStr = line.isEmpty ? " " : line
            let attr = NSAttributedString(string: lineStr, attributes: attrs)
            let ctLine = CTLineCreateWithAttributedString(attr)
            let bounds = CTLineGetBoundsWithOptions(ctLine, [.useGlyphPathBounds])
            maxWidth = max(maxWidth, ceil(bounds.width) + 6)
        }
        let lineHeight = ceil(fontSize * 1.35)
        return CGSize(width: maxWidth, height: max(lineHeight, CGFloat(max(1, lines.count)) * lineHeight))
    }

    private static func pointsBounds(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func hitPolyline(_ point: CGPoint, points: [CGPoint], threshold: CGFloat) -> Bool {
        guard !points.isEmpty else { return false }
        if points.count == 1 {
            return hypot(point.x - points[0].x, point.y - points[0].y) <= threshold
        }
        for i in 0..<(points.count - 1) {
            if distanceFromPoint(point, toSegmentStart: points[i], end: points[i + 1]) <= threshold {
                return true
            }
        }
        return false
    }

    private static func distanceFromPoint(_ p: CGPoint, toSegmentStart a: CGPoint, end b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq <= 0.0001 {
            return hypot(p.x - a.x, p.y - a.y)
        }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }
}

@Observable @MainActor final class AnnotationDocument {
    private(set) var items: [AnnotationItem] = []
    var selectedID: UUID?

    private var undoStack: [[AnnotationItem]] = []
    private var redoStack: [[AnnotationItem]] = []

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    var hasRedactions: Bool {
        items.contains { $0.isRedaction }
    }

    var nextCounterNumber: Int {
        let maxExisting = items.reduce(0) { partial, item in
            if case .counter(let num, _, _) = item.kind {
                return max(partial, num)
            }
            return partial
        }
        return maxExisting + 1
    }

    var selectedItem: AnnotationItem? {
        guard let selectedID else { return nil }
        return items.first { $0.id == selectedID }
    }

    func commitMutation(_ mutate: () -> Void) {
        let snapshot = items
        mutate()
        if items != snapshot {
            undoStack.append(snapshot)
            redoStack.removeAll()
        }
    }

    func add(_ item: AnnotationItem, select: Bool = false) {
        commitMutation {
            items.append(item)
        }
        if select {
            selectedID = item.id
        }
    }

    func replaceItem(_ updated: AnnotationItem, recordUndo: Bool = true) {
        guard let index = items.firstIndex(where: { $0.id == updated.id }) else { return }
        if recordUndo {
            commitMutation {
                items[index] = updated
            }
        } else {
            items[index] = updated
        }
    }

    func pushUndoSnapshot(_ snapshot: [AnnotationItem]) {
        guard snapshot != items else { return }
        undoStack.append(snapshot)
        redoStack.removeAll()
    }

    func deleteSelected() {
        guard let selectedID else { return }
        commitMutation {
            items.removeAll { $0.id == selectedID }
        }
        self.selectedID = nil
    }

    func clearAll() {
        guard !items.isEmpty else { return }
        commitMutation {
            items.removeAll()
        }
        selectedID = nil
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(items)
        items = previous
        if let selectedID, !items.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(items)
        items = next
        if let selectedID, !items.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }

    func hitTestTopmost(at point: CGPoint) -> AnnotationItem? {
        for item in items.reversed() {
            if item.hitTest(point) {
                return item
            }
        }
        return nil
    }
}

// MARK: - Offscreen Retina Compositor (Irreversible Redaction + Vector Markup)

enum ScreenshotImageComposer {
    private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Renders `baseCrop` (physical Retina pixels) with either:
    /// - `includeMarkup == true`: irreversible redactions + all crisp vector markup (for export / attach / copy)
    /// - `includeMarkup == false`: irreversible redactions ONLY (Redaction-First for DeepSeek Flash translation)
    static func render(
        baseCrop: CGImage,
        cropLogicalSize: CGSize,
        items: [AnnotationItem],
        includeMarkup: Bool
    ) -> CGImage? {
        let pixelW = baseCrop.width
        let pixelH = baseCrop.height
        guard pixelW > 0, pixelH > 0, cropLogicalSize.width > 0, cropLogicalSize.height > 0 else {
            return nil
        }

        let scaleX = CGFloat(pixelW) / cropLogicalSize.width
        let scaleY = CGFloat(pixelH) / cropLogicalSize.height

        let redactions = items.filter(\.isRedaction)
        var workingImage = baseCrop

        // Step 1: Bake each redaction irreversibly into base pixels.
        if !redactions.isEmpty {
            workingImage = applyRedactions(
                to: workingImage,
                redactions: redactions,
                scaleX: scaleX,
                scaleY: scaleY
            ) ?? workingImage
        }

        let markupItems = includeMarkup ? items.filter { !$0.isRedaction } : []
        if markupItems.isEmpty {
            return workingImage
        }

        // Step 2: Render vector markup at native Retina scale in top-left logical coordinates.
        let colorSpace = workingImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return workingImage
        }

        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.draw(workingImage, in: CGRect(x: 0, y: 0, width: pixelW, height: pixelH))

        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(pixelH))
        ctx.scaleBy(x: scaleX, y: -scaleY)

        for item in markupItems {
            drawMarkupItem(item, in: ctx)
        }

        ctx.restoreGState()
        return ctx.makeImage() ?? workingImage
    }

    private static func applyRedactions(
        to image: CGImage,
        redactions: [AnnotationItem],
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> CGImage? {
        var current = CIImage(cgImage: image)
        let extent = current.extent
        let pixelW = Int(extent.width)
        let pixelH = Int(extent.height)
        let avgScale = (scaleX + scaleY) / 2

        for item in redactions {
            guard case .redaction(let style, let rect, let brushPoints) = item.kind else { continue }
            guard let maskCG = buildRedactionMask(
                pixelWidth: pixelW,
                pixelHeight: pixelH,
                rect: rect,
                brushPoints: brushPoints,
                brushLogicalWidth: item.weight.brushRedactionWidth,
                scaleX: scaleX,
                scaleY: scaleY
            ) else {
                continue
            }

            let filtered: CIImage
            switch style {
            case .mosaic:
                let filter = CIFilter.pixellate()
                filter.inputImage = current.clampedToExtent()
                filter.scale = Float(max(4, item.weight.mosaicBlockPixels * avgScale))
                filter.center = CGPoint(x: extent.midX, y: extent.midY)
                filtered = (filter.outputImage ?? current).cropped(to: extent)
            case .blur:
                let filter = CIFilter.gaussianBlur()
                filter.inputImage = current.clampedToExtent()
                filter.radius = Float(max(4, item.weight.blurRadiusPixels * avgScale))
                filtered = (filter.outputImage ?? current).cropped(to: extent)
            }

            let blend = CIFilter.blendWithMask()
            blend.inputImage = filtered
            blend.backgroundImage = current
            blend.maskImage = CIImage(cgImage: maskCG)
            if let output = blend.outputImage?.cropped(to: extent) {
                current = output
            }
        }

        return sharedCIContext.createCGImage(current, from: extent)
    }

    private static func buildRedactionMask(
        pixelWidth: Int,
        pixelHeight: Int,
        rect: CGRect?,
        brushPoints: [CGPoint],
        brushLogicalWidth: CGFloat,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> CGImage? {
        let graySpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: graySpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        // Flip to top-left logical coordinates so mask matches SwiftUI coordinates directly.
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: scaleX, y: -scaleY)

        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.setStrokeColor(gray: 1, alpha: 1)

        if let rect {
            let std = rect.standardized
            let path = CGPath(roundedRect: std, cornerWidth: 4, cornerHeight: 4, transform: nil)
            ctx.addPath(path)
            ctx.fillPath()
        } else if !brushPoints.isEmpty {
            ctx.setLineWidth(brushLogicalWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            if brushPoints.count == 1 {
                let p = brushPoints[0]
                let r = brushLogicalWidth / 2
                ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            } else {
                addSmoothedPath(points: brushPoints, to: ctx)
                ctx.strokePath()
            }
        }
        return ctx.makeImage()
    }

    static func drawMarkupItem(_ item: AnnotationItem, in ctx: CGContext) {
        let strokeColor = item.color.cgColor
        let lineWidth = item.weight.strokeWidth

        ctx.saveGState()
        defer { ctx.restoreGState() }

        switch item.kind {
        case .rectangle(let rect, let highlightFill):
            let std = rect.standardized
            let radius = min(4, min(std.width, std.height) / 4)
            let path = CGPath(roundedRect: std, cornerWidth: radius, cornerHeight: radius, transform: nil)
            if highlightFill, let translucent = strokeColor.copy(alpha: 0.14) {
                ctx.setFillColor(translucent)
                ctx.addPath(path)
                ctx.fillPath()
            }
            ctx.setStrokeColor(strokeColor)
            ctx.setLineWidth(lineWidth)
            ctx.addPath(path)
            ctx.strokePath()

        case .ellipse(let rect):
            let std = rect.standardized
            ctx.setStrokeColor(strokeColor)
            ctx.setLineWidth(lineWidth)
            ctx.strokeEllipse(in: std)

        case .arrow(let start, let end):
            let arrowPath = makeTaperedArrowCGPath(start: start, end: end, strokeWidth: lineWidth)
            ctx.setFillColor(strokeColor)
            ctx.addPath(arrowPath)
            ctx.fillPath()

        case .freehand(let points):
            guard !points.isEmpty else { return }
            ctx.setStrokeColor(strokeColor)
            ctx.setFillColor(strokeColor)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            if points.count == 1 {
                let r = lineWidth / 2
                ctx.fillEllipse(in: CGRect(x: points[0].x - r, y: points[0].y - r, width: r * 2, height: r * 2))
            } else {
                addSmoothedPath(points: points, to: ctx)
                ctx.strokePath()
            }

        case .counter(let number, let anchor, let target):
            let diameter = item.weight.badgeDiameter
            let radius = diameter / 2
            if let target, hypot(target.x - anchor.x, target.y - anchor.y) > radius + 4 {
                let pointerPath = makeTaperedArrowCGPath(start: anchor, end: target, strokeWidth: max(2, lineWidth * 0.75))
                ctx.setFillColor(strokeColor)
                ctx.addPath(pointerPath)
                ctx.fillPath()
            }
            let circleRect = CGRect(x: anchor.x - radius, y: anchor.y - radius, width: diameter, height: diameter)
            ctx.setFillColor(strokeColor)
            ctx.fillEllipse(in: circleRect)
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.9))
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: circleRect)

            drawCenteredText(
                "\(number)",
                at: anchor,
                fontSize: diameter * 0.56,
                textColor: item.color.contrastTextCGColor,
                in: ctx
            )

        case .text(let origin, let content, let hasPillBackground):
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            drawTextCallout(
                trimmed,
                origin: origin,
                fontSize: item.weight.fontSize,
                accentColor: strokeColor,
                contrastInk: item.color.contrastTextCGColor,
                hasPillBackground: hasPillBackground,
                in: ctx
            )

        case .redaction:
            break
        }
    }

    static func addSmoothedPath(points: [CGPoint], to ctx: CGContext) {
        guard let first = points.first else { return }
        ctx.move(to: first)
        if points.count == 2 {
            ctx.addLine(to: points[1])
            return
        }
        for i in 1..<(points.count - 1) {
            let mid = CGPoint(
                x: (points[i].x + points[i + 1].x) / 2,
                y: (points[i].y + points[i + 1].y) / 2
            )
            ctx.addQuadCurve(to: mid, control: points[i])
        }
        if let last = points.last {
            ctx.addLine(to: last)
        }
    }

    /// Builds a modern tapered arrow silhouette (slender tail, fuller neck, crisp arrowhead).
    static func makeTaperedArrowCGPath(start: CGPoint, end: CGPoint, strokeWidth: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 2 else { return path }

        let ux = dx / length
        let uy = dy / length
        let px = -uy
        let py = ux

        let headLength = min(length * 0.45, max(12, strokeWidth * 4.2))
        let headHalfWidth = max(6, strokeWidth * 2.15)
        let tailHalfWidth = max(1.0, strokeWidth * 0.35)
        let neckHalfWidth = max(1.8, strokeWidth * 0.72)

        let neckCenter = CGPoint(x: end.x - ux * headLength * 0.78, y: end.y - uy * headLength * 0.78)
        let headBase = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)

        let tailLeft = CGPoint(x: start.x + px * tailHalfWidth, y: start.y + py * tailHalfWidth)
        let tailRight = CGPoint(x: start.x - px * tailHalfWidth, y: start.y - py * tailHalfWidth)
        let neckLeft = CGPoint(x: neckCenter.x + px * neckHalfWidth, y: neckCenter.y + py * neckHalfWidth)
        let neckRight = CGPoint(x: neckCenter.x - px * neckHalfWidth, y: neckCenter.y - py * neckHalfWidth)
        let barbLeft = CGPoint(x: headBase.x + px * headHalfWidth, y: headBase.y + py * headHalfWidth)
        let barbRight = CGPoint(x: headBase.x - px * headHalfWidth, y: headBase.y - py * headHalfWidth)

        path.move(to: tailLeft)
        path.addLine(to: neckLeft)
        path.addLine(to: barbLeft)
        path.addLine(to: end)
        path.addLine(to: barbRight)
        path.addLine(to: neckRight)
        path.addLine(to: tailRight)
        path.closeSubpath()
        return path
    }

    private static func drawCenteredText(
        _ text: String,
        at center: CGPoint,
        fontSize: CGFloat,
        textColor: CGColor,
        in ctx: CGContext
    ) {
        let font = CTFontCreateWithName("SFPro-Bold" as CFString, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: textColor
        ]
        let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        ctx.saveGState()
        ctx.translateBy(x: center.x - width / 2, y: center.y + (ascent - descent) / 2)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func drawTextCallout(
        _ text: String,
        origin: CGPoint,
        fontSize: CGFloat,
        accentColor: CGColor,
        contrastInk: CGColor,
        hasPillBackground: Bool,
        in ctx: CGContext
    ) {
        let lines = text.components(separatedBy: .newlines)
        let font = CTFontCreateWithName("SFPro-Semibold" as CFString, fontSize, nil)
        let lineHeight = ceil(fontSize * 1.32)
        let padX: CGFloat = hasPillBackground ? 8 : 2
        let padY: CGFloat = hasPillBackground ? 4 : 2

        var ctLines: [(CTLine, CGFloat, CGFloat)] = []
        var maxWidth: CGFloat = 0

        let fgColor = hasPillBackground ? contrastInk : accentColor
        for raw in lines {
            let str = raw.isEmpty ? " " : raw
            let attrs: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: fgColor
            ]
            let attrStr = CFAttributedStringCreate(nil, str as CFString, attrs as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let w = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading))
            maxWidth = max(maxWidth, w)
            ctLines.append((ctLine, ascent, descent))
        }

        let boxRect = CGRect(
            x: origin.x,
            y: origin.y,
            width: maxWidth + padX * 2,
            height: CGFloat(ctLines.count) * lineHeight + padY * 2
        )

        if hasPillBackground {
            let bgPath = CGPath(roundedRect: boxRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.setFillColor(accentColor)
            ctx.addPath(bgPath)
            ctx.fillPath()
        }

        for (idx, entry) in ctLines.enumerated() {
            let baselineY = origin.y + padY + CGFloat(idx) * lineHeight + entry.1
            ctx.saveGState()
            if !hasPillBackground {
                ctx.setShadow(
                    offset: CGSize(width: 0, height: 1),
                    blur: 2.5,
                    color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.65)
                )
            }
            ctx.translateBy(x: origin.x + padX, y: baselineY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            CTLineDraw(entry.0, ctx)
            ctx.restoreGState()
        }
    }
}
