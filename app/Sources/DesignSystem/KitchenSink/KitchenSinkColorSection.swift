import SwiftUI

struct KitchenSinkColorSection: View {
    @Environment(\.colorScheme) private var scheme

    private struct SurfaceItem: Identifiable {
        let id: String
        let job: String
        let color: Color
    }

    private struct ContentItem: Identifiable {
        let id: String
        let sample: String
        let color: Color
        let requiresBodyAA: Bool
    }

    private var allowedSurfaces: [SurfaceItem] {
        [
            SurfaceItem(id: "surface-canvas", job: "主对话阅读画布", color: DS.Color.surfaceCanvas),
            SurfaceItem(id: "surface-sunken", job: "提问块 / 代码块 / 搜索框凹槽", color: DS.Color.surfaceSunken),
            SurfaceItem(id: "surface-raised", job: "悬浮输入框 / 权限审批卡", color: DS.Color.surfaceRaised)
        ]
    }

    private var contentRoles: [ContentItem] {
        [
            ContentItem(
                id: "content-primary",
                sample: "把每条消息拆成独立的可观察对象，流式追加时已完成段落无需重新排版。",
                color: DS.Color.contentPrimary,
                requiresBodyAA: true
            ),
            ContentItem(
                id: "content-secondary",
                sample: "读取 MessageView.swift · 128ms · Sololab-Swift / main",
                color: DS.Color.contentSecondary,
                requiresBodyAA: false
            ),
            ContentItem(
                id: "content-tertiary",
                sample: "向 Codex 提问…   ⌘K",
                color: DS.Color.contentTertiary,
                requiresBodyAA: false
            )
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            sectionHeader("1. Color · 按职责分层与实时对比度", subtitle: "色值与对比度均在当前渲染外观下从 DS.Color 动态读取，低于 4.5:1 自动标记")

            // A. Text roles across every allowed surface
            VStack(alignment: .leading, spacing: DS.Space.md) {
                Text("文本角色 × 允许承载表面（正文需 ≥ 4.5:1）")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                ForEach(allowedSurfaces) { surface in
                    VStack(alignment: .leading, spacing: DS.Space.sm) {
                        HStack(spacing: DS.Space.md) {
                            Text(surface.id)
                                .font(DS.Typography.captionMedium)
                                .foregroundStyle(DS.Color.contentPrimary)
                            Text(surface.job)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentSecondary)
                            Spacer()
                            Text(DS.Color.resolvedHex(surface.color, in: scheme))
                                .font(DS.Typography.code)
                                .foregroundStyle(DS.Color.contentSecondary)
                        }

                        ForEach(contentRoles) { role in
                            let ratio = DS.Color.contrastRatio(foreground: role.color, over: surface.color, in: scheme)
                            HStack(alignment: .firstTextBaseline, spacing: DS.Space.lg) {
                                Text(role.id)
                                    .font(DS.Typography.code)
                                    .foregroundStyle(DS.Color.contentSecondary)
                                Text(role.sample)
                                    .font(DS.Typography.control)
                                    .foregroundStyle(role.color)
                                    .lineLimit(1)
                                Spacer()
                                Text(ratioBadge(ratio: ratio, bodyRole: role.requiresBodyAA))
                                    .font(DS.Typography.code)
                                    .monospacedDigit()
                                    .foregroundStyle(ratio < 4.5 ? DS.Color.contentSecondary : DS.Color.contentPrimary)
                            }
                        }
                    }
                    .padding(DS.Space.xl)
                    .background(surface.color, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                            .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                    )
                }
            }

            // B. Nested surfaces as they nest in Sololab
            VStack(alignment: .leading, spacing: DS.Space.md) {
                Text("真实表面嵌套关系（外壳 → 画布 → 凹槽 / 浮层 → 选中与悬停）")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                VStack(alignment: .leading, spacing: DS.Space.md) {
                    swatchLabel("surface-shell · 外壳与侧边栏基底", color: DS.Color.surfaceShell)

                    VStack(alignment: .leading, spacing: DS.Space.lg) {
                        swatchLabel("surface-canvas · 主对话阅读舞台", color: DS.Color.surfaceCanvas)

                        HStack(alignment: .top, spacing: DS.Space.lg) {
                            VStack(alignment: .leading, spacing: DS.Space.sm) {
                                swatchLabel("surface-sunken · 无框内嵌凹槽", color: DS.Color.surfaceSunken)
                                Text("提问块、代码块与搜索框仅靠底色微差分层，不叠加描边。")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.contentSecondary)
                            }
                            .padding(DS.Space.lg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))

                            VStack(alignment: .leading, spacing: DS.Space.sm) {
                                swatchLabel("surface-raised · 抬起交互浮层 + border-elevated", color: DS.Color.surfaceRaised)
                                HStack(spacing: DS.Space.sm) {
                                    nestedStateChip("surface-hover", fill: DS.Color.surfaceHover)
                                    nestedStateChip("surface-selected", fill: DS.Color.surfaceSelected)
                                }
                            }
                            .padding(DS.Space.lg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                    .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
                            )
                            .dsShadow(DS.Shadow.floating)
                        }
                    }
                    .padding(DS.Space.xl)
                    .background(DS.Color.surfaceCanvas, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                            .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                    )
                    .dsShadow(DS.Shadow.canvas)
                }
                .padding(DS.Space.xl)
                .background(DS.Color.surfaceShell, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                        .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                )
            }

            // C. Accent, Status & Agent identity colors
            VStack(alignment: .leading, spacing: DS.Space.md) {
                Text("强调色、状态信号与 Agent 身份微标识")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                HStack(alignment: .top, spacing: DS.Space.lg) {
                    signalCard(
                        name: "accent + content-on-accent",
                        fill: DS.Color.accent,
                        fg: DS.Color.contentOnAccent,
                        sample: "发送主动作按钮"
                    )
                    warningIndicatorCard
                    signalCard(
                        name: "status-danger + content-on-accent",
                        fill: DS.Color.statusDanger,
                        fg: DS.Color.contentOnAccent,
                        sample: "停止 / 拒绝破坏性操作"
                    )
                }

                HStack(spacing: DS.Space.xl) {
                    ForEach(Agent.allCases, id: \.self) { agent in
                        let c = DS.Color.agent(agent)
                        let r = DS.Color.contrastRatio(foreground: c, over: DS.Color.surfaceCanvas, in: scheme)
                        HStack(spacing: DS.Space.sm) {
                            AgentBadge(agent: agent, showsName: true)
                            Text("\(DS.Color.resolvedHex(c, in: scheme)) · \(String(format: "%.2f:1", r))")
                                .font(DS.Typography.code)
                                .monospacedDigit()
                                .foregroundStyle(DS.Color.contentTertiary)
                        }
                    }
                }
                .padding(DS.Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
            }
        }
    }

    private var warningIndicatorCard: some View {
        let textRatio = DS.Color.contrastRatio(foreground: DS.Color.statusWarning, over: DS.Color.surfaceRaised, in: scheme)
        return HStack(spacing: DS.Space.md) {
            Capsule()
                .fill(DS.Color.statusWarning)
                .frame(width: DS.Size.accentBarWidth, height: DS.Size.controlMd)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "hand.raised.fill")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.statusWarning)
                    Text("status-warning · 仅作指示条与图标")
                        .font(DS.Typography.controlMedium)
                        .foregroundStyle(DS.Color.contentPrimary)
                }
                Text("直接作文字对比度 \(String(format: "%.2f:1", textRatio)) \(textRatio < 4.5 ? "< 4.5:1（禁止作浅底正文）" : "≥ 4.5:1")")
                    .font(DS.Typography.code)
                    .monospacedDigit()
                    .foregroundStyle(DS.Color.contentSecondary)
            }
        }
        .padding(DS.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
        )
    }

    private func signalCard(name: String, fill: Color, fg: Color, sample: String) -> some View {
        let ratio = DS.Color.contrastRatio(foreground: fg, over: fill, in: scheme)
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text("\(name) · \(sample)")
                .font(DS.Typography.controlMedium)
                .foregroundStyle(fg)
            Text("\(DS.Color.resolvedHex(fill, in: scheme)) · \(String(format: "%.2f:1", ratio)) \(ratio < 4.5 ? "< 4.5:1" : "≥ 4.5:1")")
                .font(DS.Typography.code)
                .monospacedDigit()
                .foregroundStyle(fg)
        }
        .padding(DS.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
    }

    private func swatchLabel(_ title: String, color: Color) -> some View {
        HStack(spacing: DS.Space.md) {
            Text(title)
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentPrimary)
            Spacer()
            Text(DS.Color.resolvedHex(color, in: scheme))
                .font(DS.Typography.code)
                .foregroundStyle(DS.Color.contentSecondary)
        }
    }

    private func nestedStateChip(_ title: String, fill: Color) -> some View {
        Text("\(title) (\(DS.Color.resolvedHex(fill, in: scheme)))")
            .font(DS.Typography.code)
            .foregroundStyle(DS.Color.contentPrimary)
            .padding(.horizontal, DS.Space.md)
            .padding(.vertical, DS.Space.xs)
            .background(fill, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
    }

    private func ratioBadge(ratio: Double, bodyRole: Bool) -> String {
        let num = String(format: "%.2f:1", ratio)
        if ratio < 3.0 { return "\(num)  [< 3:1 仅限占位/装饰]" }
        if ratio < 4.5 { return bodyRole ? "\(num)  [低于 4.5:1 警告]" : "\(num)  [< 4.5:1 仅限单行辅助]" }
        return "\(num)  [AA 通过]"
    }
}

func sectionHeader(_ title: String, subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: DS.Space.xxs) {
        Text(title)
            .font(DS.Typography.title)
            .tracking(DS.Typography.titleTracking)
            .foregroundStyle(DS.Color.contentPrimary)
        Text(subtitle)
            .font(DS.Typography.caption)
            .foregroundStyle(DS.Color.contentSecondary)
    }
}
