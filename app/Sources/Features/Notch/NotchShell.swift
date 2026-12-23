import AppKit
import SwiftUI

struct NotchOutline: Shape {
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

final class NotchWindowPanel: NSPanel {
    var allowsKeyFocus = true
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func cancelOperation(_ sender: Any?) { onEscape?() }

    static func makeFloatingPanel(allowsKeyFocus: Bool) -> NotchWindowPanel {
        let panel = NotchWindowPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.allowsKeyFocus = allowsKeyFocus
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.appearance = NSAppearance(named: .darkAqua)
        return panel
    }
}

final class NotchHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct NotchScreenGeometry {
    let screen: NSScreen
    let housing: CGRect

    @MainActor static func detectNotchedScreens() -> [NotchScreenGeometry] {
        NSScreen.screens.compactMap { screen in
            guard let left = screen.auxiliaryTopLeftArea,
                  let right = screen.auxiliaryTopRightArea,
                  right.minX > left.maxX,
                  screen.safeAreaInsets.top > 0 else {
                return nil
            }
            let rect = CGRect(
                x: left.maxX,
                y: screen.frame.maxY - screen.safeAreaInsets.top,
                width: right.minX - left.maxX,
                height: screen.safeAreaInsets.top
            )
            return NotchScreenGeometry(screen: screen, housing: rect)
        }
    }

    @MainActor static func housingSize(for screen: NSScreen) -> CGSize {
        if let match = detectNotchedScreens().first(where: { $0.screen == screen }) {
            return match.housing.size
        }
        return CGSize(width: DS.Size.pendantWidth, height: max(NSStatusBar.system.thickness, 24))
    }

    @MainActor static func targetScreenForActiveWindow() -> NSScreen? {
        if let app = NSApp {
            if let keyScreen = app.keyWindow?.screen {
                return keyScreen
            }
            if let mainWindowScreen = app.mainWindow?.screen {
                return mainWindowScreen
            }
        }
        let mouse = NSEvent.mouseLocation
        if let mouseScreen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return mouseScreen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }
}

struct NotchShell<Content: View>: View {
    let presentation: NotchPresentation
    let housing: CGSize
    let size: CGSize
    let bottomRadius: CGFloat
    let solidTop: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(
        presentation: NotchPresentation,
        housing: CGSize,
        size: CGSize,
        bottomRadius: CGFloat = DS.Radius.xxl,
        solidTop: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.presentation = presentation
        self.housing = housing
        self.size = size
        self.bottomRadius = bottomRadius
        self.solidTop = solidTop
        self.content = content
    }

    var body: some View {
        let expanded = presentation.visible || reduced
        let outline = NotchOutline(radius: bottomRadius, extent: expanded ? size : housing)

        LinearGradient(
            colors: [DS.Color.notchTop, solidTop ? DS.Color.notchTop : DS.Color.notchBottom],
            startPoint: UnitPoint(x: 0.5, y: 0.16),
            endPoint: .bottom
        )
        .overlay(alignment: .top) {
            content()
                .opacity(presentation.visible ? 1 : 0)
        }
        .frame(width: size.width + DS.Radius.lg * 2, height: size.height)
        .clipShape(outline)
        .overlay {
            if !solidTop {
                outline.stroke(DS.Color.notchTrack, lineWidth: DS.Size.guideLineWidth / 2)
                    .mask(
                        LinearGradient(
                            colors: [DS.Color.notchTop.opacity(0), DS.Color.notchTop],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
        }
        .opacity(reduced && !presentation.visible ? 0 : 1)
        .environment(\.colorScheme, .dark)
        .onAppear {
            withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduced)) {
                presentation.visible = true
            } completion: {
                if presentation.visible {
                    presentation.didExpand = true
                }
            }
        }
    }
}
