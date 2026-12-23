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

    private var isMermaid: Bool {
        displayLanguage == "mermaid"
    }

    static func mermaidDiagramKind(in source: String) -> String? {
        var inFrontMatter = false
        let lines = source.components(separatedBy: .newlines)
        for (idx, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if idx == 0 && trimmed == "---" {
                inFrontMatter = true
                continue
            }
            if inFrontMatter {
                if trimmed == "---" { inFrontMatter = false }
                continue
            }
            if trimmed.isEmpty || trimmed.hasPrefix("%%") {
                continue
            }
            let head = trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "(" || $0 == "{" }).first.map(String.init)?.lowercased() ?? ""
            switch head {
            case "flowchart", "graph":
                return "流程图"
            case "sequencediagram":
                return "时序图"
            case "statediagram", "statediagram-v2":
                return "状态图"
            case "classdiagram":
                return "类图"
            case "erdiagram":
                return "实体关系图"
            case "xychart", "xychart-beta":
                return "坐标图"
            case "gantt":
                return "甘特图"
            case "pie":
                return "饼图"
            case "mindmap":
                return "思维导图"
            default:
                return "结构图"
            }
        }
        return nil
    }

    var body: some View {
        let mermaidKind = isMermaid ? Self.mermaidDiagramKind(in: source) : nil

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Space.sm) {
                if isMermaid {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.accent)
                        .accessibilityHidden(true)

                    Text("Mermaid")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentPrimary)

                    if let mermaidKind {
                        Text("· \(mermaidKind)")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                } else {
                    Text(displayLanguage)
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                if !isClosed {
                    Text("生成中…")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                }

                Spacer(minLength: DS.Space.md)

                HStack(spacing: 0) {
                    IconButton(
                        copied ? "checkmark" : "doc.on.doc",
                        label: copied ? "已复制代码" : (isMermaid ? "复制 Mermaid 源码" : "复制代码")
                    ) {
                        copyCode()
                    }
                }
                .opacity(isMermaid || hovered || copied ? 1 : 0.45)
            }
            .padding(.horizontal, DS.Space.lg)
            .frame(height: DS.Size.controlSm)

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)
                .opacity(0.45)

            if isMermaid {
                BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: true) {
                    Text(source.isEmpty && !isClosed ? " " : source)
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineSpacing(DS.Typography.codeLineSpacing)
                        .textSelection(.enabled)
                        .padding(.horizontal, DS.Space.lg)
                        .padding(.vertical, DS.Space.lg)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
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
