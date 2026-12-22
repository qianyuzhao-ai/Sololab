import SwiftUI

/// Template version of the launch ghost, with its terminal prompt punched out.
struct QuotaGhost: Shape {
    func path(in rect: CGRect) -> Path {
        var body = Path()
        body.addArc(center: CGPoint(x: 32, y: 32), radius: 32,
                    startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        body.addLine(to: CGPoint(x: 64, y: 63))
        for index in 0..<3 {
            let x = 64 - CGFloat(index) * 64 / 3
            let end = CGPoint(x: x - 64 / 3, y: index == 2 ? 63 : 69)
            body.addCurve(to: end, control1: CGPoint(x: x - 1, y: 79),
                          control2: CGPoint(x: end.x + 1, y: 79))
        }
        body.closeSubpath()
        var prompt = Path()
        prompt.move(to: CGPoint(x: 14, y: 23))
        prompt.addLine(to: CGPoint(x: 26, y: 31))
        prompt.addLine(to: CGPoint(x: 14, y: 39))
        prompt.move(to: CGPoint(x: 37, y: 32))
        prompt.addLine(to: CGPoint(x: 51, y: 32))
        body.addPath(prompt.strokedPath(StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round)))
        let scale = min(rect.width / 64, rect.height / 76)
        return body.applying(CGAffineTransform(translationX: rect.midX - scale * 32, y: rect.midY - scale * 38)
            .scaledBy(x: scale, y: scale))
    }

    @MainActor static func menuImage() -> NSImage? {
        let renderer = ImageRenderer(content: QuotaGhost()
            .fill(DS.Color.notchTop, style: FillStyle(eoFill: true))
            .frame(width: DS.Size.iconLg, height: DS.Size.swatchDot))
        renderer.scale = 2
        let image = renderer.nsImage
        image?.isTemplate = true
        return image
    }
}

private struct NotchOutline: Shape {
    let radius: CGFloat
    var extent: CGSize

    var animatableData: CGSize.AnimatableData {
        get { extent.animatableData }
        set { extent.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let shoulder = DS.Radius.lg
        let left = rect.midX - extent.width / 2
        let right = rect.midX + extent.width / 2
        let bottom = extent.height
        var path = Path()
        path.move(to: CGPoint(x: left - shoulder, y: 0))
        path.addQuadCurve(to: CGPoint(x: left, y: shoulder), control: CGPoint(x: left, y: 0))
        path.addLine(to: CGPoint(x: left, y: bottom - radius))
        path.addQuadCurve(to: CGPoint(x: left + radius, y: bottom), control: CGPoint(x: left, y: bottom))
        path.addLine(to: CGPoint(x: right - radius, y: bottom))
        path.addQuadCurve(to: CGPoint(x: right, y: bottom - radius), control: CGPoint(x: right, y: bottom))
        path.addLine(to: CGPoint(x: right, y: shoulder))
        path.addQuadCurve(to: CGPoint(x: right + shoulder, y: 0), control: CGPoint(x: right, y: 0))
        path.closeSubpath()
        return path
    }
}

@Observable @MainActor final class NotchPresentation {
    var visible = false
    var didExpand = false
}

struct QuotaNotch<Content: View>: View {
    let presentation: NotchPresentation
    let housing: CGSize
    let size: CGSize
    let pendantSide: CGFloat?
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let expanded = presentation.visible || reduced
        // Keep the chart layout fixed while the mask reveals it from the top center.
        let outline = NotchOutline(radius: pendantSide == nil ? DS.Radius.xxl : DS.Radius.lg,
                                   extent: expanded ? size : housing)
        ZStack(alignment: .top) {
            if let side = pendantSide {
                pendant
                    .rotationEffect(.degrees(expanded ? 0 : side * 32), anchor: .top)
                    .offset(x: side * size.width * 0.23,
                            y: expanded ? size.height - DS.Space.xs : -DS.Size.pendantDrop)
                    .animation(DS.Motion.resolved(DS.Motion.pendant, reduceMotion: reduced), value: expanded)
            }
            LinearGradient(colors: [DS.Color.notchTop,
                                    pendantSide == nil ? DS.Color.notchBottom : DS.Color.notchTop],
                           startPoint: UnitPoint(x: 0.5, y: 0.16), endPoint: .bottom)
                .overlay(alignment: .top) {
                    content()
                        .opacity(presentation.visible ? 1 : 0)
                }
                .frame(width: size.width + DS.Radius.lg * 2, height: size.height)
                .clipShape(outline)
                .overlay {
                    if pendantSide == nil {
                        outline.stroke(DS.Color.notchTrack, lineWidth: DS.Size.guideLineWidth / 2)
                            .mask(LinearGradient(colors: [DS.Color.notchTop.opacity(0), DS.Color.notchTop],
                                                 startPoint: .top, endPoint: .bottom))
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .opacity(reduced && !presentation.visible ? 0 : 1)
        .environment(\.colorScheme, .dark)
        .onAppear {
            withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
                presentation.visible = true
            } completion: {
                if presentation.visible { presentation.didExpand = true }
            }
        }
    }

    private var pendant: some View {
        VStack(spacing: 0) {
            Rectangle()
                .frame(width: DS.Size.guideLineWidth, height: DS.Size.iconLg)
            QuotaGhost()
                .fill(style: FillStyle(eoFill: true))
                .frame(width: DS.Size.pendantGhost, height: DS.Size.pendantGhost)
                .background {
                    Circle().fill(DS.Color.ghostHighlight)
                        .frame(width: DS.Size.iconLg, height: DS.Size.iconLg)
                }
        }
        .foregroundStyle(DS.Color.notchTop)
        .dsShadow(DS.Shadow.canvas)
        .accessibilityHidden(true)
    }
}
