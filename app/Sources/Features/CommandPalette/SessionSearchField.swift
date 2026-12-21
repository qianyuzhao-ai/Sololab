import SwiftUI

struct SessionSearchField: View {
    @Binding var query: String
    var searchFocus: FocusState<Bool>.Binding
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
            TextField("搜索会话", text: $query).textFieldStyle(.plain).focused(searchFocus)
                .onSubmit(submit)
            if query.isEmpty { Text("⌘K").font(.caption) }
            else { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain) }
        }
        .foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: 33)
        .background(.primary.opacity(0.045), in: .rect(cornerRadius: 9)).padding(.horizontal, 14)
    }
}
