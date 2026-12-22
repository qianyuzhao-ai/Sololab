extension ComponentMeta {
    static let sidebarRow = ComponentMeta(
        component: "SidebarRow",
        whenNotToUse: [
            WhenNotToUse(
                when: "构建带右侧开关（Toggle）或下拉选择器（Picker）的偏好设置行时",
                why: "SidebarRow 整行点击用于切换当前选中的文件或会话焦点，不承载右侧独立表单控件。",
                instead: "SettingRow"
            ),
            WhenNotToUse(
                when: "作为表单、弹窗或悬浮工具条中的独立操作按钮时",
                why: "SidebarRow 占满侧边栏横向宽度且静默态无底色无描边，不能充当离散动作按钮。",
                instead: "ActionButton"
            )
        ],
        limits: ComponentLimits(maxLabelChars: 48),
        aliases: ["ChatRow", "FileTreeRow", "NavRow"],
        replaces: ["ChatRow"],
        allowedModifiers: [
            "contextMenu", "nativeContextMenu",
            "keyboardShortcut", "disabled", "help", "focused", "id", "tag",
            "layoutPriority", "fixedSize", "transition",
            "accessibilityLabel", "accessibilityHint", "accessibilityIdentifier", "accessibilityHidden"
        ],
        example: #"SidebarRow("ConversationView.swift", systemImage: "swift", selected: isSelected, badge: "+18 −6") { selectFile() }"#
    )
}
