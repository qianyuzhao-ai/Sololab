extension ComponentMeta {
    static let contextPill = ComponentMeta(
        component: "ContextPill",
        whenNotToUse: [
            WhenNotToUse(
                when: "标识当前会话所属的 AI Agent 时",
                why: "Agent 身份使用无底色圆点以减少胶囊噪音（遵守消灭套娃胶囊原则）。",
                instead: "AgentBadge"
            ),
            WhenNotToUse(
                when: "触发命令、提交表单或页面跳转操作时",
                why: "ContextPill 代表已附加的数据实体（仅支持移除自身），不是动作按钮。",
                instead: "ActionButton"
            )
        ],
        limits: ComponentLimits(maxLabelChars: 32),
        aliases: ["FileChip", "TagPill", "Badge"],
        replaces: ["Capsule chip"],
        allowedModifiers: [
            "keyboardShortcut", "disabled", "help", "focused", "id", "tag",
            "layoutPriority", "fixedSize", "transition",
            "accessibilityLabel", "accessibilityHint", "accessibilityIdentifier", "accessibilityHidden"
        ],
        example: #"ContextPill("MessageView.swift", systemImage: "doc.text") { removeFile(file) }"#
    )
}
