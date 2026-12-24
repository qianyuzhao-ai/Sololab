# SoloLab · macOS 27 原生前端（`Sololab-Swift`）

主窗口通过同仓 Rust 内核和 ACP v1 连接本机 Antigravity、Codex、Grok Build 和 Pi。所有 CLI 交互遵循[仅使用 ACP 的连接规则](../docs/V1/acp-compatibility.md#连接规则)。首次使用请通过对应 CLI 完成登录。启动时查找 PATH、`~/.local/bin`、`/opt/homebrew/bin` 和 `/usr/local/bin`。

## Codex 接入

- Sololab 只启动 `codex-acp` 适配器。已安装适配器时，可在“设置 → Agent 与 ACP → Codex”指定其可执行文件。请勿填写普通 `codex` 路径。
- 本机已有 Node.js、npm 和 Codex 时，可在仓库根目录执行 `./scripts/install-codex-acp.sh` 安装项目验证过的 `@agentclientprotocol/codex-acp@2.16.1`。脚本在 `~/.local/share/sololab/bin/codex-acp` 创建独立入口。更换 Node.js 安装路径后可重新执行脚本。
- 在输入框中选择 Codex。已有上下文时切换会新建对话，原会话和草稿保留在原 CLI。侧栏可通过 Codex 标识或搜索区分来源。

## 在当前会话使用 Chrome

1. 安装 Node.js 和 npm 后，从仓库根目录运行 `./scripts/install-browser-mcp.sh`。该脚本只安装到当前用户的 Sololab 目录。
2. 在 Chrome 144 或更高版本打开 `chrome://inspect/#remote-debugging`，启用远程调试。建议使用独立的测试配置。Agent 可能访问其他标签页和已登录的账号，并将网页内容发送给模型。
3. 选择 Codex ACP 2.16.1 或 Antigravity 1.6.2，在输入框点击地球图标，选择「允许本会话」。发送任务后，在 Chrome 中确认连接请求。「已授权」仅表示当前会话获准使用工具。
4. 停止当前轮次会保留授权。要移交给其他会话，请选择「撤销授权」或「停止并撤权」。若无法确认断开，请在 Chrome 中关闭远程调试。

详见[浏览器操作方案](../docs/V1/browser-automation.md)中的隐私范围和验证限制。

## Grok Build 和 Pi 接入

- Grok Build 使用原生 `grok agent stdio`。在“设置 → Agent 与 ACP”选择路径时，只需选择 `grok` 可执行文件，应用会补上 ACP 参数。
- Pi 使用 [svkozak/pi-acp](https://github.com/svkozak/pi-acp)。安装 Pi、Node.js、npm 和 Rust 工具链（含 Cargo）后，在仓库根目录执行 `./scripts/install-pi-acp.sh`。脚本会先通过 Rust 内核校验 0.0.36 的 ACP 握手与能力，再启用 `~/.local/share/sololab/bin/pi-acp`。请勿将路径指向普通 `pi`。
- 在“设置 → Agent 与 ACP”检查连接状态。选择新入口时会自动重新握手并刷新模型列表。若该 Agent 正在回复，切换会推迟到回复结束。可在输入框切换 CLI，或在“设置 → 通用”设置默认 CLI。
- “设置 → 用量统计”和菜单栏总览共用本机保存的 ACP 轮次。账户额度单独协商，未提供可识别周期额度时隐藏对应行。悬停总览的刷新按钮可查看原因。

### 使用 Pi

- 点击模型名可以搜索服务商、名称或完整 ID。按 ↑ ↓ 移动，回车选中，Esc 先清空搜索再关闭。面板支持收藏、最近 5 项和思考强度设置。输入框和设置页使用同一个模型面板。
- 受管入口支持文本附件和图片。自定义入口缺少内嵌上下文能力时，发送前可预览转换后的文本，取消会保留草稿。运行中插话按 ACP 回执处理，无法确认是否送达时会暂停队列，避免重复发送。
- 工具执行前是否询问由 Pi 扩展决定。支持确认和单选题，依赖终端界面的扩展可能需要回到终端操作。Pi 暂不提供 Chrome 授权。
- 检测到扩展切换会话后，可点“刷新侧栏”查找新分支。选择“从原分支同步”会按原 ID 更新记录，并将切换前的只读快照保存在“设置 → 已归档聊天”。草稿和队列会保留。
- `./scripts/check-pi-acp.sh` 只做握手校验。`./scripts/test-pi-acp.sh` 还会下载并校验示例扩展，在隔离目录使用测试模型运行真实 ACP 场景，不消耗模型额度。详见 [Pi 适配验收记录](../docs/V2/pi-adaptation.md)。

## 运行、测试与设计系统校验

需要完整 Xcode 和稳定版 Rust 工具链。首次检出及每次修改 Rust 后，在仓库根目录执行 `./scripts/build-core.sh`。生成本地 XCFramework 和 UniFFI 绑定后再打开 Xcode。

- **构建并启动应用**：`./scripts/run-app.sh`（或在 Xcode 打开 `app/Package.swift`），脚本会自动构建 Rust 并生成临时签名的 `app/.build/Sololab.app`。
- **编译与单元测试**：`swift build --package-path app` / `swift test --package-path app`。
- **设计系统生成与校验**（详见根目录 [`DESIGN.md`](../DESIGN.md) 与 [`AGENTS.md`](../AGENTS.md)）：
  - 修改 `DESIGN.md` 后重新生成令牌：`swift scripts/ds-theme.swift`
  - 修改任何 Swift UI 代码后执行静态规范校验：`swift scripts/ds-validate.swift`

## 打包供本机安装的 Release 版

在仓库根目录运行以下命令，版本号可省略，默认使用 `0.1.10`。

```bash
./scripts/run-app.sh --release 0.1.10
```

脚本以 Release 配置编译 Rust 和 Swift，打包应用图标，默认使用钥匙串中的 Apple Development 身份签名应用和磁盘映像并校验。Apple Silicon 上的输出默认位于 `~/Downloads/SoloLab-0.1.10-arm64.dmg`（可通过环境变量 `SOLOLAB_PACKAGE_DIR` 指定其他输出目录）。重复构建同一版本会替换输出目录内的同名安装包。

1. 退出正在运行的 Swift 开发版。开发版和本机 Release 版共用偏好设置及 `~/Library/Application Support/Sololab/sololab.db`。
2. 打开 DMG，将 `SoloLab.app` 拖到 `Applications`。
3. 推出磁盘映像，从“应用程序”打开 `SoloLab`。各 CLI 和 ACP 适配器沿用本机安装。

默认包供本机 macOS 27 或更新版本使用。对外分发时，使用已配置的 notarytool 钥匙串配置名运行以下命令，脚本会选择 Developer ID Application 身份，签名后提交 DMG 公证、附加公证票据并验证。若有多个身份，可用 `SOLOLAB_MAC_IDENTITY` 指定证书完整名称或 SHA-1 指纹。

```bash
SOLOLAB_NOTARY_PROFILE="配置名" ./scripts/run-app.sh --release
```

切回调试开发时运行 `./scripts/run-app.sh --build-only`，脚本会重新生成 Debug 版 Rust 桥接库。

## 快捷键与核心交互

- `⌘N` 新建无项目分组会话，`⌃⌘S` 折叠/展开侧栏，`⇧⌘D`（或点击侧栏左下角实验瓶按钮）打开设计系统规范总览（`DesignLab`）。
- 侧栏与主画布交界处支持 `200–360pt` 手动拖拽调宽（双击恢复默认 `240pt`）；右键点击项目文件夹或对话可打开原生浮层菜单（支持切换 8 种 macOS 文件夹主题色及卡片联动染色、置顶、内联重命名、归档等）。
- `Return` 发送，`Shift + Return` 换行。从访达把本地图片、视频或其他文件拖入输入框，或点回形针多选。在输入框上方横向浏览附件缩略图，点击缩略图用 macOS「快速查看」预览，点击右上角的 × 移除附件。可以只发送附件。
- 发送后可在消息气泡里点击缩略图放大查看或播放。预览使用原路径下的当前文件，重启后仍可用。原文件移走或无法读取时显示不可用提示。只有文件名的旧消息和从 ACP 导入的附件仍显示文件标签。
- 每条消息按添加顺序内嵌最多 5 MiB 的图片和 256 KiB 的 UTF-8 文本。单张图片超过 5 MiB 或超过本条消息剩余的图片额度时，自动发送原图的本地文件链接，无需压缩或确认。视频、其他二进制文件和超出额度的文本也通过 ACP 发送本地文件链接。请保留原文件直到 Agent 读取完毕，读取和分析取决于 Agent 的文件权限和能力。若 ACP 入口不支持所需的图片或内嵌文本能力，应用会提示并保留草稿。
- 左下角添加真实目录。在文件夹里新建会话时，CLI 的工作目录为所选路径。新建的无项目会话使用 ~/Library/Application Support/Sololab/Sessions/ 下的独立目录。工作目录不限制 CLI 的文件访问范围。
- 支持恢复的 ACP 入口 每轮结束后释放进程，下次发送按原 sessionId 和工作目录加载。CLI 可能按本机规则执行命令或修改文件。只有 CLI 发出的审批请求才会显示选项，Sololab 不自动批准。准备阶段停止会撤销发送，已发起的轮次通过 `session/cancel` 停止，超时后关闭进程。
- 项目路径、显示名称、颜色、排序和置顶信息由 Rust 保存在 `~/Library/Application Support/Sololab/sololab.db`，首次启动自动读取原 UserDefaults 布局。聊天记录、草稿、附件路径和当前选择也保存在这个本地数据库。侧栏归档和删除只移除本地记录。
- 启动时先显示本地缓存，后台通过 ACP 并行连接 Antigravity、Codex、Grok Build 和 Pi。启动动画最多显示 1.2 秒，超时后仍可查看本地记录和编辑已有会话的草稿。
- 默认在启动和回到前台时自动检查会话列表。优先同步当前会话和每个 CLI 最近 3 条会话，已缓存且更新时间未变的会话跳过正文回放。其他会话选中时按需加载。在设置中关闭「自动同步最近会话」后，启动时只准备 ACP 连接。
- Antigravity、Codex、Grok Build 和 Pi 会话直接出现在侧栏。工作目录匹配已有项目的会话归入该项目，其余与独立聊天混排。可按标题、目录或会话 ID 搜索。归档后保留本地隐藏标记，刷新不会重新添加。再次发送时仍会核对原会话和工作目录。复制会话 ID 后，可在终端中自行选择原会话继续。Sololab 只通过 ACP 读取后续内容。请交替使用两个客户端，避免同时向同一会话发送。
- 失去 CLI、目录或登录状态时仍能查看本地记录。回放缺少轮次或提问不一致时保留本地内容并停止续接。应用不会自动重发中断的消息或恢复过期审批。
- `swift test --package-path app` 默认离线。运行 `SOLOLAB_LIVE_AGY=1 swift test --package-path app --filter liveAntigravity` 可在独立会话目录验证双轮对话，会使用当前登录账号的模型额度。

## 代码结构

SwiftPM 通过 `SololabCore` 和 `sololab_coreFFI` 静态链接 Rust，使用可执行目标 `Sololab`（`Sources/`）与测试目标 `SololabTests`（`Tests/SololabTests/`）。`SololabApp.swift` 组装工作台状态和四个 CLI 的 ACP 连接。

- `DesignSystem/`
  - `DesignTokens.generated.swift`：由根目录 `DESIGN.md` 生成的 `DS.Color`、`DS.Typography`、`DS.Radius`、`DS.Space`、`DS.Size`、`DS.Shadow`、`DS.Motion` 令牌。
  - `ComponentMeta.swift` 与 `Components/`：7 个通用基础组件（`ActionButton`、`AgentBadge`、`ContextPill`、`IconButton`、`SearchField`、`SettingRow`、`SidebarRow`）及其配套 `*.meta.swift` 元数据契约。
  - `DesignLab.swift` 与 `KitchenSink/`：设计系统规范总览全景检视页（7 大检视分区）。
- `EngineBridge/` 定义 `CoreEngineClient` 和唯一实现 `RustCoreEngineClient`。Swift 提交输入并渲染快照。[Rust 内核](../core/README.md)负责会话和业务逻辑，详见[架构方案](../docs/V1/architecture.md)。
- `Store/`：`Conversation` 数据模型（项目分组、文件夹主题色、置顶、无分组会话）与 `WorkbenchStore` 状态管理。
- `Window/`：`Workbench` 窗口骨架、单行顶栏、侧栏拖拽调宽手柄与全局快捷键。
- `Features/`：按 `Sidebar`（含 `SidebarContextMenu`）、`FocusSession`（`ConversationView`、`BlockView`）、`Composer`（`Composer`、`Editor`）和 `AgentRegistry`（`AgentPicker`）组织业务视图。
- `Tests/SololabTests/`：`AntigravityTests` 与 `WorkbenchStoreTests` 单元测试。
