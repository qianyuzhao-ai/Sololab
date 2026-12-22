import SwiftUI

struct BlockView: View {
    let block: Block
    let answer: (String) -> Void
    @State private var expanded = false
    @State private var copied = false
    @State private var activityHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch block {
        case let .prompt(text, files):
            VStack(alignment: .leading, spacing: DS.Space.md) {
                if !files.isEmpty {
                    HStack(spacing: DS.Space.sm) {
                        ForEach(files, id: \.self) { file in
                            ContextPill(file, systemImage: "doc.text")
                        }
                    }
                }
                Text(text)
                    .font(DS.Typography.bodyReading)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                    .textSelection(.enabled)
            }
            .padding(DS.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
            .padding(.vertical, DS.Space.lg)

        case let .tool(item):
            HStack(spacing: DS.Space.md) {
                Image(systemName: item.symbolName)
                    .font(DS.Typography.caption)
                    .frame(width: DS.Size.iconLg)
                Text(item.title)
                    .font(DS.Typography.control)
                Spacer()
            }
            .foregroundStyle(DS.Color.contentSecondary)
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlSm)

        case let .thought(text):
            Text(text)
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentSecondary)
                .padding(.top, DS.Space.sm)

        case let .plan(snapshot):
            Text(snapshot.markdown ?? snapshot.entries.map(\.content).joined(separator: "\n"))
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentPrimary)
                .padding(.top, DS.Space.sm)

        case let .decisionRecord(receipt):
            Text("\(receipt.title) · \(receipt.choice ?? "已取消")")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .padding(.top, DS.Space.sm)

        case let .prose(text):
            Text(
                (try? AttributedString(
                    markdown: text,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                )) ?? AttributedString(text)
            )
            .font(DS.Typography.bodyReading)
            .foregroundStyle(DS.Color.contentPrimary)
            .lineSpacing(DS.Typography.bodyReadingLineSpacing)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, DS.Space.xl)

        case let .code(language, source):
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                HStack(spacing: DS.Space.md) {
                    Text(language)
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentSecondary)
                    Spacer()
                    IconButton(copied ? "checkmark" : "doc.on.doc", label: "复制代码") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(source, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                }
                Text(source)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineSpacing(DS.Typography.codeLineSpacing)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, DS.Space.xl)
            .padding(.top, DS.Space.md)
            .padding(.bottom, DS.Space.xl)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
            .padding(.top, DS.Space.lg)

        case let .pendingDecision(decision):
            VStack(alignment: .leading, spacing: DS.Space.lg) {
                HStack(spacing: DS.Space.md) {
                    Image(systemName: "hand.raised.fill")
                        .font(DS.Typography.controlMedium)
                        .foregroundStyle(DS.Color.statusWarning)
                    Text(decision.title)
                        .font(DS.Typography.controlSemibold)
                        .foregroundStyle(DS.Color.contentPrimary)
                }
                GlassEffectContainer(spacing: DS.Space.md) {
                    HStack(spacing: DS.Space.md) {
                        ForEach(Array(decision.choices.enumerated()), id: \.offset) { index, choice in
                            ActionButton(choice, variant: index == 0 ? .primary : .secondary) {
                                answer(choice)
                            }
                        }
                    }
                }
            }
            .padding(DS.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
            )
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(DS.Color.statusWarning)
                    .frame(width: DS.Size.accentBarWidth)
                    .padding(.vertical, DS.Space.lg)
            }
            .dsShadow(DS.Shadow.floating)
            .padding(.top, DS.Space.xl)

        case let .note(text):
            Text(text)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .padding(.top, DS.Space.lg)
        }
    }
}
