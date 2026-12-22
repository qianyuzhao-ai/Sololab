import SwiftUI

@main struct SololabApp: App {
    private let store: WorkbenchStore
    private let engine: RustCoreEngineClient

    init() {
        let workspace = WorkbenchStore.openWorkspace(
            at: URL.applicationSupportDirectory.appending(path: "Sololab/sololab.db"),
            legacy: UserDefaults(suiteName: "dev.sololab.swift.preview")
        )
        store = workspace
        engine = RustCoreEngineClient(store: workspace)
        // SwiftPM launches a bare executable without the app bundle's activation policy.
        if Bundle.main.bundleIdentifier == nil {
            NSApplication.shared.setActivationPolicy(.regular)
        }
    }

    var body: some Scene {
        Window("Sololab", id: "workbench") {
            Workbench(store: store, engine: engine)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    engine.shutdown()
                }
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
