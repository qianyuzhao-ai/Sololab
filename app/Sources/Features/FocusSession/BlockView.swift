import SwiftUI

struct BlockView: View {
    let block: Block
    let answer: (String) -> Void
    @State private var expanded = false
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch block {
        case let .prompt(text, files):
            VStack(alignment: .leading, spacing: 9) {
                ForEach(files, id: \.self) { file in
                    Label(file, systemImage: "doc.text").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Text(text).textSelection(.enabled).lineSpacing(5)
            }.font(.system(size: 14)).padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.042), in: .rect(cornerRadius: 14))
                .padding(.vertical, 15)
        case let .activity(icon, title, duration, detail):
            Button {
                withAnimation(reduceMotion ? nil : WorkbenchStyle.detailMotion) { expanded.toggle() }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: icon).frame(width: 16)
                    Text(title)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .medium))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer()
                    Text(duration).monospacedDigit().font(.caption)
                }.foregroundStyle(.secondary).frame(height: 27).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                Text(detail).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.035), in: .rect(cornerRadius: 8))
                    .padding(.leading, 24).padding(.vertical, 6)
            }
        case let .prose(text):
            Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
                .font(.system(size: 14)).lineSpacing(6).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 17)
        case let .code(language, source):
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(language).font(.system(size: 12, weight: .medium))
                    Spacer()
                    IconButton(copied ? "checkmark" : "doc.on.doc", "复制代码") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(source, forType: .string)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                }.foregroundStyle(.secondary)
                Text(source).font(.system(size: 13, design: .monospaced)).lineSpacing(4).textSelection(.enabled)
            }.padding(.horizontal, 16).padding(.top, 7).padding(.bottom, 16)
                .background(.primary.opacity(0.041), in: .rect(cornerRadius: 12)).padding(.top, 15)
        case let .question(title, choices):
            VStack(alignment: .leading, spacing: 14) {
                Label(title, systemImage: "hand.raised").fontWeight(.medium)
                HStack {
                    ForEach(choices, id: \.self) { choice in
                        Button(choice) { answer(choice) }.buttonStyle(.bordered)
                    }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
                .overlay(alignment: .leading) { Capsule().fill(.orange).frame(width: 3).padding(.vertical, 12) }
                .padding(.top, 18)
        case let .note(text):
            Text(text).font(.callout).foregroundStyle(.secondary).padding(.top, 14)
        }
    }
}
