import SwiftUI

@main struct SololabApp: App {
    @State private var store = Samples.store(
        sidebarDefaults: UserDefaults(suiteName: "dev.sololab.swift.preview")
    )
    private let engine = PreviewMockEngine()

    init() {
        // SwiftPM launches a bare executable without the app bundle's activation policy.
        if Bundle.main.bundleIdentifier == nil {
            NSApplication.shared.setActivationPolicy(.regular)
        }
    }

    var body: some Scene {
        Window("Sololab", id: "workbench") {
            Workbench(store: store, engine: engine)
                .windowFullScreenBehavior(.enabled)
                .windowToolbarFullScreenVisibility(.onHover)
                // Keep the native title bar at unified height while Workbench draws its controls.
                .toolbar {
                    ToolbarSpacer(.flexible, placement: .principal)
                }
                .toolbar(removing: .title)
                .toolbarVisibility(.visible, for: .windowToolbar)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
            .defaultSize(width: 1180, height: 800)
            .windowToolbarStyle(.unified)
    }
}
