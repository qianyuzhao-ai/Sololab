import SwiftUI

struct Sidebar<Controls: View>: View {
    @Environment(\.colorScheme) private var currentAppearance
    @Bindable var store: WorkbenchStore
    @Binding var theme: ColorScheme?
    var searchFocus: FocusState<Bool>.Binding
    @ViewBuilder let controls: () -> Controls

    private var nextAppearanceIcon: String {
        currentAppearance == .light ? "moon" : "sun.max"
    }

    var body: some View {
        let results = store.results
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.xs) {
                Spacer()
                controls()
            }
            .padding(.trailing, DS.Space.lg)
            .frame(height: DS.Size.barTop)
            .background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))

            VStack(spacing: 0) {
                SearchField("搜索项目文件或会话", text: $store.query, shortcut: "⌘K", focus: searchFocus) {
                    if let first = results.first {
                        store.current = first
                        store.query = ""
                        searchFocus.wrappedValue = false
                    }
                }
            }
            .padding(.horizontal, DS.Space.lg)
            .padding(.bottom, DS.Space.md)

            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    ForEach(store.projects, id: \.self) { project in
                        let sessions = results.filter { $0.project == project }
                        if !sessions.isEmpty {
                            HStack(spacing: DS.Space.sm) {
                                Image(systemName: "folder")
                                Text(project)
                                    .font(DS.Typography.captionMedium)
                                Spacer()
                                Image(systemName: "arrow.triangle.branch")
                                Text("main")
                            }
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .padding(.horizontal, DS.Space.md)
                            .padding(.top, DS.Space.xl)
                            .padding(.bottom, DS.Space.xs)

                            ForEach(sessions) { chat in
                                SidebarRow(
                                    chat.title,
                                    selected: store.current.id == chat.id,
                                    action: {
                                        store.current = chat
                                        searchFocus.wrappedValue = false
                                    },
                                    leading: {
                                        AgentBadge(agent: chat.agent, isRunning: chat.running)
                                    },
                                    trailing: {
                                        HStack(spacing: DS.Space.xs) {
                                            if chat.waiting {
                                                Image(systemName: "hand.raised.fill")
                                                    .font(DS.Typography.caption)
                                                    .foregroundStyle(DS.Color.statusWarning)
                                                    .help("等待审批")
                                            }
                                            if chat.running {
                                                ProgressView().controlSize(.mini)
                                            }
                                        }
                                    }
                                )
                                .help(chat.agent.rawValue)
                            }
                        }
                    }
                    if results.isEmpty {
                        Text("没有匹配的会话")
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .padding(DS.Space.xl)
                    }
                }
                .padding(.horizontal, DS.Space.md)
            }

            HStack(spacing: DS.Space.sm) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                Text("Sololab")
                    .font(DS.Typography.controlSemibold)
                    .foregroundStyle(DS.Color.contentPrimary)
                Text("Preview")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
                Spacer()
                IconButton(nextAppearanceIcon, label: "切换外观") {
                    theme = currentAppearance == .light ? .dark : .light
                }
            }
            .padding(DS.Space.xl)
        }
    }
}
