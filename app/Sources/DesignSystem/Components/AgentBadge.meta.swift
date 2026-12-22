extension ComponentMeta {
    static let agentBadge = ComponentMeta(
        component: "AgentBadge",
        whenNotToUse: [
            WhenNotToUse(
                when: "展示 @ 附加项目文件、Git 分支名或通用元数据标签时",
                why: "4 种语义身份色专属于 AI Agent 识别，混用于文件或分支会稀释色彩信号。",
                instead: "ContextPill"
            )
        ],
        aliases: ["AgentDot", "AgentIndicator"],
        replaces: ["Agent.dot"],
        allowedModifiers: [
            "keyboardShortcut", "disabled", "help", "focused", "id", "tag",
            "layoutPriority", "fixedSize", "transition",
            "accessibilityLabel", "accessibilityHint", "accessibilityIdentifier", "accessibilityHidden"
        ],
        example: #"AgentBadge(agent: current.agent, showsName: true, isRunning: current.running)"#
    )
}
