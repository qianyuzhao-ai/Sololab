import SwiftUI

struct KitchenSinkMotionAndIconsSection: View {
    @State private var pressTriggered = false
    @State private var disclosureOpen = false
    @State private var panelShifted = false

    private let productIcons: [(symbol: String, usage: String)] = [
        ("sidebar.left", "侧栏折叠"),
        ("square.and.pencil", "新建会话"),
        ("magnifyingglass", "全局检索"),
        ("folder", "项目分组"),
        ("arrow.triangle.branch", "Git 分支"),
        ("brain", "思考过程"),
        ("doc.text", "读取文件"),
        ("checklist", "执行计划"),
        ("hand.raised.fill", "权限审批"),
        ("doc.on.doc", "复制代码"),
        ("checkmark", "已复制"),
        ("at", "附加文件"),
        ("arrow.up", "发送提问"),
        ("stop.fill", "停止生成")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxl) {
            // 4. Motion (press to play, never loops)
            VStack(alignment: .leading, spacing: DS.Space.lg) {
                sectionHeader("4. Motion · 可打断物理弹簧（点击触发，绝不自动循环）", subtitle: "即使系统开启减少动态效果，主动点击下方磁贴仍可直接试播对应弹簧参数")

                HStack(alignment: .top, spacing: DS.Space.lg) {
                    motionTile(
                        name: "motion-press",
                        spec: String(format: "response %.2fs · damping %.2f", DS.Motion.pressResponse, DS.Motion.pressDamping),
                        usage: "按钮按下即时 0.97 缩放反馈"
                    ) {
                        withAnimation(DS.Motion.press) { pressTriggered.toggle() }
                    } preview: {
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .fill(DS.Color.accent)
                            .frame(width: 88, height: DS.Size.controlSm)
                            .scaleEffect(pressTriggered ? 0.92 : 1.0)
                    }

                    motionTile(
                        name: "motion-disclosure",
                        spec: String(format: "response %.2fs · damping %.2f", DS.Motion.disclosureResponse, DS.Motion.disclosureDamping),
                        usage: "思考链与工具输出临界阻尼展开（零回弹）"
                    ) {
                        withAnimation(DS.Motion.disclosure) { disclosureOpen.toggle() }
                    } preview: {
                        HStack(spacing: DS.Space.sm) {
                            Image(systemName: "chevron.right")
                                .font(DS.Typography.captionMedium)
                                .rotationEffect(.degrees(disclosureOpen ? 90 : 0))
                            Text(disclosureOpen ? "已展开 Diff 详情 (+12 −5)" : "点击展开工具输出")
                                .font(DS.Typography.caption)
                        }
                        .foregroundStyle(DS.Color.contentPrimary)
                        .frame(height: DS.Size.controlSm)
                    }

                    motionTile(
                        name: "motion-panel",
                        spec: String(format: "response %.2fs · damping %.2f", DS.Motion.panelResponse, DS.Motion.panelDamping),
                        usage: "侧边栏展开收起与画布联动位移"
                    ) {
                        withAnimation(DS.Motion.panel) { panelShifted.toggle() }
                    } preview: {
                        HStack(spacing: 0) {
                            if panelShifted {
                                Spacer()
                            }
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .fill(DS.Color.surfaceSelected)
                                .frame(width: 72, height: DS.Size.controlSm)
                            if !panelShifted {
                                Spacer()
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            // 5. Icons (SF Symbols at product size)
            VStack(alignment: .leading, spacing: DS.Space.lg) {
                sectionHeader("5. Icons · 产品内全部 SF Symbols 光学字重对照", subtitle: "按实际控件字号同屏排列，检查笔画粗细与视觉重心是否均衡")

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: DS.Space.md), count: 7),
                    spacing: DS.Space.md
                ) {
                    ForEach(productIcons, id: \.symbol) { item in
                        VStack(spacing: DS.Space.xs) {
                            Image(systemName: item.symbol)
                                .font(DS.Typography.controlMedium)
                                .foregroundStyle(DS.Color.contentPrimary)
                                .frame(height: DS.Size.controlSm)
                            Text(item.usage)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentSecondary)
                            Text(item.symbol)
                                .font(DS.Typography.code)
                                .foregroundStyle(DS.Color.contentTertiary)
                                .lineLimit(1)
                        }
                        .padding(DS.Space.md)
                        .frame(maxWidth: .infinity)
                        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
                    }
                }
            }
        }
    }

    private func motionTile<Preview: View>(
        name: String,
        spec: String,
        usage: String,
        trigger: @escaping () -> Void,
        @ViewBuilder preview: () -> Preview
    ) -> some View {
        Button(action: trigger) {
            VStack(alignment: .leading, spacing: DS.Space.md) {
                HStack(spacing: DS.Space.sm) {
                    Text(name)
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentPrimary)
                    Spacer()
                    Text("点击试播")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.accent)
                }
                Text(spec)
                    .font(DS.Typography.code)
                    .monospacedDigit()
                    .foregroundStyle(DS.Color.contentSecondary)
                Text(usage)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                preview()
            }
            .padding(DS.Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
