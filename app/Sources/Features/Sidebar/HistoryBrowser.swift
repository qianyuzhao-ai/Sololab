import SololabCore
import SwiftUI

struct HistoryBrowser: View {
    @Environment(\.dismiss) private var dismiss
    let engine: RustCoreEngineClient
    @State private var query = ""
    @State private var entries: [HistoryEntry] = []
    @State private var loading = false
    @State private var failure: String?
    @State private var refresh = UUID()
    @State private var selection: HistoryEntry?

    private var results: [HistoryEntry] {
        entries.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                || $0.native.cwd.localizedCaseInsensitiveContains(query)
                || $0.native.sessionId.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: DS.Space.md) {
            HStack(spacing: DS.Space.sm) {
                Text("Antigravity 会话历史").font(DS.Typography.controlSemibold)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                IconButton("arrow.clockwise", label: "刷新历史") {
                    selection = nil
                    refresh = UUID()
                }
                ActionButton("完成", variant: .secondary) { dismiss() }
            }
            SearchField("搜索标题、目录或会话 ID", text: $query)
            if let failure { Text(failure).font(DS.Typography.control) }
            List(results, id: \.native.sessionId) { entry in
                Button {
                    selection = entry
                    refresh = UUID()
                } label: {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text(entry.title).font(DS.Typography.controlMedium).lineLimit(1)
                        Text(entry.native.cwd).font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentSecondary).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .disabled(loading)
            .overlay {
                if results.isEmpty && !loading && failure == nil { Text("未找到会话") }
            }
        }
        .padding(DS.Space.xl)
        .frame(width: DS.Size.readingMaxWidth, height: DS.Size.sidebarMaxWidth)
        .task(id: refresh) {
            loading = true
            failure = nil
            defer { if !Task.isCancelled { loading = false } }
            do {
                if let selection {
                    try await engine.openHistory(selection)
                    if !Task.isCancelled { dismiss() }
                } else {
                    let items = try await engine.history()
                    if !Task.isCancelled { entries = items }
                }
            } catch {
                if !Task.isCancelled { failure = String(describing: error) }
            }
        }
    }
}
