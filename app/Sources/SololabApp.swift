import SwiftUI

@main struct SololabApp: App {
    @State private var store = WorkbenchStore(chats: Samples.chats())
    private let engine = PreviewMockEngine()

    var body: some Scene {
        Window("Sololab", id: "workbench") {
            Workbench(store: store, engine: engine)
        }
            .defaultSize(width: 1180, height: 800)
            .windowStyle(.hiddenTitleBar)
            .windowToolbarStyle(.unifiedCompact)
    }
}
