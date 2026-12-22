import AppKit
import SwiftUI

private final class QuotaWindowPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    var onEscape: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

private final class QuotaHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class QuotaController: NSObject {
    private let store: WorkbenchStore
    private let model: QuotaModel
    private var status: NSStatusItem?
    private var monitors: [Any] = []
    private var screens: [(screen: NSScreen, housing: CGRect)] = []
    private var openSettings: (() -> Void)?
    private lazy var panel = QuotaWindowPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                          backing: .buffered, defer: true)
    private var presentation: NotchPresentation?
    private var showingDetails = false
    private var pendingHide: Task<Void, Never>?

    init(store: WorkbenchStore, engine: RustCoreEngineClient) {
        self.store = store
        model = QuotaModel(engine: engine)
        super.init()
    }

    func start(openSettings: @escaping () -> Void) {
        self.openSettings = openSettings
        guard status == nil else { return }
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
        panel.onEscape = { [weak self] in self?.dismiss() }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status = item
        item.button?.image = QuotaGhost.menuImage()
        item.button?.toolTip = "SoloLab · 剩余额度"
        item.button?.setAccessibilityLabel("SoloLab 剩余额度")
        item.button?.target = self
        item.button?.action = #selector(toggleFromMenu)
        NotificationCenter.default.addObserver(self, selector: #selector(updateScreens),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        updateScreens()
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let status { NSStatusBar.system.removeStatusItem(status) }
        status = nil
        openSettings = nil
        clearPanel()
    }

    @objc private func updateScreens() {
        clearPanel()
        screens = NSScreen.screens.compactMap { screen in
            guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
                  right.minX > left.maxX, screen.safeAreaInsets.top > 0 else { return nil }
            return (screen, CGRect(x: left.maxX, y: screen.frame.maxY - screen.safeAreaInsets.top,
                                   width: right.minX - left.maxX, height: screen.safeAreaInsets.top))
        }
        monitors.forEach(NSEvent.removeMonitor)
        var mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if !screens.isEmpty { mask.insert(.mouseMoved) }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
                self?.handle(event, local: false)
            },
            NSEvent.addLocalMonitorForEvents(matching: mask.union(.keyDown)) { [weak self] event in
                if event.type == .keyDown {
                    if event.keyCode == 53, self?.showingDetails == true {
                        self?.dismiss()
                        return nil
                    }
                    return event
                }
                self?.handle(event, local: true)
                return event
            }
        ].compactMap { $0 }
    }

    private func handle(_ event: NSEvent, local: Bool) {
        if event.type != .mouseMoved {
            guard presentation != nil else { return }
            if local && (event.window === panel || event.window === status?.button?.window) { return }
            dismiss()
            return
        }
        pointerMoved(to: NSEvent.mouseLocation)
    }

    func pointerMoved(to point: CGPoint) {
        guard !showingDetails else { return }
        // CGRect.contains excludes maxY, where the pointer rests against the top edge.
        func hit(_ frame: CGRect) -> Bool {
            (frame.minX...frame.maxX).contains(point.x) && (frame.minY...frame.maxY).contains(point.y)
        }
        if presentation != nil && hit(panel.frame) {
            pendingHide?.cancel()
            pendingHide = nil
        } else if let (screen, housing) = screens.first(where: { hit($0.housing) }) {
            showPendant(screen, housing: housing, side: point.x < housing.midX ? 1 : -1)
        } else if presentation != nil && pendingHide == nil {
            pendingHide = Task { [weak self] in
                try? await Task.sleep(for: .seconds(DS.Motion.pressResponse / 2))
                if !Task.isCancelled { self?.dismiss() }
            }
        }
    }

    @objc private func toggleFromMenu() {
        if showingDetails {
            dismiss()
        } else if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                    ?? status?.button?.window?.screen ?? NSScreen.main {
            showDetails(on: screen)
        }
    }

    private func showPendant(_ screen: NSScreen, housing: CGRect, side: CGFloat) {
        let size = CGSize(width: max(DS.Size.pendantWidth, housing.width + DS.Space.xl),
                          height: max(DS.Size.pendantHeight, housing.height + DS.Space.md))
        let state = NotchPresentation()
        let view = QuotaNotch(presentation: state, housing: housing.size, size: size, pendantSide: side) {
            EmptyView()
        }
        .contentShape(Rectangle())
        .onTapGesture { [weak self] in self?.showDetails(on: screen) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("打开剩余额度")
        .accessibilityAddTraits(.isButton)
        present(view, state: state, size: size, screen: screen, details: false)
    }

    private func showDetails(on screen: NSScreen) {
        let size = CGSize(width: DS.Size.quotaWidth, height: DS.Size.quotaHeight)
        let housing = screens.first { $0.screen == screen }?.housing.size
            ?? CGSize(width: DS.Size.pendantWidth, height: NSStatusBar.system.thickness)
        let state = NotchPresentation()
        let view = QuotaNotch(presentation: state, housing: housing, size: size, pendantSide: nil) { [store, model, weak self] in
            QuotaPanel(store: store, model: model, presentation: state, openSettings: { [weak self] in
                self?.dismiss()
                NSApp.activate()
                self?.openSettings?()
            }, close: { [weak self] in self?.dismiss() })
        }
        present(view, state: state, size: size, screen: screen, details: true)
    }

    private func present<V: View>(_ view: V, state: NotchPresentation, size: CGSize, screen: NSScreen, details: Bool) {
        pendingHide?.cancel()
        pendingHide = nil
        showingDetails = details
        presentation = state
        panel.ignoresMouseEvents = false
        let host = QuotaHost(rootView: view)
        host.sizingOptions = []
        host.safeAreaRegions = []
        let width = size.width + DS.Radius.lg * 2
        let height = size.height + (details ? 0 : DS.Size.pendantDrop)
        // Mount details at their final bounds so the hover panel's smaller frame
        // cannot become the starting layout for the SwiftUI spring.
        if details && panel.isVisible {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panel.setFrame(CGRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height,
                              width: width, height: height), display: false)
        panel.contentView = host
        if details { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
    }

    private func dismiss() {
        guard let state = presentation else { return }
        presentation = nil
        showingDetails = false
        pendingHide?.cancel()
        pendingHide = nil
        state.didExpand = false
        panel.ignoresMouseEvents = true
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced)) {
            state.visible = false
        } completion: { [weak self] in
            if self?.presentation == nil { self?.clearPanel() }
        }
    }

    private func clearPanel() {
        pendingHide?.cancel()
        pendingHide = nil
        presentation = nil
        showingDetails = false
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

struct QuotaMenu: ViewModifier {
    let controller: QuotaController
    @Binding var selection: SettingsSection
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.onAppear {
            controller.start { [openSettings, $selection] in
                $selection.wrappedValue = .usage
                openSettings()
            }
        }
    }
}
