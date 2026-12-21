import SwiftUI

struct Sidebar<Controls: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var store: WorkbenchStore
    @Binding var theme: ColorScheme?
    var searchFocus: FocusState<Bool>.Binding
    @ViewBuilder let controls: () -> Controls

    var body: some View {
        let results = store.results
        VStack(spacing: 0) {
            HStack(spacing: 6) { Spacer(); controls() }
                .padding(.trailing, 11).frame(height: 58).background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
            SessionSearchField(query: $store.query, searchFocus: searchFocus) {
                if let first = results.first {
                    store.current = first
                    store.query = ""
                    searchFocus.wrappedValue = false
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(store.projects, id: \.self) { project in
                        let sessions = results.filter { $0.project == project }
                        if !sessions.isEmpty {
                            HStack(spacing: 7) {
                                Image(systemName: "folder")
                                Text(project).fontWeight(.semibold)
                                Spacer()
                                Image(systemName: "arrow.triangle.branch")
                                Text("main")
                            }
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.top, 24).padding(.bottom, 6)
                            ForEach(sessions) { chat in
                                ChatRow(chat: chat, selected: store.current.id == chat.id) {
                                    store.current = chat
                                    searchFocus.wrappedValue = false
                                }
                            }
                        }
                    }
                    if results.isEmpty { Text("没有匹配的会话").foregroundStyle(.secondary).padding() }
                }.padding(.horizontal, 10)
            }
            HStack(spacing: 7) {
                Image(systemName: "square.stack.3d.up.fill")
                Text("Sololab").fontWeight(.semibold)
                Text("Mock").font(.caption).foregroundStyle(.secondary)
                Spacer()
                IconButton(scheme == .dark ? "sun.max" : "moon", "切换外观") {
                    theme = scheme == .dark ? .light : .dark
                }
            }.padding(15)
        }
    }
}
