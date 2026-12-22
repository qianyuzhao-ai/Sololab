extension ComponentMeta {
    static let actionButton = ComponentMeta(
        component: "ActionButton",
        whenNotToUse: [
            WhenNotToUse(
                when: "放置在 44pt 极简顶栏或代码块右上角的高频辅助开关（如折叠侧栏、复制代码）",
                why: "带边框文字按钮会破坏对话阅读区的无框克制感。",
                instead: "IconButton"
            ),
            WhenNotToUse(
                when: "用于侧边栏文件或会话整行选中，或思考链与工具调用整行展开收起",
                why: "ActionButton 是离散圆角控件，不能充当占满栏宽的列表行或内联折叠行。",
                instead: "SidebarRow"
            )
        ],
        limits: ComponentLimits(
            maxLabelChars: 20,
            maxPerView: MaxPerViewLimit(prop: "variant", value: ".primary", max: 1)
        ),
        aliases: ["Button", "CTA", "SubmitButton"],
        replaces: ["bordered Button"],
        allowedModifiers: [
            "keyboardShortcut", "disabled", "help", "focused", "id", "tag",
            "layoutPriority", "fixedSize", "transition",
            "accessibilityLabel", "accessibilityHint", "accessibilityIdentifier", "accessibilityHidden"
        ],
        example: #"ActionButton("允许一次", variant: .primary) { answer("允许一次") }"#
    )
}
