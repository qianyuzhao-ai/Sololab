import AppKit
import SwiftUI

struct RightSidebarView: View {
    let store: WorkbenchStore
    let chat: Conversation
    let settings: AppSettings
    @Bindable var controller: RightSidebarController
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var selectionFocused: Bool

    private var context: InspectorWorkspace {
        let folder = chat.project.flatMap { name in store.workspaceProjects.first { $0.name == name } }
        return InspectorWorkspace(chatID: chat.id, path: store.resolvedWorkspacePath(for: chat),
                                  missing: folder?.directoryMissing == true)
    }

    var body: some View {
        let key = SessionInspectorCache.Key(chat: chat, root: context.path)
        GeometryReader { proxy in
            VStack(spacing: 0) {
                tabs
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                if let notice = controller.notice {
                    Text(notice)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .padding(DS.Space.md)
                }
                if let selection = controller.selection {
                    RightSidebarPreviewView(item: selection, controller: controller, chat: chat,
                                            maxHeight: proxy.size.height * 0.6)
                        .transition(reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: controller.selection == nil)
        }
        .clipped()
        .focusable()
        .focusEffectDisabled()
        .focused($selectionFocused)
        .onKeyPress(.space) {
            guard controller.selection != nil, !(NSApp.keyWindow?.firstResponder is NSTextView) else { return .ignored }
            controller.showingReader = true
            return .handled
        }
        .onChange(of: controller.selection) { _, selected in
            if selected != nil && !controller.showingReader { selectionFocused = true }
        }
        .onChange(of: context, initial: true) { _, value in
            controller.bind(value, tab: settings.rightSidebarTab, hidden: settings.showHiddenWorkspaceFiles,
                            active: NSApp.isActive)
        }
        .task(id: key) { await controller.updateSession(chat, key: key) }
        .onChange(of: settings.rightSidebarTab) { _, tab in controller.selectTab(tab) }
        .onChange(of: settings.showHiddenWorkspaceFiles) { _, value in controller.setHidden(value) }
        .onChange(of: chat.running) { running, now in if running && !now { controller.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if settings.isRightSidebarPresented { controller.setActive(true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            controller.setActive(false)
        }
        .onDisappear { controller.close() }
        .sheet(isPresented: $controller.showingReader, onDismiss: { controller.readerDismissed(chat: chat) }) {
            WorkspacePreviewSheet(controller: controller, chat: chat)
        }
        .accessibilityIdentifier("workspace-inspector")
    }

    @ViewBuilder private var content: some View {
        switch settings.rightSidebarTab {
        case .changes: RightSidebarChangesTabView(controller: controller, chat: chat, store: store)
        case .files: RightSidebarFilesTabView(controller: controller, chat: chat, store: store, settings: settings)
        case .outline:
            RightSidebarOutlineTabView(outline: controller.session.outline, navigation: controller.navigation,
                                       openPlan: controller.showPlan, jump: controller.navigation.go)
        }
    }

    private var tabs: some View {
        HStack(spacing: DS.Space.xxs) {
            ForEach(RightSidebarTab.allCases, id: \.self) { tab in
                let selected = settings.rightSidebarTab == tab
                Button {
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced)) {
                        settings.rightSidebarTab = tab
                    }
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        Text(tab.title)
                            .font(selected ? DS.Typography.controlSemibold : DS.Typography.control)
                            .foregroundStyle(selected ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                        if tab == .changes && controller.count > 0 {
                            Text("\(controller.count)")
                                .monospacedDigit()
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentSecondary)
                        } else if tab == .outline && controller.session.outline.hasActivity {
                            InspectorDot(color: DS.Color.accent, label: "有正在进行的任务")
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: DS.Size.controlSm)
                    .contentShape(Rectangle())
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                .fill(DS.Color.surfaceRaised)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("inspector-tab-" + tab.rawValue)
            }
        }
        .padding(DS.Space.xxs)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm))
        .padding(.horizontal, DS.Space.md)
        .frame(height: DS.Size.barTop)
    }
}
