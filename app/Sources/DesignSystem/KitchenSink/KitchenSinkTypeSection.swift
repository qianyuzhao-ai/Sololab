import SwiftUI

struct KitchenSinkTypeSection: View {
    private var loadedSystemFontName: String {
        DS.Typography.editorNSFont.familyName ?? DS.Typography.editorNSFont.fontName
    }

    private var loadedMonoFontName: String {
        DS.Typography.codeNSFont.familyName ?? DS.Typography.codeNSFont.fontName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            sectionHeader(
                "2. Type · macOS SF 字体阶梯与等宽数字",
                subtitle: "实测已加载字体族：正文 \(loadedSystemFontName) · 代码 \(loadedMonoFontName)"
            )

            VStack(spacing: 0) {
                typeRow(
                    role: "type-title",
                    meta: "\(loadedSystemFontName) · \(Int(DS.Typography.titleSize))pt Semibold · lineSpacing \(Int(DS.Typography.titleLineSpacing))pt · tracking \(String(format: "%.1fpt", DS.Typography.titleTracking))",
                    metric: "1,180 × 800"
                ) {
                    Text("跨工作区并行调度多 Agent 会话，同时保持 macOS 原生阅读宁静感与即时响应手感")
                        .font(DS.Typography.title)
                        .tracking(DS.Typography.titleTracking)
                        .lineSpacing(DS.Typography.titleLineSpacing)
                        .foregroundStyle(DS.Color.contentPrimary)
                }

                rowHairline

                typeRow(
                    role: "type-body-reading",
                    meta: "\(loadedSystemFontName) · \(Int(DS.Typography.bodyReadingSize))pt Regular · lineSpacing \(Int(DS.Typography.bodyReadingLineSpacing))pt",
                    metric: "14,208 tok"
                ) {
                    Text("在长对话流式生成过程中，把每一条消息拆分为独立的可观察对象，让滚动容器只追踪末尾增量块。即使 Agent 连续输出多段代码与 Diff 分析，上方已渲染完成的段落也保持零抖动、不重新排版。")
                        .font(DS.Typography.bodyReading)
                        .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                        .foregroundStyle(DS.Color.contentPrimary)
                }

                rowHairline

                typeRow(
                    role: "type-control",
                    meta: "\(loadedSystemFontName) · \(Int(DS.Typography.controlSize))pt Regular / Medium / Semibold · lineSpacing \(Int(DS.Typography.controlLineSpacing))pt",
                    metric: "34pt row"
                ) {
                    HStack(spacing: DS.Space.lg) {
                        Text("优化流式消息渲染")
                            .font(DS.Typography.control)
                        Text("Codex")
                            .font(DS.Typography.controlMedium)
                        Text("检查启动流程")
                            .font(DS.Typography.controlSemibold)
                    }
                    .foregroundStyle(DS.Color.contentPrimary)
                }

                rowHairline

                typeRow(
                    role: "type-code",
                    meta: "\(loadedMonoFontName) · \(Int(DS.Typography.codeSize))pt Regular · lineSpacing \(Int(DS.Typography.codeLineSpacing))pt",
                    metric: "+34  −9"
                ) {
                    Text("@Observable final class Conversation: Identifiable {\n    let id = UUID()\n    var running = false\n}")
                        .font(DS.Typography.code)
                        .lineSpacing(DS.Typography.codeLineSpacing)
                        .foregroundStyle(DS.Color.contentPrimary)
                }

                rowHairline

                typeRow(
                    role: "type-caption",
                    meta: "\(loadedSystemFontName) · \(Int(DS.Typography.captionSize))pt Regular / Medium · monospacedDigit",
                    metric: "128ms / 2.4s"
                ) {
                    HStack(spacing: DS.Space.lg) {
                        Text("Sololab-Swift · main")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                        Text("读取 MessageView.swift · 0.08s → 12.94s")
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                }
            }
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        }
    }

    private var rowHairline: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(height: 0.5)
    }

    private func typeRow<Sample: View>(
        role: String,
        meta: String,
        metric: String,
        @ViewBuilder sample: () -> Sample
    ) -> some View {
        HStack(alignment: .top, spacing: DS.Space.xl) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(role)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Color.contentPrimary)
                Text(meta)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
            .frame(width: DS.Size.sidebarWidth, alignment: .leading)

            sample()
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(metric)
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentSecondary)
        }
        .padding(DS.Space.xl)
    }
}
