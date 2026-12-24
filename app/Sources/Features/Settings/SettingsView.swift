import AppKit
import SololabCore
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case general
    case voice
    case screenshot
    case shortcuts
    case agents
    case usage
    case archived
    case storage
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "通用"
        case .voice: "语音输入"
        case .screenshot: "截图与翻译"
        case .shortcuts: "快捷键"
        case .agents: "Agent 与 ACP"
        case .usage: "用量统计"
        case .archived: "已归档聊天"
        case .storage: "工作区与存储"
        case .about: "关于与诊断"
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .voice: "mic"
        case .screenshot: "viewfinder"
        case .shortcuts: "command"
        case .agents: "cpu"
        case .usage: "chart.bar"
        case .archived: "archivebox"
        case .storage: "externaldrive"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    @Bindable var settings: AppSettings
    @Bindable var store: WorkbenchStore
    let engine: RustCoreEngineClient
    let notifications: NotificationCoordinator
    let secretStore: any SecretStore
    let deepSeekSecretStore: any SecretStore
    let databaseURL: URL
    @Binding var selection: SettingsSection
    @State private var probeTick = 0
    @State private var agentProbes: [Agent: EndpointProbe] = [:]
    @State private var probingAgents: Set<Agent> = []
    @State private var reloadNotices: [Agent: String] = [:]
    @State private var copiedCommand: String?
    @State private var modelPanelAgent: Agent?
    @State private var showingDesignLab = false

    var body: some View {
        NavigationSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    ForEach(SettingsSection.allCases) { section in
                        SidebarRow(
                            section.title,
                            selected: selection == section,
                            density: .regular,
                            selectionAppearance: .elevatedCard,
                            action: { selection = section },
                            leading: {
                                Image(systemName: section.systemImage)
                                    .font(DS.Typography.controlMedium)
                                    .foregroundStyle(
                                        selection == section
                                            ? DS.Color.contentPrimary
                                            : DS.Color.contentSecondary
                                    )
                                    .frame(width: DS.Size.iconLg)
                            }
                        )
                    }
                }
                .padding(.horizontal, DS.Space.md)
                .padding(.vertical, DS.Space.md)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationSplitViewColumnWidth(
                min: DS.Size.sidebarMinWidth,
                ideal: DS.Size.sidebarMinWidth,
                max: DS.Size.sidebarWidth
            )
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xl) {
                    switch selection {
                    case .general:
                        generalSection
                    case .voice:
                        VoiceSettings(settings: settings, secretStore: secretStore) {
                            selection = .shortcuts
                        }
                    case .screenshot:
                        ScreenshotSettings(settings: settings, secretStore: deepSeekSecretStore) {
                            selection = .shortcuts
                        }
                    case .shortcuts:
                        ShortcutsSettings(settings: settings)
                    case .agents:
                        agentsSection
                    case .usage:
                        UsageSettings(store: store)
                    case .archived:
                        ArchivedChatsSettings(store: store, engine: engine, settings: settings)
                    case .storage:
                        storageSection
                    case .about:
                        aboutSection
                    }
                }
                .padding(DS.Space.xxl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
            .background(DS.Color.surfaceCanvas)
            .navigationTitle(selection.title)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 620, idealWidth: 780, maxWidth: .infinity, minHeight: 420, idealHeight: 560, maxHeight: .infinity)
        .background(ResizableSettingsWindowHelper())
        .sheet(isPresented: $showingDesignLab) {
            DesignLab()
                .environment(settings)
        }
        .task {
            await notifications.refreshAuthorizationState()
        }
        .onChange(of: settings.notificationsEnabled) { _, enabled in
            if enabled {
                Task { await notifications.requestAuthorizationIfNeeded() }
            }
        }
    }

    // MARK: - General

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            settingsGroup("外观") {
                SettingRow("外观模式", subtitle: "默认跟随 macOS 系统外观，也可手动固定为浅色或深色") {
                    Picker("外观模式", selection: $settings.appearance) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }

            settingsGroup("用户消息与头像") {
                SettingRow("用户头像", subtitle: "显示在每条已发送用户消息右侧，默认使用基础图标，也可上传本地图片") {
                    HStack(spacing: DS.Space.sm) {
                        UserAvatarView(settings: settings)

                        if settings.hasCustomAvatar {
                            ActionButton("更换图片…", variant: .secondary) {
                                pickAndImportAvatarImage()
                            }
                            .fixedSize()

                            ActionButton("恢复默认", variant: .secondary) {
                                settings.resetCustomAvatar()
                            }
                            .fixedSize()
                        } else {
                            ActionButton("上传图片…", variant: .secondary) {
                                pickAndImportAvatarImage()
                            }
                            .fixedSize()
                        }
                    }
                }

                rowDivider

                SettingRow("消息背景颜色", subtitle: "默认跟随 macOS 系统强调色主题，也可自己选择配色") {
                    Picker("消息背景颜色", selection: $settings.userMessageColorMode) {
                        ForEach(UserMessageColorMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }

                if settings.userMessageColorMode == .custom {
                    rowDivider

                    SettingRow("自定义消息色", subtitle: "自动适配浅色与深色模式下的文字对比度") {
                        HStack(spacing: DS.Space.sm) {
                            ForEach(UserMessageColorSwatch.presets) { swatch in
                                messageColorSwatchButton(swatch)
                            }
                        }
                    }
                }
            }

            settingsGroup("对话与输入") {
                SettingRow("新聊天默认 CLI", subtitle: "新建独立聊天或项目会话时默认使用的编码 CLI") {
                    Picker("新聊天默认 CLI", selection: $settings.defaultAgent) {
                        ForEach(AgentPicker.orderedAgents, id: \.self) { agent in
                            Text(agent.rawValue).tag(agent)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }

                rowDivider

                SettingRow("流式输出自动跟随", subtitle: "Agent 持续输出新内容时保持滚动在底部，手动上滚后暂停跟随") {
                    Toggle("", isOn: $settings.autoFollowOutput)
                        .labelsHidden()
                }

                rowDivider

                SettingRow("发送与操作快捷键", subtitle: "在统一「快捷键」面板中管理发送模式、语音输入与工作台快捷键") {
                    ActionButton("前往快捷键设置", variant: .secondary, size: .compact) {
                        selection = .shortcuts
                    }
                    .fixedSize()
                }

                rowDivider

                SettingRow("自动同步最近会话", subtitle: "启动和回到前台时通过 ACP 检查列表，优先更新当前会话和每个 CLI 最近 3 条会话") {
                    Toggle("", isOn: $settings.autoRefreshHistory)
                        .labelsHidden()
                }
            }

            settingsGroup("通知") {
                SettingRow("桌面通知", subtitle: notificationStatusSubtitle) {
                    Toggle("", isOn: $settings.notificationsEnabled)
                        .labelsHidden()
                }

                if settings.notificationsEnabled {
                    rowDivider

                    SettingRow("对话完成时通知", subtitle: "Agent 回复完成后发送系统通知提醒") {
                        Toggle("", isOn: $settings.notifyOnReplyComplete)
                            .labelsHidden()
                    }

                    rowDivider

                    SettingRow("需要操作时通知", subtitle: "遇到权限确认或扩展询问时发送系统通知提醒") {
                        Toggle("", isOn: $settings.notifyOnActionRequired)
                            .labelsHidden()
                    }

                    rowDivider

                    SettingRow("仅后台或非当前会话时通知", subtitle: "正在前台查看该会话时不弹出横幅，避免打扰") {
                        Toggle("", isOn: $settings.notifyOnlyWhenInactive)
                            .labelsHidden()
                    }

                    rowDivider

                    SettingRow("通知提示音", subtitle: "发送桌面通知时播放系统提示音") {
                        Toggle("", isOn: $settings.notificationSoundEnabled)
                            .labelsHidden()
                    }

                    rowDivider

                    SettingRow(
                        "通知权限与测试",
                        subtitle: notifications.lastTestResult ?? "当前系统权限：\(notifications.authorizationState.statusLabel)"
                    ) {
                        HStack(spacing: DS.Space.sm) {
                            if notifications.authorizationState == .denied {
                                ActionButton("系统设置", variant: .secondary) {
                                    notifications.openSystemNotificationSettings()
                                }
                                .fixedSize()
                            }
                            ActionButton("发送测试", variant: .secondary) {
                                Task { await notifications.sendTestNotification() }
                            }
                            .fixedSize()
                        }
                    }
                }
            }
        }
    }

    private var notificationStatusSubtitle: String {
        switch notifications.authorizationState {
        case .authorized:
            "在对话完成或需要你确认操作时推送 macOS 桌面通知"
        case .notDetermined:
            "开启后将向 macOS 请求桌面通知权限"
        case .denied:
            "macOS 通知权限已关闭，请点击下方「系统设置」重新允许"
        case .unavailable:
            "当前为命令行调试进程，打包为 .app 启动后可推送系统通知"
        }
    }

    // MARK: - Agents & ACP

    private var agentsSection: some View {
        let orderedAgents = AgentPicker.orderedAgents

        return VStack(alignment: .leading, spacing: DS.Space.xl) {
            HStack(alignment: .top, spacing: DS.Space.md) {
                Image(systemName: "lock.shield")
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.accent)
                    .frame(width: DS.Size.iconLg)
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("仅通过本地 stdio ACP 协议连接")
                        .font(DS.Typography.controlMedium)
                        .foregroundStyle(DS.Color.contentPrimary)
                    Text("SoloLab 通过本地 stdio ACP 协议实时校验握手与登录就绪状态，不读取各 CLI 的登录凭据。修改自定义可执行文件路径后将立即重新握手并刷新模型列表，无需重启应用。")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                ActionButton("重新检测", systemImage: "arrow.clockwise", variant: .secondary) {
                    probeTick += 1
                    Task { await probeAllAgents() }
                }
                .disabled(!probingAgents.isEmpty)
            }
            .padding(DS.Space.lg)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
            .task {
                if agentProbes.isEmpty {
                    await probeAllAgents()
                }
            }

            ForEach(orderedAgents, id: \.self) { agent in
                agentCard(agent)
                    .id("\(agent.rawValue)-\(probeTick)")
            }
        }
    }

    private func agentCard(_ agent: Agent) -> some View {
        let localProbe = settings.locateExecutable(for: agent)
        let liveProbe = agentProbes[agent]
        let isProbing = probingAgents.contains(agent)
        let pathSubtitle: String = {
            if let resolvedPath = liveProbe?.executablePath, !resolvedPath.isEmpty {
                return localProbe.isCustom ? "自定义路径：\(resolvedPath)" : "已检测到：\(resolvedPath)"
            }
            if localProbe.exists {
                return localProbe.isCustom ? "自定义路径：\(localProbe.path)" : "已检测到：\(localProbe.path)"
            }
            if localProbe.isCustom {
                return "自定义路径不可执行：\(localProbe.path)"
            }
            return "未在 PATH 中检测到 \(agent.acpBinaryName)"
        }()

        return VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(spacing: DS.Space.md) {
                AgentBadge(agent: agent, showsName: true)
                Text(agent.acpEntryCommand)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .padding(.horizontal, DS.Space.md)
                    .padding(.vertical, DS.Space.xxs)
                    .background(DS.Color.surfaceCanvas, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))

                if let version = liveProbe?.agentVersion, !version.isEmpty {
                    Text("v\(version)")
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                Spacer()
                HStack(spacing: DS.Space.xs) {
                    if isProbing {
                        ProgressView()
                            .controlSize(.mini)
                        Text("正在检测…")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                    } else {
                        Circle()
                            .fill(statusDotColor(agent: agent, localExists: localProbe.exists, probe: liveProbe))
                            .frame(width: DS.Size.agentDot, height: DS.Size.agentDot)
                        Text(agentStatusText(agent: agent, localExists: localProbe.exists, probe: liveProbe))
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                }
            }

            if agent == .pi {
                let piPath = settings.locateBinary("pi")
                let ready = liveProbe?.health == .ready
                SettingRow("Pi 本体", subtitle: piPath ?? (ready
                    ? "适配器已就绪，系统路径中未发现 pi。"
                    : "未在系统路径中发现 pi。请先安装 Pi 并在终端配置模型服务商。")) {
                    if piPath == nil && !ready {
                        commandCopyButton("npm install -g @earendil-works/pi-coding-agent", label: "复制安装命令")
                    }
                }
                Text("当前 pi-acp 未转交浏览器 MCP 配置，暂不支持 Chrome 协同。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }

            if let summaryLine = probeDetailSummary(for: agent, probe: liveProbe) {
                HStack(alignment: .top, spacing: DS.Space.md) {
                    Text(summaryLine)
                        .font(DS.Typography.caption)
                        .foregroundStyle(
                            liveProbe?.health == .ready ? DS.Color.contentSecondary : DS.Color.contentPrimary
                        )
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 0)

                    if agent == .pi, liveProbe?.health == .needsLogin,
                       liveProbe?.detail?.contains("pi-acp --terminal-login") == true {
                        commandCopyButton("pi-acp --terminal-login", label: "复制登录命令")
                    } else if let installCmd = managedAdapterInstallCommand(for: agent),
                              liveProbe?.health == .missingBinary || !localProbe.exists {
                        commandCopyButton(installCmd, label: "复制适配器安装命令")
                    }
                }
            }

            if let notice = reloadNotices[agent], !notice.isEmpty {
                Text(notice)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            rowDivider

            if agent.isACPIntegrated {
                defaultModelRow(for: agent)

                if store.agentCatalogs[agent]?.usesModelPanel(for: agent) != true && shouldShowDefaultThoughtLevelRow(for: agent) {
                    rowDivider
                    defaultThoughtLevelRow(for: agent)
                }

                if store.agentCatalogs[agent]?.usesModelPanel(for: agent) != true && shouldShowDefaultSpeedRow(for: agent) {
                    rowDivider
                    defaultSpeedRow(for: agent)
                }

                if shouldShowDefaultModeRow(for: agent) {
                    rowDivider
                    defaultModeRow(for: agent)
                }

                rowDivider
            }

            SettingRow("可执行文件路径", subtitle: pathSubtitle) {
                HStack(spacing: DS.Space.sm) {
                    if localProbe.isCustom {
                        ActionButton("恢复默认", variant: .secondary) {
                            settings.setCustomExecutablePath(nil, for: agent)
                            probeTick += 1
                            Task { await applyExecutableChange(for: agent) }
                        }
                        .disabled(isProbing)
                    }
                    ActionButton("选择…", variant: .secondary) {
                        if let selected = chooseExecutableFile(startingAt: localProbe.exists ? localProbe.path : nil) {
                            settings.setCustomExecutablePath(selected.path, for: agent)
                            probeTick += 1
                            Task { await applyExecutableChange(for: agent) }
                        }
                    }
                    .disabled(isProbing)
                }
            }
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.vertical, DS.Space.lg)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private func defaultModelRow(for agent: Agent) -> some View {
        let catalog = store.agentCatalogs[agent]
        let models = catalog?.models ?? []
        let selectionBinding = Binding<String>(
            get: {
                guard let saved = settings.defaultModelId(for: agent),
                      models.contains(where: { $0.id == saved }) else {
                    return ""
                }
                return saved
            },
            set: { newValue in
                let nextModelId = newValue.isEmpty ? nil : newValue
                settings.setDefaultModelId(nextModelId, for: agent)
                if let catalog,
                   let savedLevel = settings.defaultThoughtLevel(for: agent) {
                    let resolvedId = catalog.resolvedDefaultModelId(preferred: nextModelId)
                    let supportedLevels = catalog.effort(for: resolvedId, agent: agent).levels
                    if !supportedLevels.contains(where: { $0.value == savedLevel }) {
                        settings.setDefaultThoughtLevel(nil, for: agent)
                    }
                }
                if let catalog,
                   let savedSpeed = settings.defaultSpeed(for: agent) {
                    let resolvedId = catalog.resolvedDefaultModelId(preferred: nextModelId)
                    let supportedSpeeds = catalog.speedOptions(for: resolvedId).levels
                    if !supportedSpeeds.contains(where: { $0.value == savedSpeed }) {
                        settings.setDefaultSpeed(nil, for: agent)
                    }
                }
                store.applyPreferredDefaultModel(for: agent)
            }
        )
        let cliDefaultName = catalog?.currentModelId.flatMap { id in
            models.first { $0.id == id }?.name ?? id
        }
        let subtitle: String = {
            if models.isEmpty {
                return "连接 \(agent.rawValue) ACP 后自动加载支持的模型列表"
            }
            if let cliDefaultName {
                return "新建 \(agent.rawValue) 会话时默认选用（CLI 默认：\(cliDefaultName)）"
            }
            return "新建 \(agent.rawValue) 会话时默认选用的模型"
        }()

        return SettingRow("默认模型", subtitle: subtitle) {
            if models.isEmpty {
                Text("待加载")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
            } else if let catalog, catalog.usesModelPanel(for: agent) {
                let selected = models.first { $0.id == selectionBinding.wrappedValue }
                Button {
                    modelPanelAgent = agent
                } label: {
                    Label(selected.map { ModelEntry($0).title } ?? "跟随 CLI 默认", systemImage: "chevron.up.chevron.down")
                        .font(DS.Typography.controlMedium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help(selected?.id ?? "跟随 CLI 默认")
                .popover(isPresented: Binding(
                    get: { modelPanelAgent == agent },
                    set: { if !$0 && modelPanelAgent == agent { modelPanelAgent = nil } }
                )) {
                    ModelPanel(agent: agent, catalog: catalog, engine: engine, settings: settings, target: .defaults(store))
                }
            } else {
                Picker("默认模型", selection: selectionBinding) {
                    Text("跟随 CLI 默认").tag("")
                    ForEach(models, id: \.id) { option in
                        Text(option.name).tag(option.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private func shouldShowDefaultThoughtLevelRow(for agent: Agent) -> Bool {
        guard let catalog = store.agentCatalogs[agent], !catalog.models.isEmpty else {
            return false
        }
        return catalog.supportsAnyThoughtLevel(agent: agent)
    }

    private func defaultThoughtLevelRow(for agent: Agent) -> some View {
        let catalog = store.agentCatalogs[agent]
        let effectiveModelId = catalog?.resolvedDefaultModelId(preferred: settings.defaultModelId(for: agent))
        let effort = catalog?.effort(for: effectiveModelId, agent: agent)
        let levels = effort?.levels ?? []
        let selectionBinding = Binding<String>(
            get: {
                guard let saved = settings.defaultThoughtLevel(for: agent),
                      levels.contains(where: { $0.value == saved }) else {
                    return ""
                }
                return saved
            },
            set: { newValue in
                settings.setDefaultThoughtLevel(newValue.isEmpty ? nil : newValue, for: agent)
                store.applyPreferredDefaultModel(for: agent)
            }
        )
        let modelDefaultName = effort?.current.flatMap { value in
            levels.first { $0.value == value }?.name ?? value
        }
        let subtitle: String = {
            if levels.isEmpty {
                return "当前默认模型不支持调整思考强度"
            }
            if let modelDefaultName {
                return "新建 \(agent.rawValue) 会话时默认选用（模型默认：\(modelDefaultName)）"
            }
            return "新建 \(agent.rawValue) 会话时默认选用的思考强度"
        }()

        return SettingRow("默认思考强度", subtitle: subtitle) {
            if levels.isEmpty {
                Text("无")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
            } else {
                Picker("默认思考强度", selection: selectionBinding) {
                    Text("跟随模型默认").tag("")
                    ForEach(levels, id: \.value) { option in
                        Text(option.name).tag(option.value)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private func shouldShowDefaultSpeedRow(for agent: Agent) -> Bool {
        guard let catalog = store.agentCatalogs[agent], !catalog.models.isEmpty || !catalog.speeds.isEmpty else {
            return false
        }
        return catalog.supportsAnySpeed()
    }

    private func defaultSpeedRow(for agent: Agent) -> some View {
        let catalog = store.agentCatalogs[agent]
        let effectiveModelId = catalog?.resolvedDefaultModelId(preferred: settings.defaultModelId(for: agent))
        let speedSpec = catalog?.speedOptions(for: effectiveModelId)
        let options = speedSpec?.levels ?? []
        let selectionBinding = Binding<String>(
            get: {
                guard let saved = settings.defaultSpeed(for: agent),
                      options.contains(where: { $0.value == saved }) else {
                    return ""
                }
                return saved
            },
            set: { newValue in
                settings.setDefaultSpeed(newValue.isEmpty ? nil : newValue, for: agent)
                store.applyPreferredDefaultModel(for: agent)
            }
        )
        let defaultName = speedSpec?.current.flatMap { value in
            options.first { $0.value == value }?.name ?? value
        }
        let subtitle: String = {
            if options.isEmpty {
                return "当前默认模型不支持调整响应速度"
            }
            if let defaultName {
                return "新建 \(agent.rawValue) 会话时默认选用（预设默认：\(defaultName)）"
            }
            return "新建 \(agent.rawValue) 会话时默认选用的响应速度档位"
        }()

        return SettingRow("默认响应速度", subtitle: subtitle) {
            if options.isEmpty {
                Text("无")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
            } else {
                Picker("默认响应速度", selection: selectionBinding) {
                    Text("跟随模型默认").tag("")
                    ForEach(options, id: \.value) { option in
                        Text(option.name).tag(option.value)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private func shouldShowDefaultModeRow(for agent: Agent) -> Bool {
        guard agent != .pi, let catalog = store.agentCatalogs[agent] else {
            return false
        }
        return !catalog.modes.isEmpty
    }

    private func defaultModeRow(for agent: Agent) -> some View {
        let catalog = store.agentCatalogs[agent]
        let modes = catalog?.modes ?? []
        let selectionBinding = Binding<String>(
            get: {
                guard let saved = settings.defaultModeId(for: agent),
                      modes.contains(where: { $0.id == saved }) else {
                    return ""
                }
                return saved
            },
            set: { newValue in
                settings.setDefaultModeId(newValue.isEmpty ? nil : newValue, for: agent)
                store.applyPreferredDefaultModel(for: agent, updateModes: true)
            }
        )
        let fallbackModeLabel: String = {
            if agent == .agy {
                return "完全访问权限"
            }
            if let currentId = catalog?.currentModeId {
                return ModeOption.localizedTitle(
                    id: currentId,
                    fallback: modes.first { $0.id == currentId }?.name
                )
            }
            return "默认权限"
        }()
        let subtitle = "仅作用于新建 \(agent.rawValue) 空白会话，打开终端已有历史会话时保持其原有模式（预设默认：\(fallbackModeLabel)）"

        return SettingRow("默认访问权限", subtitle: subtitle) {
            Picker("默认访问权限", selection: selectionBinding) {
                Text("跟随预设（\(fallbackModeLabel)）").tag("")
                ForEach(modes, id: \.id) { option in
                    Text(option.localizedTitle).tag(option.id)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func statusDotColor(agent: Agent, localExists: Bool, probe: EndpointProbe?) -> Color {
        guard agent.isACPIntegrated else { return DS.Color.contentTertiary }
        if let probe {
            switch probe.health {
            case .ready:
                return DS.Color.statusSuccess
            case .needsLogin, .missingBinary:
                return DS.Color.statusWarning
            case .handshakeFailed:
                return DS.Color.statusDanger
            }
        }
        return localExists ? DS.Color.statusSuccess : DS.Color.statusWarning
    }

    private func agentStatusText(agent: Agent, localExists: Bool, probe: EndpointProbe?) -> String {
        guard agent.isACPIntegrated else {
            return localExists ? "已检测到 · 待接入" : "待接入"
        }
        if let probe {
            switch probe.health {
            case .ready:
                return "已接入 ACP · 已就绪"
            case .needsLogin:
                return "已握手 · 需在终端登录"
            case .handshakeFailed:
                if (probe.agentName?.isEmpty == false) || (probe.agentVersion?.isEmpty == false) {
                    return "ACP 就绪探测异常"
                }
                return "ACP 握手异常"
            case .missingBinary:
                return "未找到可执行文件"
            }
        }
        return localExists ? "已检测到可执行文件" : "未找到可执行文件"
    }

    private func commandCopyButton(_ command: String, label: String) -> some View {
        let copied = copiedCommand == command
        return ActionButton(
            copied ? "已复制命令" : label,
            systemImage: copied ? "checkmark" : "doc.on.doc",
            variant: .secondary,
            size: .compact
        ) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            copiedCommand = command
            Task {
                try? await Task.sleep(for: .seconds(2))
                if copiedCommand == command { copiedCommand = nil }
            }
        }
        .fixedSize()
        .help(command)
    }

    private func managedAdapterInstallCommand(for agent: Agent) -> String? {
        switch agent {
        case .codex: "./scripts/install-codex-acp.sh"
        case .pi: "./scripts/install-pi-acp.sh"
        case .agy, .grok: nil
        }
    }

    private func probeDetailSummary(for agent: Agent, probe: EndpointProbe?) -> String? {
        guard let probe else { return nil }
        switch probe.health {
        case .ready:
            var parts: [String] = []
            if let name = probe.agentName, !name.isEmpty {
                parts.append(name)
            }
            if let auth = probe.detail, !auth.isEmpty {
                parts.append("认证：\(auth)")
            }
            if !probe.capabilities.isEmpty {
                parts.append("支持：" + probe.capabilities.joined(separator: " · "))
            }
            return parts.isEmpty ? nil : parts.joined(separator: " — ")
        case .needsLogin, .handshakeFailed, .missingBinary:
            return probe.detail
        }
    }

    @MainActor
    private func probeAllAgents() async {
        let targets = AgentPicker.orderedAgents.filter(\.isACPIntegrated)
        for agent in targets {
            probingAgents.insert(agent)
        }
        await withTaskGroup(of: (Agent, EndpointProbe).self) { group in
            for agent in targets {
                group.addTask {
                    let result = await engine.probeEndpoint(for: agent)
                    return (agent, result)
                }
            }
            for await (agent, result) in group {
                agentProbes[agent] = result
                probingAgents.remove(agent)
            }
        }
    }

    @MainActor
    private func applyExecutableChange(for agent: Agent) async {
        probingAgents.insert(agent)
        reloadNotices.removeValue(forKey: agent)
        let outcome = await engine.reloadEndpoint(settings.executableURL(for: agent), for: agent)
        agentProbes[agent] = outcome.probe
        if outcome.deferred {
            reloadNotices[agent] = "当前有正在运行的 \(agent.rawValue) 会话，待回复结束后将自动切换至新路径。"
        } else {
            reloadNotices[agent] = outcome.probe.health == .ready
                ? "已应用新路径并完成 ACP 重新握手。" : "已应用新路径，请查看上方检测结果。"
        }
        probingAgents.remove(agent)
    }

    // MARK: - Storage & Workspace

    private var storageSection: some View {
        let missingCount = store.workspaceProjects.filter(\.directoryMissing).count
        let dbSizeText = formattedDatabaseSize(at: databaseURL)

        return VStack(alignment: .leading, spacing: DS.Space.xl) {
            settingsGroup("本地工作区数据") {
                SettingRow("工作区数据库", subtitle: displayHomeRelativePath(databaseURL.path)) {
                    HStack(spacing: DS.Space.md) {
                        Text(dbSizeText)
                            .font(DS.Typography.code)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentSecondary)
                        ActionButton("在 Finder 中显示", variant: .secondary) {
                            revealDatabaseInFinder()
                        }
                    }
                }

                rowDivider

                SettingRow(
                    "项目与会话统计",
                    subtitle: missingCount > 0
                        ? "全部会话记录均本地持久化存储（其中 \(missingCount) 个项目目录已移动）"
                        : "全部会话记录均保存在本机应用支持目录，不上传云端"
                ) {
                    Text("\(store.workspaceProjects.count) 个项目 · \(store.chats.count) 个会话")
                        .font(DS.Typography.code)
                        .monospacedDigit()
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                rowDivider

                SettingRow(
                    "已归档聊天",
                    subtitle: "查看 Codex 原生归档会话与本地隐藏会话，支持预览与取消归档"
                ) {
                    ActionButton("查看", variant: .secondary) {
                        selection = .archived
                    }
                    .fixedSize()
                }
            }

            settingsGroup("已注册项目目录") {
                if store.workspaceProjects.isEmpty {
                    Text("暂无已添加的项目目录，可在主窗口侧边栏右下角添加本地文件夹。")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .padding(.vertical, DS.Space.md)
                } else {
                    ForEach(Array(store.workspaceProjects.enumerated()), id: \.element.id) { index, project in
                        if index > 0 {
                            rowDivider
                        }
                        SettingRow(
                            project.name,
                            subtitle: project.directoryMissing
                                ? "目录已移动：\(project.path)"
                                : project.path
                        ) {
                            HStack(spacing: DS.Space.sm) {
                                if project.directoryMissing {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(DS.Typography.caption)
                                        .foregroundStyle(DS.Color.statusWarning)
                                    ActionButton("重新定位", variant: .secondary) {
                                        if let url = chooseDirectory() {
                                            store.relocateProject(project.name, to: url)
                                        }
                                    }
                                } else {
                                    ActionButton("显示", variant: .secondary) {
                                        store.revealInFinder(project)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - About & Diagnostics

    private var aboutSection: some View {
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1"

        return VStack(alignment: .leading, spacing: DS.Space.xl) {
            settingsGroup("应用信息") {
                SettingRow("SoloLab", subtitle: "原生 macOS 27 Liquid Glass 多编码 Agent 工作台") {
                    Text("v\(appVersion)")
                        .font(DS.Typography.code)
                        .monospacedDigit()
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                rowDivider

                SettingRow("协议与隔离", subtitle: "每个活跃会话独占独立 ACP 进程，严格遵循仅 ACP 连接规则") {
                    Text("ACP v1")
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                rowDivider

                SettingRow("系统基线", subtitle: "Apple Silicon · Swift 6 · SwiftUI Liquid Glass") {
                    Text("macOS 27")
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
            }

            settingsGroup("开发者工具") {
                SettingRow("设计系统规范总览", subtitle: "查看 DESIGN.md 语义令牌、Liquid Glass 材质与组件状态矩阵（⇧⌘D）") {
                    ActionButton("打开规范总览", variant: .secondary) {
                        showingDesignLab = true
                    }
                }
            }
        }
    }

    // MARK: - Shared Helpers

    private func settingsGroup<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            Text(title)
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)
                .padding(.horizontal, DS.Space.xs)

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, DS.Space.xl)
            .padding(.vertical, DS.Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(height: 0.5)
    }

    private func displayHomeRelativePath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private func formattedDatabaseSize(at url: URL) -> String {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let bytes = values.fileSize else {
            return "尚未生成"
        }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func revealDatabaseInFinder() {
        let fm = FileManager.default
        if fm.fileExists(atPath: databaseURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([databaseURL])
        } else {
            let folder = databaseURL.deletingLastPathComponent()
            if fm.fileExists(atPath: folder.path) {
                NSWorkspace.shared.open(folder)
            }
        }
    }

    @MainActor
    private func chooseExecutableFile(startingAt currentPath: String?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.prompt = "选择可执行文件"
        if let currentPath {
            panel.directoryURL = URL(fileURLWithPath: currentPath).deletingLastPathComponent()
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor
    private func chooseDirectory() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "选择目录"
        return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor
    private func pickAndImportAvatarImage() {
        if let url = chooseAvatarImageFile() {
            _ = settings.importCustomAvatar(from: url)
        }
    }

    @MainActor
    private func chooseAvatarImageFile() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "选择头像图片"
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func messageColorSwatchButton(_ swatch: UserMessageColorSwatch) -> some View {
        let isSelected = settings.userMessageCustomHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
        return Button {
            settings.userMessageCustomHex = swatch.hex
        } label: {
            ZStack {
                if isSelected {
                    Circle()
                        .stroke(DS.Color.accent, lineWidth: 1.5)
                        .frame(width: DS.Size.swatchDot, height: DS.Size.swatchDot)
                }
                Circle()
                    .fill(AppSettings.swatchPreviewColor(hex: swatch.hex))
                    .frame(width: DS.Size.iconMd, height: DS.Size.iconMd)
            }
            .frame(width: DS.Size.swatchDot, height: DS.Size.swatchDot)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(swatch.title)
        .accessibilityLabel("消息颜色：\(swatch.title)")
    }
}

private struct ResizableSettingsWindowHelper: NSViewRepresentable {
    final class HelperView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configure(window)
        }

        func configure(_ window: NSWindow?) {
            guard let window else { return }
            if !window.styleMask.contains(.resizable) {
                window.styleMask.insert(.resizable)
            }
            window.maxSize = NSSize(
                width: CGFloat.greatestFiniteMagnitude,
                height: CGFloat.greatestFiniteMagnitude
            )
        }
    }

    func makeNSView(context: Context) -> HelperView {
        HelperView()
    }

    func updateNSView(_ nsView: HelperView, context: Context) {
        nsView.configure(nsView.window)
    }
}
