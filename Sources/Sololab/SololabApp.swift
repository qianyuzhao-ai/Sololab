import AppKit
import SwiftUI

final class SololabAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct SololabApp: App {
    @NSApplicationDelegateAdaptor(SololabAppDelegate.self) private var appDelegate
    @State private var store = WorkbenchStore()

    var body: some Scene {
        WindowGroup("Sololab") {
            WorkbenchRootView(store: store)
                .frame(minWidth: 1020, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1360, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Agent Session") {
                    _ = store.createSession()
                }
                .keyboardShortcut("n", modifiers: .command)
            }

            CommandMenu("Workbench") {
                Button("Command Palette") {
                    store.isCommandPalettePresented.toggle()
                }
                .keyboardShortcut("k", modifiers: .command)

                Divider()

                Button("Focus Mode") {
                    withAnimation(SololabMotion.fluid) {
                        store.layoutMode = .focus
                    }
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("Split Compare Mode") {
                    withAnimation(SololabMotion.fluid) {
                        store.layoutMode = .split
                    }
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("Mission Grid Mode") {
                    withAnimation(SololabMotion.fluid) {
                        store.layoutMode = .grid
                    }
                }
                .keyboardShortcut("3", modifiers: .command)

                Divider()

                Button("Toggle Sidebar") {
                    withAnimation(SololabMotion.fluid) {
                        store.isSidebarVisible.toggle()
                    }
                }
                .keyboardShortcut("\\", modifiers: .command)

                Button("Toggle Inspector") {
                    withAnimation(SololabMotion.fluid) {
                        store.isInspectorVisible.toggle()
                    }
                }
                .keyboardShortcut("i", modifiers: [.command, .option])

                Divider()

                Button("Run 3× Parallel Demo") {
                    withAnimation(SololabMotion.fluid) {
                        store.triggerParallelDemo()
                    }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Button("ACP CLI Registry…") {
                    store.isRegistrySheetPresented = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
