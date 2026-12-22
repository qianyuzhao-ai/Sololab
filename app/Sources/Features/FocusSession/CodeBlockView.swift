import AppKit
import SwiftUI

struct CodeBlockView: View {
    let language: String
    let source: String
    var isClosed: Bool = true
    @State private var copied = false
    @State private var hovered = false

    private var displayLanguage: String {
        let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "text" : trimmed.lowercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Space.md) {
                Text(displayLanguage)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                if !isClosed {
                    Text("生成中…")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                }

                Spacer(minLength: DS.Space.md)

                HStack(spacing: 0) {
                    IconButton(copied ? "checkmark" : "doc.on.doc", label: copied ? "已复制代码" : "复制代码") {
                        copyCode()
                    }
                }
                .opacity(hovered || copied ? 1 : 0.45)
            }
            .padding(.horizontal, DS.Space.lg)
            .frame(height: DS.Size.controlSm)

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)
                .opacity(0.45)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(source.isEmpty && !isClosed ? " " : source)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineSpacing(DS.Typography.codeLineSpacing)
                    .textSelection(.enabled)
                    .padding(.horizontal, DS.Space.lg)
                    .padding(.vertical, DS.Space.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .onHover { hovered = $0 }
    }

    private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(source, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
