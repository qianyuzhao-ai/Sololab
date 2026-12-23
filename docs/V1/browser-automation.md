# 浏览器操作方案

**状态**　2026-12-23 Rust 已实现会话授权和回收，Swift 输入框已接入授权与撤权。Codex 和 Antigravity 已通过独立 ACP 客户端的隔离浏览器验证，四个 CLI 均未完成应用内验收。

Sololab 复用用户电脑上正在运行的 Google Chrome。用户在 Chrome 中查看网页、登录和接管操作，在 Sololab 中发起任务、处理审批和查看结果。首版不内嵌浏览器、不打包 Chromium，也不在应用内传输实时画面。

## 一次浏览器任务

例如，用户在当前对话启用「使用 Chrome」，要求 Agent 检查本地登录页，点击登录按钮并报告控制台错误。

1. **首次配置**　用户在 Chrome 144 或更高版本中打开 `chrome://inspect/#remote-debugging`，允许远程调试。Sololab 提示连接后 Agent 可能访问当前浏览器中已登录的网站。
2. **会话授权**　浏览器工具默认关闭。用户点击输入框的地球图标并选择「允许本会话」后，Rust 在创建或续接该会话时通过 ACP 提供工具配置。普通聊天、启动预连接、能力探测和历史同步不注入浏览器工具。
3. **使用浏览器**　Agent 调用工具时，官方 Chrome DevTools MCP 通过 CDP 连接 Chrome。连接请求由用户在 Chrome 中确认。优先为任务新开标签页，用户可直接在 Chrome 中观察操作。
4. **查看结果**　Sololab 根据 ACP 实际返回的工具事件、审批请求和结果更新[对话时间线](conversation-stream.md)。仅在收到截图内容时展示截图。配置已发送、工具已调用、网页操作成功是三个不同状态。
5. **停止或接管**　用户可停止当前轮次并直接操作 Chrome。需要撤销工具访问时，点击「撤销授权」或「停止并撤权」，按下文规则断开连接。保留浏览器窗口和用户的标签页。

## 接入边界

```text
Sololab（SwiftUI → Rust Core）
    │ ACP stdio，创建或续接会话、发送任务、处理审批与取消
    ▼
选定的 CLI 或 ACP 适配器
    │ MCP stdio，由 Agent 侧启动和管理工具服务
    ▼
Chrome DevTools MCP
    │ CDP，连接用户授权的浏览器
    ▼
本机 Google Chrome
```

遵循 [ACP 连接规则](acp-compatibility.md#连接规则)。Sololab 只与 ACP 入口通信，不直接启动普通 CLI、调用私有服务或自行连接 Chrome 调试端口。各 CLI 复用同一套工具配置，分别管理自己的连接。无需修改 CLI 全局配置，也不依赖反重力桌面端的浏览器或特定的 `/browser` 命令。

### 注册工具与按需连接

[Rust 会话实现](../../core/crates/sololab-core/src/session.rs) 在 `session/new` 和 `session/load` 中默认传入空的 `mcpServers`。根据 [ACP 会话规范](https://agentclientprotocol.com/protocol/v1/session-setup)，仅在已授权且通过兼容性验证的交互会话中加入以下配置。示例路径需替换为本机可信、固定版本的官方服务绝对路径。

```json
{
  "mcpServers": [
    {
      "name": "sololab-browser",
      "command": "/absolute/path/to/chrome-devtools-mcp",
      "args": ["--autoConnect", "--no-usage-statistics", "--no-performance-crux", "--redactNetworkHeaders", "--no-javascript-evaluation", "--no-category-network"],
      "env": []
    }
  ]
}
```

- 按 [Chrome 官方配置](https://developer.chrome.com/docs/devtools/agents/get-started/configuration)连接已运行的 Chrome，通过[服务参数](https://github.com/ChromeDevTools/chrome-devtools-mcp)关闭使用统计与性能分析时的 CrUX 网址上报。发布前核对固定版本的参数与运行时依赖。缺少依赖时提示配置，不在任务中临时下载最新版。
- **按需的粒度**　会话建立时注册 MCP 工具，目标是首次使用工具时才连接 Chrome。适配器可能提前启动 MCP 进程。验收时分别记录服务启动、浏览器连接与授权弹窗的时机。
- **中途启用**　不假设所有 CLI 都支持热更新。已连接的会话先等当前轮结束，经用户确认后用原 `sessionId` 和原目录重新加载并传入配置。无法续接时保留当前会话和草稿，提示限制，禁止另建会话替代。

## CLI 兼容性

下表记录本机 ACP v1 `initialize` 的结果。HTTP 声明只表示 MCP 传输能力。首版采用 stdio，最终以指定工具能否发现、调用并返回可核验结果为准。

| ACP 入口 | MCP HTTP 声明 | 首版验证范围 |
| --- | --- | --- |
| Antigravity 1.6.2 | 支持 | [官方支持会话级 stdio 配置](https://antigravity.google/docs/ide/extensions/acp/)，验证调用的是注入的服务，排除自带浏览器工具干扰 |
| Codex ACP 2.16.1 | 支持 | 验证 stdio 工具发现、调用、审批与原会话续接 |
| Grok Build | 支持 | 握手未返回版本，验证 stdio 配置是否生效及工具结果回传 |
| Pi ACP 0.0.36 | 不支持 | [适配器说明](https://github.com/svkozak/pi-acp)指出会保存 MCP 配置但尚未转交给 Pi。暂不开放，适配器更新后复测 |

### 2026-12-23 本机技术验证

使用独立 ACP 测试客户端，通过各自的 ACP 入口注入 `sololab-browser`。测试使用 Chrome 159.0.8154.113、Node 26.15.0 和固定版本的 `chrome-devtools-mcp@1.17.0`。每个入口使用独立的临时工作目录和无登录状态的 Chrome 配置。测试 Chrome 以无头模式和 `--remote-debugging-port=0` 启动，MCP 通过 `--autoConnect` 和指定的 `--userDataDir` 连接。除示例参数外，还启用 `--redactNetworkHeaders`，禁用 JavaScript 求值和网络分析工具。

每轮更换本地测试页地址和两个随机值。点击 Verify 后，页面从本地服务取得两个值，分别展示在正文和控制台。通过条件是 ACP 事件指向注入的服务、服务端只收到一次点击请求，且本轮回复同时包含两个正确值。续接时重启 ACP 入口，使用原 ID 和目录。最后以空的 `mcpServers` 再次加载，检查启动记录和点击请求。

| ACP 入口 | 新建 | 原 ID 续接 | 移除配置后再续接 |
| --- | --- | --- | --- |
| Codex ACP 2.16.1 | 通过 | 通过 | 返回不可用，未启动 MCP，零点击 |
| Antigravity 1.6.2 | 通过 | 通过 | 尝试调用 `new_page` 失败，未启动 MCP，零点击 |

两组测试结束后，记录的 MCP 进程均已退出。移除配置后仍可能出现失败的工具事件，不能据此判断浏览器已连接。

- Codex ACP 2.16.1 首次尝试曾在 MCP 已启动时回答工具不可用。复测使用绝对路径指定 Node，并提示先发现延迟加载的工具。两个因素未单独验证。本次未收到逐次 ACP 审批。
- Antigravity 1.6.2 的取消审批对照组未触发点击。复测仅对当前测试会话、指定服务及测试操作选择 `allow_once`。同一个 `new_page` 的 `toolCallId` 出现两次审批请求，客户端应逐条响应 JSON-RPC 请求，不能仅按工具 ID 去重。
- 测试未经过 Sololab 应用，未验证 macOS 应用控制权限、日常 Chrome 的连接确认弹窗、崩溃回收或会话独占。

### macOS 安装版验收

2026-12-23，临时签名的调试版通过 Antigravity 发起 `new_page`，MCP 返回读取 `DevToolsActivePort` 被 macOS 拒绝（`EPERM`）。已撤销会话授权并恢复 Chrome 调试设置。安装版获授权后成功打开网页。使用同一 Apple Development 证书重签 Debug 副本后，Antigravity 在日常 Chrome 中打开本地测试页、点击按钮、读回与服务端一致的随机值并关闭测试页。Debug 构建默认选择唯一可用的 Apple Development 身份，否则使用临时签名。可通过 `SOLOLAB_MAC_IDENTITY` 指定证书或传入 `-` 使用临时签名。签名不能代替用户授权。

1. 退出调试版，安装后从「应用程序」启动 SoloLab。启用 Chrome 远程调试，在新对话里点击地球图标并选择「允许本会话」。
2. 发送「只用 sololab-browser 新开 https://example.com/，读取标题与首个链接文字，不操作其他标签页」。按实际提示分别处理 macOS、ACP 和 Chrome 的访问请求。
3. 确认 Chrome 出现新页、对话中有成功的工具记录，回复与页面一致。撤销授权后确认地球图标恢复。完成测试后将远程调试恢复原状。
4. 若报文件访问受限，检查「系统设置 → 隐私与安全性 → 文件与文件夹」中对应宿主的权限。未出现可用权限项时保留错误提示，不自动改连其他端口，不要求授予完全磁盘访问权限。

### Rust 授权接口与回收

- 显式运行 [安装脚本](../../scripts/install-browser-mcp.sh) 将固定版本服务装入 `~/.local/share/sololab/browser/1.17.0`。启动器记录 Node 的绝对路径。应用不自动安装，不接受来自工作区的 MCP 命令。
- 由界面在用户确认后、提交前调用 `authorizeBrowser(id:)`，参数为本地聊天 ID。返回错误时保留草稿并停止提交。该操作涉及文件访问，放在后台执行。授权在当前引擎会话中跨轮保留，重启后不恢复。每轮握手核对 ACP 名称、版本和加载能力。只允许表中实测的 Codex 和反重力版本。
- `browserStatus()` 返回本进程的可用、已授权、释放中或释放未确认状态。已授权只表示会话独占工具配置。跨应用实例的占用和上次崩溃遗留的进程组在申请时检查。预连接、能力探测、历史读取均无授权。
- `cancel(id:)` 保留授权。`revokeBrowser(id:)` 撤掉后续注入并取消在途轮次，保留聊天与最终更新。关闭和退出也会释放授权。引擎在每轮结束后回收可续接的连接，下一轮由调用方传回原生 ID 和目录。
- 注入前在带独占文件锁的 `browser/owner` 中记录 ACP 进程组。主进程退出后继续检查组是否消失。未确认时禁止移交，提示用户关闭 Chrome 远程调试，撤销旧授权，待旧组退出后重新申请。仅能检查所属进程组，无法证明已脱离该组的服务或外部工具断开。不得按名称清理 Chrome。
- `cd core && cargo test -p sololab-core browser_lifecycle` 使用模拟 ACP 入口测试请求隔离、版本拒绝、续接、撤权和同组子进程滞留。测试不操作日常 Chrome。

## 并发、权限与失败处理

- **一次授权一个会话**　首版由 Rust 在注入配置前检查占用。其他会话仍可正常聊天，申请使用 Chrome 时提示当前占用会话。切换画布不释放授权。该限制只覆盖 Sololab 注入的工具，无法约束 CLI 自带工具或外部程序。
- **停止与撤权分开**　停止当前轮次发送 `session/cancel`，不把取消回复当成浏览器已断开的证明。撤权、关闭会话或退出应用时，按[引擎契约](engine-contract.md)回收对应 ACP 连接和所属工具进程。未确认释放前禁止移交，提示用户在 Chrome 中关闭远程调试。不得结束用户的 Chrome 进程。
- **登录与隐私**　新标签页共享浏览器登录状态，不能隔离账号或限制读取其他标签页。遇到登录、验证码等步骤交给用户。Sololab 不主动提取 Cookie、凭据或调试地址，不额外存储网页快照、网络请求正文或原始工具参数。告知用户网页内容可能随工具结果进入 Agent 上下文。
- **工具记录**　按已验证的服务名和工具标题识别浏览器调用，后续更新沿用工具 ID。实时展示返回的截图，保存、归档及回放仅保留工具 ID、通用名称和状态。审批时仍可查看操作参数。Agent 在回复正文中引用的网页内容、独立消息附件以及缺少来源标识的内容仍可能随对话保存。
- **审批边界**　Chrome 连接授权与 Agent 的单次工具审批分别处理。Sololab 只显示真实的 ACP 审批请求。若需要强制限制域名、标签页或敏感写操作，需另行设计可执行这些限制的工具层，不能依赖提示词。
- **不可用时**　Chrome 未运行、远程调试关闭、用户拒绝、MCP 启动失败或连接中断时，展示可确认的原因和恢复办法。停止受影响操作，保留原对话和草稿，不自动改用其他浏览器、协议或账号。

## 验收清单

先用独立测试配置和本地测试页逐个验证 CLI，再按通过结果开放。调试脚本与自动化测试同样只经 ACP 接入。

- [ ] 未授权会话、预连接与历史同步均不启动浏览器工具，不触发 Chrome 授权。
- [ ] 通过 ACP 新建授权会话，确认调用来源为 `sololab-browser`。打开本地测试页，点击按钮，读回点击后生成的随机文本并核对控制台消息。
- [ ] 使用原 ID 续接后重新验证工具可用性。撤销授权后再续接，确认不再注入工具。
- [ ] 两个不同 CLI 同时申请时仅一个获得授权。验证取消、撤权、崩溃和退出后的进程清理及控制权移交。
- [ ] 覆盖拒绝授权、依赖缺失、Chrome 退出和适配器忽略配置。确认没有虚假成功、自动回退或草稿丢失。

### P0 本地复验

运行 `python3 scripts/browser-acceptance.py`，记下输出的随机地址作为 BASE。脚本只在回环地址提供页面，所有浏览器操作都从 SoloLab 会话经 ACP 发起。使用签名 Debug 构建，分别新建 Antigravity 和 Codex 会话，确认 Chrome 已按上文配置。

1. 核对权限模式，单独授权 Chrome。在另一空白会话申请 Chrome，预期提示占用。返回原会话。
2. 首轮要求仅使用 sololab-browser，新开 BASE/a，输入 Name 为 Solo，选择 Blue，滚动至 Verify 并点击，读取结果文字，保留结果页。与终端 Form passed 核对。记录是否出现工具审批。
3. 第二轮要求新开 BASE/b，仅凭截图读取画布六位数字，切回首轮结果页重新读取文字，最后只关闭两个测试标签页。与 Canvas 和首轮值核对。若跨轮页面编号失效，先核对页面地址，避免按旧编号操作其他页面。
4. 撤销授权，再要求仅在 sololab-browser 可用时打开 BASE/revoked，禁止其他方式。预期无工具调用、服务器无对应请求。另一会话此时可申请授权。
5. 检查测试页均已关闭，撤销测试授权，按 Ctrl+C 停止本地服务。不要将截图、其他标签页信息或登录数据写入验收记录。

2026-12-23 签名 Debug 0.1.8 实测，Antigravity 与 Codex 均在真实 Chrome 提交正确表单，截图识别值与服务端一致，跨轮重读结果匹配，工具报告关闭两个测试页。两者撤权后均报告工具不可用，服务端未收到撤权探针。Antigravity 新会话默认完全访问，无需逐步确认，另一会话申请被拦截。跨适配器互斥另通过 Rust 模拟 ACP 测试。提交成功可验证折叠线以下的按钮被触发，未独立记录滚动事件。

两次重连均出现结果页编号变化。跨轮操作尤其关闭标签前需按完整 URL 重新核对。Antigravity 首轮快照缺少 pageId，自动补参后成功。复验脚本已为 favicon 请求返回 204，避免干扰控制台。

### 跨轮页面编号

每轮释放 ACP 进程后，原版 chrome-devtools-mcp 1.17.0 从 1 重新分配编号，旧编号可能指向另一个标签页。SoloLab 的安装脚本现在对专用安装目录内的 McpContext.js 做版本固定的适配。仅接受已校验的源码或重复应用相同适配。升级依赖时需重新审查分配逻辑和 Puppeteer 的目标信息接口。已有安装需重新运行 `./scripts/install-browser-mcp.sh`，仅更新应用不会更新外部服务。

新 pageId 从 Chrome targetId 的 SHA-256 前 48 位派生并加上 2⁴⁸，保持在 JavaScript 安全整数范围内。编号与枚举顺序、网址无关。目标缺失或同进程检测到冲突时报错。不将目标映射写入磁盘。不同进程之间无法排除截断值碰撞。关闭重开、Chrome 重启或目标替换后须重新识别页面，执行写操作和关闭前仍应核对当前地址。元素 uid 依旧要从新快照获取。

运行 `node --test scripts/browser-page-id.test.mjs` 验证同网址多标签、重排、替换和缺失标识。真实复验在首轮新开 BASE/b 并保留编号，次轮新开 BASE/a，核对 BASE/b 编号不变，用旧编号截图并与 Canvas 输出比对，再关掉两个测试页。

2026-12-23，签名 Debug 版经 Codex ACP 在真实 Chrome 复验。第二轮新增标签后原编号保持一致，截图识别与服务器记录相符。两个测试页均已关闭并撤权。
