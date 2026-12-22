import SwiftUI

struct KitchenSinkShapeSection: View {
    private var radii: [(name: String, job: String, value: CGFloat)] {
        [
            ("radius-xs", "分段导航内胶囊 (8−2=6)", DS.Radius.xs),
            ("radius-sm", "按钮 / 侧栏行 / 搜索框", DS.Radius.sm),
            ("radius-md", "提问块 / 代码块 / 审批卡", DS.Radius.md),
            ("radius-lg", "内嵌主对话画布", DS.Radius.lg),
            ("radius-xl", "右键浮层 / 面板顶栏", DS.Radius.xl),
            ("radius-xxl", "底部悬浮输入框", DS.Radius.xxl),
            ("radius-full", "胶囊 / 圆形动作按钮", DS.Radius.full)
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
            sectionHeader("3. Shape, Liquid Glass & Grid · 同心圆角、液态玻璃层级与 4pt 间距网格", subtitle: "所有数值与玻璃材质直接从 DS.Radius、DS.Glass、DS.Shadow 与 DS.Space 读取")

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
                // Concentric Composer nesting: outer xxl (20) with circular 32pt control
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    Text("同心嵌套校验：外圆角 \(Int(DS.Radius.xxl))pt · 内边距 \(Int(DS.Space.lg))/\(Int(DS.Space.md))pt · 圆形主按钮 \(Int(DS.Size.controlMd))pt")
                        .font(DS.Typography.captionMedium)
                        .monospacedDigit()
                        .foregroundStyle(DS.Color.contentSecondary)

                    HStack(spacing: DS.Space.md) {
                        Text("悬浮液态玻璃输入框与圆形发送按钮同心贴合")
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .padding(.leading, DS.Space.xs)
                        Spacer()
                        ActionButton(systemImage: "arrow.up", accessibilityLabel: "发送", variant: .primary, size: .regular) {}
                    }
                    .padding(.horizontal, DS.Space.lg)
                    .padding(.vertical, DS.Space.md)
                    .dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.xxl, style: .continuous))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Liquid Glass roles over a tinted backdrop so optical refraction is immediately visible
                ZStack {
                    LinearGradient(
                        colors: [DS.Color.folderBgBlue, DS.Color.folderBgPurple, DS.Color.folderBgPink],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    GlassEffectContainer(spacing: DS.Space.md) {
                        HStack(spacing: DS.Space.md) {
                            VStack(alignment: .leading, spacing: DS.Space.xs) {
                                Text("glass-floating")
                                    .font(DS.Typography.code)
                                    .foregroundStyle(DS.Color.contentPrimary)
                                Text("Composer / 浮层菜单")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.contentSecondary)
                            }
                            .padding(DS.Space.lg)
                            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                            .dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))

                            VStack(alignment: .leading, spacing: DS.Space.xs) {
                                Text("glass-control")
                                    .font(DS.Typography.code)
                                    .foregroundStyle(DS.Color.contentPrimary)
                                Text("交互悬浮胶囊")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.contentSecondary)
                            }
                            .padding(DS.Space.lg)
                            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                            .dsGlass(DS.Glass.control, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))

                            VStack(alignment: .leading, spacing: DS.Space.xs) {
                                Text("glass-prominent")
                                    .font(DS.Typography.code)
                                    .foregroundStyle(DS.Color.contentOnAccent)
                                Text("主动作着色彩玻璃")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.contentOnAccent)
                            }
                            .padding(DS.Space.lg)
                            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                            .dsGlass(DS.Glass.prominent, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
                        }
                        .padding(DS.Space.lg)
                    }
                }
                .clipShape(.rect(cornerRadius: DS.Radius.lg, style: .continuous))
                .frame(maxWidth: .infinity)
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
