extension ComponentMeta {
    static let searchField = ComponentMeta(
        component: "SearchField",
        whenNotToUse: [
            WhenNotToUse(
                when: "用于向 Agent 发送提问或多行文本输入时",
                why: "SearchField 是单行即时过滤控件，不支持 IME 多行自动增高与 @ 附件上下文。",
                instead: "Composer"
            )
        ],
        limits: ComponentLimits(
            maxLabelChars: 24,
            maxPerView: MaxPerViewLimit(prop: "*", value: "*", max: 1)
        ),
        aliases: ["FilterField", "SessionSearchField"],
        replaces: ["SessionSearchField", "filter TextField"],
        allowedModifiers: [
            "frame",
            "keyboardShortcut", "disabled", "help", "focused", "id", "tag",
            "layoutPriority", "fixedSize", "transition",
            "accessibilityLabel", "accessibilityHint", "accessibilityIdentifier", "accessibilityHidden"
        ],
        example: #"SearchField("搜索项目文件或会话", text: $store.query, shortcut: "⌘K", focus: searchFocus) { submitSearch() }"#
    )
}
