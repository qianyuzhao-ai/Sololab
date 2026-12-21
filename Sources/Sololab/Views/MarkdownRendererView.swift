import AppKit
import SwiftUI

struct MarkdownRendererView: View {
    let text: String

    private var blocks: [MarkdownBlock] {
        MarkdownParser.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                switch block.kind {
                case .heading(let level, let content):
                    inlineMarkdownText(content)
                        .font(.system(size: level <= 2 ? 15.5 : 14, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(SololabPalette.inkPrimary)
                        .padding(.top, 4)

                case .paragraph(let content):
                    inlineMarkdownText(content)
                        .font(SololabType.body)
                        .lineSpacing(4)
                        .foregroundStyle(SololabPalette.inkPrimary)

                case .bullet(let content):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(SololabPalette.inkTertiary)
                            .frame(width: 4.5, height: 4.5)
                            .offset(y: -2)
                        inlineMarkdownText(content)
                            .font(SololabType.body)
                            .lineSpacing(4)
                            .foregroundStyle(SololabPalette.inkPrimary)
                    }

                case .numbered(let marker, let content):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(marker)
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(SololabPalette.inkTertiary)
                            .frame(minWidth: 16, alignment: .trailing)
                        inlineMarkdownText(content)
                            .font(SololabType.body)
                            .lineSpacing(4)
                            .foregroundStyle(SololabPalette.inkPrimary)
                    }

                case .codeBlock(let language, let code):
                    CodeBlockCard(language: language, code: code)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func inlineMarkdownText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

// MARK: - Code Block with Animated Copy Feedback

private struct CodeBlockCard: View {
    let language: String
    let code: String

    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.isEmpty ? "code" : language)
                    .font(SololabType.micro)
                    .foregroundStyle(SololabPalette.inkTertiary)
                    .textCase(.uppercase)
                    .tracking(0.5)

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                        copied = true
                    }
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        await MainActor.run {
                            withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                                copied = false
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(copied ? "Copied" : "Copy")
                            .font(SololabType.micro)
                    }
                    .foregroundStyle(copied ? SololabPalette.statusSuccess : SololabPalette.inkSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 6))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(SololabPalette.surfaceSubtle.opacity(0.6))

            Divider()
                .overlay(SololabPalette.hairline)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(SololabType.mono)
                    .lineSpacing(3.5)
                    .foregroundStyle(SololabPalette.inkPrimary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: SololabMetrics.innerRadius, style: .continuous)
                .fill(SololabPalette.codeBlockBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: SololabMetrics.innerRadius, style: .continuous)
                        .strokeBorder(SololabPalette.hairline, lineWidth: 1)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: SololabMetrics.innerRadius, style: .continuous))
    }
}

// MARK: - Lightweight Block Parser

private struct MarkdownBlock: Identifiable {
    enum Kind {
        case heading(Int, String)
        case paragraph(String)
        case bullet(String)
        case numbered(String, String)
        case codeBlock(String, String)
    }

    let id: Int
    let kind: Kind
}

private enum MarkdownParser {
    static func parse(_ source: String) -> [MarkdownBlock] {
        let lines = source.components(separatedBy: .newlines)
        var blocks: [MarkdownBlock] = []
        var index = 0
        var blockId = 0

        var paragraphBuffer: [String] = []

        func flushParagraph() {
            let joined = paragraphBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append(MarkdownBlock(id: blockId, kind: .paragraph(joined)))
                blockId += 1
            }
            paragraphBuffer.removeAll()
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                index += 1
                while index < lines.count {
                    let inner = lines[index]
                    if inner.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        index += 1
                        break
                    }
                    codeLines.append(inner)
                    index += 1
                }
                blocks.append(MarkdownBlock(id: blockId, kind: .codeBlock(lang, codeLines.joined(separator: "\n"))))
                blockId += 1
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            if trimmed.hasPrefix("### ") {
                flushParagraph()
                blocks.append(MarkdownBlock(id: blockId, kind: .heading(3, String(trimmed.dropFirst(4)))))
                blockId += 1
                index += 1
                continue
            }

            if trimmed.hasPrefix("## ") {
                flushParagraph()
                blocks.append(MarkdownBlock(id: blockId, kind: .heading(2, String(trimmed.dropFirst(3)))))
                blockId += 1
                index += 1
                continue
            }

            if trimmed.hasPrefix("# ") {
                flushParagraph()
                blocks.append(MarkdownBlock(id: blockId, kind: .heading(1, String(trimmed.dropFirst(2)))))
                blockId += 1
                index += 1
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                flushParagraph()
                blocks.append(MarkdownBlock(id: blockId, kind: .bullet(String(trimmed.dropFirst(2)))))
                blockId += 1
                index += 1
                continue
            }

            if let dotIdx = trimmed.firstIndex(of: "."),
               dotIdx > trimmed.startIndex,
               trimmed[trimmed.startIndex..<dotIdx].allSatisfy(\.isNumber) {
                let afterDot = trimmed.index(after: dotIdx)
                if afterDot < trimmed.endIndex, trimmed[afterDot] == " " {
                    flushParagraph()
                    let marker = String(trimmed[trimmed.startIndex...dotIdx])
                    let body = String(trimmed[trimmed.index(after: afterDot)...])
                    blocks.append(MarkdownBlock(id: blockId, kind: .numbered(marker, body)))
                    blockId += 1
                    index += 1
                    continue
                }
            }

            paragraphBuffer.append(line)
            index += 1
        }

        flushParagraph()
        return blocks
    }
}
