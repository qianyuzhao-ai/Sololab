extension ComponentMeta {
    static let iconButton = ComponentMeta(
        component: "IconButton",
        whenNotToUse: [
            WhenNotToUse(
                when: "动作后果不够自明、需要文字消除歧义时（如权限审批决策、列表回到最新）",
                why: "纯图标迫使用户悬停猜测含义，关键决策必须直接展示动词文案。",
                instead: "ActionButton"
            ),
            WhenNotToUse(
                when: "作为表单或悬浮输入框（Composer）的唯一主提交按钮时",
                why: "IconButton 静默态无底色，无法承担视觉锚点。",
                instead: "ActionButton(..., variant: .primary)"
            )
        ],
        aliases: ["ToolbarButton", "GlyphButton"],
        replaces: ["icon-only Button"],
        allowedModifiers: [
            "keyboardShortcut", "disabled", "help", "focused", "id", "tag",
            "layoutPriority", "fixedSize", "transition",
            "accessibilityLabel", "accessibilityHint", "accessibilityIdentifier", "accessibilityHidden"
        ],
        example: #"IconButton("sidebar.left", label: "切换侧边栏") { toggleSidebar() }"#
    )
}
