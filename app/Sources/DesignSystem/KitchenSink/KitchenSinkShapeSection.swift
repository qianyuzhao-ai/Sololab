import SwiftUI

struct KitchenSinkShapeSection: View {
    private var radii: [(name: String, job: String, value: CGFloat)] {
        [
            ("radius-xs", "分段导航内胶囊 (8−2=6)", DS.Radius.xs),
            ("radius-sm", "按钮 / 侧栏行 / 搜索框", DS.Radius.sm),
            ("radius-md", "提问块 / 代码块 / 审批卡", DS.Radius.md),
            ("radius-lg", "内嵌主对话画布", DS.Radius.lg),
            ("radius-xl", "底部悬浮输入框", DS.Radius.xl),
            ("radius-full", "文件胶囊 / 状态圆点", DS.Radius.full)
        ]
    }

    private var spaces: [(name: String, value: CGFloat)] {
        [
            ("xxs", DS.Space.xxs),
            ("xs", DS.Space.xs),
            ("sm", DS.Space.sm),
            ("md", DS.Space.md),
            ("lg", DS.Space.lg),
            ("xl", DS.Space.xl),
            ("xxl", DS.Space.xxl),
            ("xxxl", DS.Space.xxxl)
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            sectionHeader("3. Shape, Elevation & Grid · 同心圆角、阴影层级与 4pt 间距网格", subtitle: "所有数值直接从 DS.Radius、DS.Shadow 与 DS.Space 读取")

            // A. Equal-size radius boxes
            HStack(spacing: DS.Space.lg) {
                ForEach(radii, id: \.name) { item in
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text("\(item.name) · \(Int(item.value))pt")
                            .font(DS.Typography.code)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentPrimary)
                        Text(item.job)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                    .padding(DS.Space.lg)
                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                    .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: item.value, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: item.value, style: .continuous)
                            .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                    )
                }
            }

            // B. Concentric nesting & Elevation side-by-side
            HStack(alignment: .top, spacing: DS.Space.xl) {
                // Concentric Composer nesting: outer xl (16) - padding md (8) = inner sm (8)
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    Text("同心嵌套校验：外圆角 \(Int(DS.Radius.xl))pt − 内边距 \(Int(DS.Space.md))pt = 内控件 \(Int(DS.Radius.sm))pt")
                        .font(DS.Typography.captionMedium)
                        .monospacedDigit()
                        .foregroundStyle(DS.Color.contentSecondary)

                    HStack(spacing: DS.Space.md) {
                        Text("悬浮输入框内嵌动作按钮同心贴合")
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .padding(.leading, DS.Space.sm)
                        Spacer()
                        ActionButton("发送", systemImage: "arrow.up", variant: .secondary) {}
                    }
                    .padding(DS.Space.md)
                    .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.xl, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                            .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
                    )
                    .dsShadow(DS.Shadow.floating)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Shadows side-by-side on shell/canvas
                HStack(spacing: DS.Space.lg) {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text("shadow-canvas")
                            .font(DS.Typography.code)
                            .foregroundStyle(DS.Color.contentPrimary)
                        Text("内嵌主画布轻抬起影 + 0.5pt border-subtle")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                    .padding(DS.Space.lg)
                    .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                    .background(DS.Color.surfaceCanvas, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                            .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                    )
                    .dsShadow(DS.Shadow.canvas)

                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text("shadow-floating")
                            .font(DS.Typography.code)
                            .foregroundStyle(DS.Color.contentPrimary)
                        Text("悬浮输入框与审批卡双层环境影 + 1pt border-elevated")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                    .padding(DS.Space.lg)
                    .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                    .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                            .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
                    )
                    .dsShadow(DS.Shadow.floating)
                }
                .padding(DS.Space.lg)
                .frame(maxWidth: .infinity)
                .background(DS.Color.surfaceShell, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
            }

            // C. 4pt Spacing Scale Strip
            HStack(spacing: DS.Space.lg) {
                ForEach(spaces, id: \.name) { sp in
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        Text("space-\(sp.name) (\(Int(sp.value))pt)")
                            .font(DS.Typography.code)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentSecondary)
                        Rectangle()
                            .fill(DS.Color.accent)
                            .frame(width: sp.value, height: DS.Space.md)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(DS.Space.lg)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
        }
    }
}
