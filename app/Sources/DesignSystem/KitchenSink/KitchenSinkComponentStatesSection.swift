import SwiftUI

struct KitchenSinkComponentStatesSection: View {
    @State private var filledQuery = "MessageView.swift 流式渲染重复布局"

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            Text("极限文案边界校验（maxLabelChars 满额实测 & 已填入长检索词状态）")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)

            HStack(alignment: .center, spacing: DS.Space.lg) {
                // Exact 20-char maxLabelChars on ActionButton
                ActionButton("允许本次工作区读写并执行全部单元测试任务", variant: .primary) {}

                // Compact vs Regular height comparison next to each other
                ActionButton("紧凑 28pt", variant: .secondary, size: .compact) {}
                ActionButton("标准 32pt", variant: .secondary, size: .regular) {}

                // Filled SearchField with clear button visible
                SearchField("搜索项目文件或会话", text: $filledQuery, shortcut: "⌘K")
                    .frame(maxWidth: DS.Size.sidebarWidth)
            }
            .padding(DS.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        }
    }
}
