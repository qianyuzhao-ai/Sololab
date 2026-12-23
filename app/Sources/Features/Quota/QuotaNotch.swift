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

struct QuotaNotch<Content: View>: View {
    let presentation: NotchPresentation
    let housing: CGSize
    let size: CGSize
    let pendantSide: CGFloat?
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let expanded = presentation.visible || reduced
        ZStack(alignment: .top) {
            if let side = pendantSide {
                pendant
                    .rotationEffect(.degrees(expanded ? 0 : side * 32), anchor: .top)
                    .offset(x: side * size.width * 0.23,
                            y: expanded ? size.height - DS.Space.xs : -DS.Size.pendantDrop)
                    .animation(DS.Motion.resolved(DS.Motion.pendant, reduceMotion: reduced), value: expanded)
            }
            NotchShell(
                presentation: presentation,
                housing: housing,
                size: size,
                bottomRadius: pendantSide == nil ? DS.Radius.xxl : DS.Radius.lg,
                solidTop: pendantSide != nil,
                content: content
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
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
