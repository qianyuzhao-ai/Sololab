# 截图、标注与屏幕翻译方案

**状态**　2026-12-23 草案，尚未实现。拟基于 macOS 原生 `ScreenCaptureKit`、非破坏性矢量标注画布与 **DeepSeek Flash**（`deepseek-flash`）多模态视觉 API 实现。

Sololab 提供面向开发者的轻量一体化「截屏 → 矢量绘图与隐私脱敏 → 即时视觉翻译 / 一键贴入对话」体验：无论是截取 UI 异常喂给 Agent、涂抹日志中的敏感密钥，还是框选英文报错堆栈与技术文档即时查看中文译文，均可在同一套原生快捷键闭环中完成。

---

## 与 ACP 约束的边界

Sololab 与所有 Agent CLI 的通信仍严格遵守 [ACP 连接规则](acp-compatibility.md#连接规则)：

- **仅作本地输入与阅读辅助**：截图与绘图模块只在本地生成标准 PNG 图像或写入系统剪贴板；用户选择「贴入对话」时，仅作为普通本地文件追加至 `Conversation.files`，复用既有 Rust ACP `image` / `resource_link` 附件传输链路。**绝不**绕过 ACP 向任何 CLI 注入私有指令、模拟终端或抓取 CLI 本地存储。
- **翻译能力与 Agent 会话隔离**：屏幕翻译由 Swift 客户端直连 DeepSeek 官方 REST API（`https://api.deepseek.com/chat/completions`，模型 `deepseek-flash`）完成单轮图文翻译，仅服务于悬浮译文阅读、复制或填入 `Composer` 草稿，**不替代** ACP 会话引擎，也不写入 `sololab.db` 的 `chats` 会话记录。
- **凭据完全隔离**：DeepSeek API Key 由用户在「设置 → 截图与翻译」中单独配置，通过 `KeychainSecretStore` 独立保存在 macOS 登录钥匙串，**不读取、不提取、不复用**任何 CLI（Antigravity / Codex / Grok / Pi）的令牌、Cookie、配置文件或环境变量。
- **按需截屏与零静默采集**：仅在用户主动触发截图快捷键或点击输入框截图按钮时瞬时捕获当前屏幕帧，无后台定时录屏；放弃截图或移除草稿附件后即时释放内存与临时缓存。

---

## 一、核心场景与完整交互流程

### 1.1 触发入口与双模式设计

为兼顾高频键盘流与可视化发现性，提供两类正交入口（均可在设置中开关或自定义键位）：

1. **快捷键触发（主力，纳入统一 `ShortcutRegistry`）**
   - **区域截图与标注**（默认 `⌥A`）：冻结屏幕帧，进入窗口智能高亮 / 自由框选 → 矢量绘图与打码 → 可选点击「译」翻译、复制、保存或按 `⏎` 直接贴入当前 Agent 对话。
   - **截图即翻译**（默认 `⇧⌥A`）：专为阅读外文文档、终端报错弹窗与海外产品 UI 设计——框选松手后自动关闭全屏遮罩，在原选区旁弹出轻量非阻塞的流式翻译浮窗，无需多点一次工具栏。
2. **`Composer` 输入框工具栏入口（可选，默认开启）**
   - 在 [Composer.swift](../../app/Sources/Features/Composer/Composer.swift) 底部左起附件按钮 `IconButton("paperclip", ...)` 右侧并列 `IconButton("viewfinder", label: "截图并标注")`；
   - 支持「从输入框发起截图时自动临时隐藏 Sololab 主窗口」（默认开启），方便直接截取背后的浏览器、终端或设计稿，完成或取消后自动恢复 Sololab 窗口焦点并定位至 `Editor`。

> **作用范围演进**：Phase 1 默认在 Sololab 前台激活时通过应用内热键与工具栏触发（无需辅助功能权限）；同时允许用户在设置中主动开启「全局截图快捷键」（使用 Carbon `RegisterEventHotKey` 注册，无需 Accessibility 输入监听权限即可跨应用唤起截屏与快译）。

### 1.2 全链路交互五步闭环

```mermaid
flowchart LR
    Trigger["触发截图 ⌥A / ⇧⌥A"] --> Freeze["瞬时冻结多屏 Retina 帧"]
    Freeze --> Select["窗口高亮单击 或 自由拖拽框选"]
    Select --> Branch{"触发模式"}
    Branch -->|"⇧⌥A 截图即翻译"| QuickTrans["释放遮罩 · 弹出独立流式快译卡"]
    Branch -->|"⌥A 截图与标注"| Edit["选区微调 + 悬浮矢量绘图/脱敏工具栏"]
    Edit -->|"点击 译"| InplaceTrans["选区旁展开 DeepSeek Flash 翻译卡"]
    Edit -->|"⏎ 贴入对话"| Attach["合成 Retina PNG → 挂入 Composer 附件栏"]
    Edit -->|"⌘C / ⌘S"| Export["写入系统剪贴板 或 保存文件"]
    InplaceTrans -->|"插入译文 / 图+译文贴入"| Attach
```

#### 1) 瞬时冻结帧（Zero-Lag Screen Freeze）

- 按下快捷键的同一帧，客户端并行调用 `ScreenCaptureKit` 捕获所有已连接 `NSScreen` 的原生物理像素快照（2x / 3x Retina），并在每块屏幕上铺设无边框全屏 `NSPanel`（层级高于菜单栏与普通悬浮窗）直接渲染静态冻结帧。
- **核心收益**：按下瞬间画面即定格，动态消失的 Hover 菜单、Tooltip、下拉列表和报错 Toast 均可从容框选；同时通知 `NotchCoordinator` 在截屏期间静默顶部 `QuotaNotch` 悬停吊坠，避免误截自身浮层。

#### 2) 智能窗口探测与自由框选

- **悬停自动识别窗口**：鼠标未按下移动时，基于截图前同步采集的 `CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)` 窗口层级表，自动高亮当前光标下的应用窗口或独立弹窗边界，**单击即可精准选中整窗**。
- **拖拽自由选区**：按下左键拖拽立即切换为自由矩形框选；选区外覆盖柔和暗色遮罩，选区内保持原图亮度。
- **像素放大镜（Loupe）与尺寸徽章**：
  - 拖拽选区或移动角落控制点期间，光标旁跟随显示 `8×` 像素网格放大镜，底部附带物理像素坐标与中心像素 HEX 色值（未框选态下按 `C` 可直接复制当前像素色值并退出，顺带满足前端/UI 取色高频需求）；
  - 选区左上角实时显示逻辑点与物理像素尺寸胶囊（如 `640 × 380`）。

#### 3) 选区二次微调

- 松开鼠标后不立即结束，选区四周浮现 8 个控制手柄：支持拖拽边缘/四角微调范围、在空白处拖拽整体平移选区、按住 `⇧` 锁定宽高比，以及使用键盘方向键做 `1pt`（`⇧+方向键` 为 `10pt`）像素级校准。
- 在选区外部暗色空白处重新按下拖拽可重绘选区；按 `Esc`（无选中标注对象时）或右键单击空白处立即取消截屏。

#### 4) 悬浮工具栏布局

选区下方间距 `8pt` 处自动吸附展开单行 Liquid Glass 工具栏（靠近屏幕底边空间不足时自动翻转至选区上方或贴于选区内侧底部）：

```text
╭───────────────────────────────────────────────────────────────────────────────────╮
│ [□] [◯] [↗] [✎] [①] [T] [▦] │ [• ● ⬤] [🔴🟠🟡🟢🔵⚪] │ [↩] [↪] │ [译] │ [⬇] [📋] [✕] [✓ 贴入对话 ⏎] │
╰───────────────────────────────────────────────────────────────────────────────────╯
  矩形 椭圆 箭头 画笔 序号 文字 打码   粗细三档     6 色调色板     撤销 重做   翻译   保存 复制 取消   主动作出口
```

- 左侧为 **7 项绘图与脱敏工具**（单击激活，再次单击切回选区/对象移动指针）；
- 中部仅在激活绘图工具时平滑展开（`DS.Motion.disclosure`）**线宽/粒度三档**与 **6 色语义调色板**，保持未绘图时工具栏极致紧凑；
- 右侧为 **撤销 / 重做**、**屏幕翻译（`译`）** 以及 **保存（`⌘S`）/ 复制（`⌘C`）/ 取消（`Esc`）/ 贴入对话（`⏎`）** 四项终态动作。

---

## 二、绘图与隐私标注系统设计

针对开发者「向 Agent 指出界面问题、标注执行顺序、遮挡日志密钥」三大高频诉求，采用**非破坏性矢量对象栈（Object-based Vector Canvas）**，而非简单的位图涂鸦。

### 2.1 标注工具集规格

| 工具 | 图标 / 键位 | 几何与视觉细节 | 典型开发场景 |
| --- | --- | --- | --- |
| **矩形 / 高亮框** | `□`（`1`） | 连续圆角（`4pt`）描边矩形；按住 `⇧` 为正方形；支持切换「纯描边」与「`12%` 低透明度荧光填充」 | 框出布局错位卡片、控制台关键报错块 |
| **椭圆** | `◯`（`2`） | 平滑矢量椭圆描边；按住 `⇧` 为正圆 | 圈出图标、状态点或小尺寸异常数值 |
| **指向箭头** | `↗`（`3`） | 锥形流线箭身（尾细头宽，带抗锯齿三角箭羽），比等宽折线箭头更具现代视觉品质；按住 `⇧` 以 `45°` 增量吸附水平/垂直/对角线 | 精准指向具体按钮、间距缝隙或参数项 |
| **自由画笔 / 直线** | `✎`（`4`） | 采样点经中点二次贝塞尔曲线平滑（Midpoint Quadratic Smoothing）消除鼠标锯齿；按住 `⇧` 自动拉出笔直划线或下划线 | 快速手写圈注、给关键文案划重点线 |
| **递增序号章** | `①`（`5`） | 单击即放置实心圆底反白数字章（`1, 2, 3…` 自动递增）；**单击并拖拽**自动拉出带指向引线的序号章 | 在对话中写「按图中 ① ② ③ 顺序修改样式」 |
| **文字批注** | `T`（`6`） | 点击落点原地唤起透明 `NSTextView`，支持中英文输入法组合输入（IME Marked Text 零闪烁）；可选「高对比描边纯文字」或「圆角实心色底胶囊标签」 | 直接在图上写 `此处应为 12pt`、`点击无响应` |
| **马赛克 / 模糊脱敏** | `▦`（`7`） | 支持**矩形框选打码**与**画笔涂抹打码**两种手势；可在像素块马赛克（`CIPixellate`）与高斯毛玻璃模糊（`CIGaussianBlur`）间切换 | 彻底抹除截图中的 API Key、Bearer Token、内网域名、客户邮箱 |

### 2.2 样式控制、图层编辑与撤销机制

- **三档尺寸映射**：
  - `细（Small）`：线宽 `2pt` / 字号 `13pt` / 序号章直径 `20pt` / 马赛克块 `8px`
  - `中（Medium，默认）`：线宽 `4pt` / 字号 `16pt` / 序号章直径 `24pt` / 马赛克块 `14px`
  - `粗（Large）`：线宽 `7pt` / 字号 `22pt` / 序号章直径 `30pt` / 马赛克块 `22px`
- **6 色预设调色板**：直接对齐 `DESIGN.md` 既有高辨识度令牌——警示红（默认，`status-danger`）、活力橙（`folder-orange`）、高亮黄（`folder-yellow`）、翠绿（`status-success`）、电光蓝（`ghost-edge`）、纯白/深墨（随底图局部平均明度自动提示高对比选项）。
- **对象级二次编辑与历史栈**：
  - 每个标注项以独立 `AnnotationItem` 结构保存在数组中（含 `id`、工具类型、归一化选区相对坐标、颜色、粗细及文本内容）；
  - 点击已有图形可高亮控制点，支持拖拽平移、调整箭头首尾端点、双击文字重新编辑、按 `⌫ (Delete)` 删除当前选中对象；
  - 内置独立 `UndoManager`：`⌘Z` 撤销上一步（含新建、移动、改色、删除），`⇧⌘Z` 重做；序号章被撤销或删除后，新落点自动顺延合理编号。
- **Retina 无损离屏合成 & 不可逆隐私擦除**：
  - 编辑期由 SwiftUI `Canvas` + CoreImage 实时预览（`60/120fps`）；
  - 导出时按源显示器真实 `backingScaleFactor`（如 `2.0`）在离屏位图上下文一次性光栅化合成：先对脱敏路径覆盖区域的源图像素执行不可逆像素化/高斯模糊替换原像素，再叠加矢量图形与文本，杜绝任何通过裁剪层或元数据还原隐私信息的可能。

---

## 三、屏幕翻译与 `deepseek-flash` 模型 API 接入方案

### 3.1 为什么采用 `deepseek-flash` 原生多模态方案

本方案直接使用 DeepSeek 官方 **`deepseek-flash`**（当前底层服务模型 `DeepSeek-V4.1-Flash-1214`）多模态视觉接口完成端到端「图像理解 + 上下文翻译」，而非传统的「本地离线 OCR 切行 → 纯文本机器翻译」两段式拼接：

| 维度 | `deepseek-flash` 规格与特性 | 对截图翻译方案的实际价值 |
| --- | --- | --- |
| **Model ID** | `deepseek-flash` | 官方稳定模型标识，原生支持图文多模态输入（`image_url` Base64 Data URI） |
| **版面与代码感知** | 端到端视觉语言理解（最高 `1M` 上下文） | 能准确区分 UI 按钮文案、多栏文档、表格、终端报错堆栈与内联代码，不会把代码标识符或左右分栏硬拼错行 |
| **极速非思考模式** | 支持显式关闭思考链（`"thinking": {"type": "disabled"}`）+ SSE 流式输出 | 跳过推理思考开销直接流式吐出译文，显著降低首字延迟（TTFT），满足即截即看的顺滑体验 |
| **协议兼容性** | OpenAI Chat Completions 兼容（`https://api.deepseek.com/chat/completions`） | 客户端直接用 macOS 原生 `URLSession.bytes(for:)` 解析 SSE，**零第三方 SDK 依赖** |
| **图像体积与计费** | 支持 PNG / JPEG / WebP，单图上限 `32 MiB`；图像按最多 **`384 tokens / 张`** 计费 | 输入标准价 `$0.30 / 1M`（错峰 `$0.15 / 1M`），输出 `$1.20 / 1M`（错峰 `$0.60 / 1M`），**单次截图翻译综合成本仅约 `$0.0002–$0.0005`** |

### 3.2 隐私优先的图像预处理管线（Redaction-First）

向云端发送截图前，客户端在内存中执行严格的两步预处理，**绝不经过任何第三方中转图床**：

1. **分离「脱敏层」与「标记层」（核心安全机制）**
   - 若用户先用**马赛克 / 模糊工具**涂抹了图中的密钥或个人信息，再点击「译」按钮：
   - 客户端发往 `deepseek-flash` 的图像 = **原始选区裁剪图 + 已烘焙的马赛克/模糊脱敏层**（同时**剔除**红框、箭头、序号等视觉标记层）。
   - 这一设计同时实现两个目标：**① 被打码的隐私像素绝不离开本机内存；② 彩色批注线条不会遮挡原文导致模型漏译或误识。**
2. **自适应分辨率与编码压缩**
   - 若选区物理长边超过 `2048px`（如 4K/5K 全屏截图），使用 `vImage` / `CGContext` 高质量等比缩放至长边 `2048px`，保证小字号代码清晰可读的同时控制上传延迟；
   - 默认编码为 PNG（UI 文字与代码边缘无伪影）；当编码后体积 `> 1.5 MiB`（如包含大面积照片或渐变背景）时自动切换为 JPEG（`compressionQuality = 0.88`），使 Base64 载荷稳定保持在百 KB 量级。

### 3.3 HTTP + SSE 接口协议契约

#### 1) 请求端点与鉴权

```text
POST https://api.deepseek.com/chat/completions
Authorization: Bearer <DEEPSEEK_API_KEY>
Content-Type: application/json
Accept: text/event-stream
```

- **超时策略**：TCP/TLS 首包连接超时 `10s`，流式分片空闲超时 `20s`；关闭选区、切换目标语言或按 `Esc` 时立即取消对应 `Task` 与底层 `URLSessionDataTask`。

#### 2) 请求载荷（显式关闭 Thinking + Base64 内联图像）

```json
{
  "model": "deepseek-flash",
  "stream": true,
  "temperature": 0.1,
  "max_tokens": 4096,
  "thinking": {
    "type": "disabled"
  },
  "messages": [
    {
      "role": "system",
      "content": "你是面向开发者的精准屏幕视觉翻译助手。请识别图片中的文字并翻译为用户指定的目标语言。\n输出规则：\n1. 保留原文的段落层级、列表结构与表格对齐（可使用简洁 Markdown）；\n2. 代码块、CLI 命令、函数/变量名、API 字段、文件路径与错误码保持原样，不强行翻译；\n3. 若图中文字主要已是目标语言，请准确提取原文，并对其中关键报错或技术术语补充不超过 3 行的简明解释；\n4. 若图中无任何可识别文字，仅回复「未检测到可翻译的文字」；\n5. 直接输出译文正文，不要包含「好的」「以下是翻译」等寒暄前缀。"
    },
    {
      "role": "user",
      "content": [
        {
          "type": "image_url",
          "image_url": {
            "url": "data:image/png;base64,<BASE64_ENCODED_REDACTED_CROP>"
          }
        },
        {
          "type": "text",
          "text": "目标语言：简体中文（zh-Hans）。展示模式：仅输出译文。"
        }
      ]
    }
  ]
}
```

- **「原文 + 译文对照」模式**：当用户在翻译卡片顶部切换至 `原文对照` 时，用户提示词切换为要求按段落交替输出 `> 原文` 与对应 `译文`（或客户端缓存首次提取结果），方便开发者直接复制英文原始报错信息去检索代码库。

> **实现前协议实测核对项**：DeepSeek API 在 Python OpenAI SDK 中通过 `extra_body={"thinking": {"type": "disabled"}}` 最终序列化为顶层 JSON 字段 `"thinking": {"type": "disabled"}`。进入 M1 编码前需用本机 DeepSeek API Key 实测直连 `POST /chat/completions`，确认顶层 `thinking.type = "disabled"` 下流式 SSE chunk 仅返回 `choices[0].delta.content`（无 `reasoning_content` 耗时），并固化离线 SSE 回放测试样本。

#### 3) 流式 SSE 解析

客户端逐行读取 `data: {...}` 帧：

- 追加 `choices[0].delta.content` 非空片段至 `@MainActor` 翻译状态流，UI 以自然排版实时增量渲染；
- 读取尾帧 `usage`（`prompt_tokens`、`completion_tokens`）用于调试诊断与可选的本地翻译用量统计；
- 收到 `data: [DONE]` 或 `finish_reason == "stop"` 时标记定稿完成；若 `finish_reason == "length"`，在卡片底部温和提示「内容较长已达单次上限」。

### 3.4 翻译浮层交互设计（`ScreenshotTranslationCard`）

```text
╭──────────────────────────────────────────────╮
│ 译文 · 自动检测 → [简体中文 ▾]   [仅译文|对照]  ✕ │
├──────────────────────────────────────────────┤
│ 无法建立到守护进程的本地连接：                   │
│ 端口 `9222` 已被另一个 `chrome` 实例占用。       │
│                                              │
│ • 请检查现有进程或更换 `--remote-debugging-port` │
├──────────────────────────────────────────────┤
│ 0.8s · deepseek-flash                        │
│ [ 复制译文 ]  [ 插入输入框 ]  [ 图+译文贴入 ⏎ ] │
╰──────────────────────────────────────────────╯
```

- **智能避让定位**：
  - 在「截图与标注（`⌥A`）」态下，翻译卡片默认锚定在选区右侧间距 `12pt` 处；若右侧超出当前显示器可见边界，按 `右侧 → 左侧 → 下方 → 选区内侧浮层` 顺序自动寻位，绝不遮挡底部绘图工具栏。
  - 在「截图即翻译（`⇧⌥A`）」态下，松开鼠标立即撤除全屏暗色遮罩并恢复桌面正常交互，仅在选区位置附近保留一张独立可拖拽的 `NSPanel` 快译卡片（右上角提供 `📌 置顶保留` 开关：未置顶时按 `Esc` 或点击外部自动收起；置顶后可悬浮在屏幕上边看译文边写代码）。
- **三项高频衔接动作**：
  1. **`[ 复制译文 ]`**：一键写入系统剪贴板，按钮即时反馈为 `已复制`。
  2. **`[ 插入输入框 ]`**：只取纯译文文本，通过 `ComposerInsertionCenter` 精准插入当前会话 `Editor` 光标处（保留原有草稿与附件，不污染剪贴板），并关闭截图层回到工作台。
  3. **`[ 图+译文贴入 ]`**：将当前（含标注/打码的）截图作为图片附件挂入 `Conversation.files`，同时将译文附在输入框草稿末尾，一键完成「报错图 + 中文上下文」准备，不自动发送，交由用户确认后走 ACP 提交。

---

## 四、状态机与异常边界处理

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> permissionRequired: 无屏幕录制权限
    idle --> selecting: 拥有权限 · 冻结多屏帧

    permissionRequired --> idle: Esc / 打开系统设置

    selecting --> editing: ⌥A 框选或单击窗口完成
    selecting --> quickTranslating: ⇧⌥A 框选完成（撤除全屏遮罩）
    selecting --> idle: Esc / 右键取消 / 按 C 取色完成

    editing --> translatingInplace: 点击「译」
    translatingInplace --> editing: 关闭翻译卡 / 继续标注
    translatingInplace --> completed: 复制 / 插入输入框 / 图+译文贴入

    quickTranslating --> completed: 复制 / 插入输入框 / 图+译文贴入
    quickTranslating --> idle: Esc / 失焦自动关闭（未置顶）

    editing --> completed: ⏎ 贴入对话 / ⌘C 复制 / ⌘S 保存
    editing --> idle: Esc / 点击取消

    completed --> idle: 清理临时帧并恢复窗口焦点
```

**关键异常与边界策略**：

| 场景 | 交互表现与兜底方式 |
| --- | --- |
| **未授予屏幕录制权限** | 不弹出空白黑屏遮罩；弹出紧凑原生引导面板说明「需要屏幕录制权限以截取画面」，主按钮 `[ 打开系统设置 ]`（直达 `Privacy_ScreenCapture`），授权后提示重启或即刻复检生效。 |
| **未配置 DeepSeek API Key 点击「译」** | 不丢失当前选区与已画好的标注！在翻译卡片位置直接展示「尚未配置 DeepSeek API Key」，提供 `[ 前往设置 ]`（先自动将当前标注截图暂存至剪贴板/草稿防丢，再打开「设置 → 截图与翻译」）或关闭卡片继续复制/贴入截图。 |
| **网络中断 / API 限流（429）/ 鉴权失败（401）** | 翻译卡片内联展示具体可读原因（如 `API Key 无效或已过期`、`请求过于频繁，请稍后重试`、`网络连接中断`）及 **`[ 重试 ]`** 按钮；若流式输出中途断开，完整保留已接收到的前半段译文并允许复制。 |
| **选区过小（`< 8 × 8 pt`）误触点击** | 若未命中可识别独立窗口且拖拽距离极小，视为误触，不锁定过小选区，保持窗口探测悬停态。 |
| **多显示器与不同缩放比（Retina + 外接 1x 屏）** | 每块 `NSScreen` 独立创建匹配其 `frame` 与 `backingScaleFactor` 的冻结快照与遮罩面板；选区锁定在起始按下所在的显示器内，保证物理像素与逻辑坐标系 `1:1` 严格对齐，彻底规避跨屏 DPI 撕裂。 |
| **当前会话输入框处于锁定态（`syncing` / `syncError`）** | 当 `chat.canAttachFiles == false` 时，工具栏主按钮自动由「贴入对话」降级提示为 **`[ 复制截图 ⏎ ]`**（翻译卡「插入输入框」同理降级为写入剪贴板并提示），确保用户辛苦标注的图片与译文绝不因会话同步阻塞而白费。 |

---

## 五、macOS 客户端架构与模块划分

截图、绘图与屏幕翻译全部位于 `app/Sources/Features/Screenshot/` 纯客户端层，无需修改 `core/` Rust 内核；图片附件进入会话后自动复用既有 `Conversation.attachFiles` → Rust ACP `image`（`≤ 5 MiB` 内嵌，超出自动转本地 `resource_link`）标准通道。

### 5.1 数据流与分层架构

```mermaid
flowchart TD
    Hotkey["ShortcutRegistry (⌥A / ⇧⌥A) 或 Composer 截图按钮"] --> Controller["ScreenshotController (@Observable @MainActor)"]
    Controller <--> Notch["NotchCoordinator (截屏期静默顶部吊坠)"]
    Controller --> Capture["ScreenCaptureService (ScreenCaptureKit + CGWindowList)"]
    Capture --> Overlay["ScreenshotOverlayWindow (每屏独立无边框 NSPanel)"]
    Overlay --> Canvas["AnnotationCanvasView (矢量对象栈 + UndoManager + CoreImage 打码)"]
    Canvas -->|"无损合成 Retina PNG"| Output["导出路由"]
    Canvas -->|"原图 + 仅烘焙脱敏层"| Preprocessor["ImageRedactionEncoder (≤2048px PNG/JPEG Base64)"]
    Preprocessor --> Client["DeepSeekTranslateClient (URLSession SSE · deepseek-flash)"]
    Client --> TransCard["ScreenshotTranslationCard (流式译文 / 对照 / 复制)"]
    Output -->|"贴入对话"| Composer["Conversation.attachFiles & ComposerInsertionCenter"]
    Output -->|"复制 / 保存"| System["NSPasteboard / FileManager"]
    TransCard -->|"插入译文"| Composer
```

### 5.2 建议目录与模块清单

| 路径 | 职责 |
| --- | --- |
| `app/Sources/Features/Screenshot/ScreenshotState.swift` | 截屏会话状态机、触发模式（`.captureAndAnnotate` / `.quickTranslate`）、选区几何、窗口候选框与错误类型 |
| `app/Sources/Features/Screenshot/ScreenCaptureService.swift` | 封装 `CGPreflightScreenCaptureAccess` 权限检查、`SCScreenshotManager` 多屏 Retina 瞬时抓帧与 `CGWindowListCopyWindowInfo` 窗口边界快照 |
| `app/Sources/Features/Screenshot/ScreenshotController.swift` | 核心编排器：热键响应、可选主窗口自动隐藏与恢复、`NotchCoordinator` 互斥、文件缓存生命周期与向 `Composer` 交付图片/译文 |
| `app/Sources/Features/Screenshot/ScreenshotOverlayPanel.swift` | 全屏冻结遮罩 `NSPanel`、选区手柄拖拽、键盘像素微调、`8×` 取色放大镜（Loupe）与独立快译悬浮面板 |
| `app/Sources/Features/Screenshot/AnnotationModel.swift` | 7 类标注图元数据结构（`AnnotationItem`）、命中测试（Hit-testing）、控制点拖拽变换与 `UndoManager` 命令封装 |
| `app/Sources/Features/Screenshot/AnnotationCanvasView.swift` | SwiftUI `Canvas` 矢量实时渲染、内联文本输入层、CoreImage 马赛克/高斯模糊实时滤镜与离屏 Retina 光栅化合成器（支持「完整导出合成」与「仅脱敏层翻译合成」双路径） |
| `app/Sources/Features/Screenshot/ScreenshotToolbarView.swift` | 选区旁自适应避让的 Liquid Glass 悬浮工具栏（工具切换、三档粗细、6 色调色板、撤销/重做、翻译与终态动作） |
| `app/Sources/Features/Screenshot/DeepSeekTranslateClient.swift` | 封装 `POST https://api.deepseek.com/chat/completions`（`model: "deepseek-flash"`, `thinking.type: "disabled"`, `stream: true`）请求构造、SSE 分块解析与错误映射 |
| `app/Sources/Features/Screenshot/ScreenshotTranslationCard.swift` | 流式视觉翻译卡片（语种切换、仅译文/原文对照切换、复制译文、插入输入框、图+译文贴入及独立置顶快译模式） |
| `app/Sources/Features/Settings/ScreenshotSettings.swift` | 设置页「截图与翻译」分区（DeepSeek API Key 配置与连接测试、输入框按钮与自动隐藏窗口开关、保存路径与翻译偏好） |
| `app/Sources/Store/ShortcutRegistry.swift` | 扩展 `ShortcutAction.captureScreenshot`（默认 `⌥A`）与 `ShortcutAction.translateScreenshot`（默认 `⇧⌥A`） |
| `app/Sources/Store/KeychainSecretStore.swift` | 新增 `deepseekService`（`dev.sololab.screenshot.deepseek`）与 `deepseekAPIKeyAccount`（`deepseek-api-key`）常量 |

### 5.3 设置面板设计（「截图与翻译」+ 统一快捷键联动）

在 [SettingsView.swift](../../app/Sources/Features/Settings/SettingsView.swift) 侧栏新增 **「截图与翻译」**（`SettingsSection.screenshot`，图标 `viewfinder`），沿用既有 `SettingRow`、`ActionButton` 与卡片分组规范：

1. **屏幕翻译服务（DeepSeek Flash API）**
   - **启用屏幕翻译**：总开关（`Toggle`）；关闭时仍可正常使用本地截图、全部绘图打码功能与贴入对话，仅隐藏工具栏「译」入口与快译快捷键。
   - **DeepSeek API Key**：
     - `SecureField` 输入框（带明文/密文切换），已配置时展示脱敏摘要（如 `已保存 · sk-8f…3a9c`），提供 `[ 保存 ]` 与 `[ 清除 ]`；
     - **`[ 测试连接 ]`** 按钮：向 `https://api.deepseek.com/chat/completions` 发送一次 `model: "deepseek-flash"`、`thinking: {"type": "disabled"}`、`max_tokens: 1` 的最小探活请求，内联回显 `连接正常` 或明确错误（密钥无效、余额不足 `402`、网络异常）；
     - 计费与隔离说明：注明固定使用 `deepseek-flash` 多模态模型（图像计费上限 `384 tokens/张`），密钥仅存于本机钥匙串，与所有 Agent CLI 账号完全独立。
   - **翻译默认偏好**：
     - **默认目标语言**：`简体中文（默认）` / `English` / `日本語` / `繁體中文`；
     - **默认展示视图**：`仅看译文（默认）` / `原文与译文对照`；
     - **保留术语列表（可选）**：允许填写不希望被意译的团队内部代号或专有词汇。
2. **截图与导出行为**
   - **在输入框显示截图按钮**：开关（默认开启），控制 `Composer` 底部工具栏是否展示 `viewfinder` 图标按钮。
   - **开启全局截图快捷键**：开关（默认关闭，仅应用内生效；开启后通过系统热键支持在任意外部应用前台随时按 `⌥A` / `⇧⌥A` 截屏或快译）。
   - **从输入框触发时自动隐藏主窗口**：开关（默认开启）。
   - **贴入对话时同步复制到剪贴板**：开关（默认开启）。
   - **默认打码样式**：分段选择 `像素马赛克（默认）` 或 `高斯模糊`。
   - **文件保存目录**：默认 `~/Desktop`，支持点击 `[ 更改… ]` 选择自定义目录；临时贴入对话的截图统一存放在 `~/Library/Caches/Sololab/Screenshots/`，并在应用启动时自动清理超过 7 天且未被未发送草稿引用的过期缓存文件。
   - **快捷键概览**：只读显示「区域截图与标注（`⌥A`）」与「截图即翻译（`⇧⌥A`）」当前键位，附 **`[ 在快捷键设置中修改 ]`** 按钮一键跳转至 `SettingsSection.shortcuts`。

### 5.4 设计系统与无障碍规范（对齐 `DESIGN.md`）

严格遵循 [DESIGN.md](../../DESIGN.md) 与 [AGENTS.md](../../AGENTS.md)，零硬编码颜色、字号、圆角、阴影或非网格间距：

- **直接复用的语义令牌与系统组件**：
  - 悬浮工具栏与翻译卡片容器：`.dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.xl, style: .continuous))` + `.dsShadow(DS.Shadow.floating)` + `DS.Color.borderElevated` 细描边（遵循 Liquid Glass 层级铁律：内部按钮不再嵌套玻璃材质，译文阅读正文落在干净易读的实心/高对比层）。
  - 系统组件复用：工具栏图标与 `Composer` 入口复用 `IconButton`（遵守 `IconButton.meta.swift` 契约，不向外直接挂载 `.padding` / `.frame` / `.background` 等视觉修饰符）；主次操作按钮复用 `ActionButton`（`贴入对话` 用 `.primary`，`复制` / `重试` 用 `.secondary`）；设置面板复用 `SettingRow`。
  - 色彩与排版：标注默认 6 色直接引用 `DS.Color.statusDanger`、`folderOrange`、`folderYellow`、`statusSuccess`、`ghostEdge`、`contentPrimary`；译文正文使用 `DS.Typography.bodyReading`（行距 `bodyReadingLineSpacing`），行内代码、像素尺寸徽章与放大镜 HEX 色值使用 `DS.Typography.code` / `DS.Typography.caption` + `.monospacedDigit()`；展开与模式切换动画统一通过 `DS.Motion.resolved(DS.Motion.panel / disclosure, reduceMotion:)` 驱动。
- **拟新增至 `DESIGN.md` 的专属语义令牌**（编辑后执行 `swift scripts/ds-theme.swift` 重新生成令牌）：
  - Color roles：`capture-scrim`（选区外半透明暗色遮罩，如 `#00000073`）、`capture-selection-border`（选区高亮描边，复用 `neutral.white` / `accent`）。
  - Size tokens：`screenshot-toolbar-height`（`44pt`）、`screenshot-loupe-size`（`112pt`）、`screenshot-handle-size`（`8pt`）、`screenshot-swatch-dot`（`16pt`）、`translation-card-width`（`360pt`）、`translation-card-max-height`（`320pt`）。
- **无障碍适配**：
  - `accessibilityReduceTransparency == true`：`.dsGlass` 自动退化为不透明 `DS.Color.surfaceRaised` + `borderElevated`；
  - `accessibilityReduceMotion == true`：工具栏与翻译卡取消弹簧缩放，改为 `150ms` 淡入淡出，流式生成指示改为静态文案；
  - 全键盘可操作：`1–7` 切换绘图工具、`⌘Z` / `⇧⌘Z` 撤销重做、方向键微调选区、`⌘C` 复制、`⌘S` 保存、`⏎` 贴入对话、`Esc` 取消，全部控件补齐中文 `accessibilityLabel`。

### 5.5 权限、隐私与打包签名

- **密钥与隐私边界**：DeepSeek API Key 仅存 Keychain（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`）；日志严禁打印 Authorization Header 或图像 Base64 字符串；未点击「译」的纯本地截图与打码过程 **100% 离线完成，零网络请求**。
- **Bundle 与签名更新**（同步更新 [scripts/run-app.sh](../../scripts/run-app.sh) 与 [Sololab.entitlements](../../app/Resources/Sololab.entitlements)）：
  - `Info.plist` 新增 `NSScreenCaptureUsageDescription`：`SoloLab 需要屏幕录制权限以截取屏幕画面进行标注、翻译或添加为对话附件。`
  - 复用既有 `com.apple.security.network.client = true`（非沙盒 Hardened Runtime 下 `ScreenCaptureKit` 由 macOS TCC 统一授权管理，保持 Developer ID 签名与 Apple 公证兼容）。

---

## 六、分阶段实施计划与验收清单

### 实施阶段

1. **M1：DeepSeek Flash 协议实测与多屏抓帧基础层**
   - 使用真实 DeepSeek API Key 实测 `POST https://api.deepseek.com/chat/completions` 下 `model: "deepseek-flash"`、`thinking: {"type": "disabled"}`、`stream: true` 及 Base64 PNG/JPEG `image_url` 的首字延迟、多语种/代码混合翻译质量与错误码（`401` / `402` / `429`），建立离线 SSE 契约测试。
   - 实现 `ScreenCaptureService`（权限预检、多屏 Retina 瞬时冻结、窗口几何列表）与 `KeychainSecretStore` DeepSeek 账户扩展。
2. **M2：冻结选区遮罩与非破坏性矢量绘图/打码画布**
   - 在 `DESIGN.md` 补充截图与翻译尺寸/遮罩令牌，执行 `swift scripts/ds-theme.swift`。
   - 实现 `ScreenshotOverlayPanel`（窗口自动高亮、自由框选、8 控制点微调、`8×` 取色放大镜）与 `AnnotationCanvasView`（矩形、椭圆、流线箭头、平滑画笔、递增序号章、内联输入文字、不可逆马赛克/高斯模糊、`UndoManager` 撤销重做及 Retina 离屏双路径合成）。
3. **M3：DeepSeek Flash 翻译卡片与工作台集成**
   - 实现 `DeepSeekTranslateClient`、`ImageRedactionEncoder`（确保上传前烘焙脱敏层并剥离标记层）与 `ScreenshotTranslationCard`（选区旁卡片 + `⇧⌥A` 独立置顶快译窗）。
   - 接入 `Composer` 工具栏截图按钮、自动隐藏/恢复主窗口、图片挂入 `Conversation.files` 及译文插入 `Editor` 光标处；与 `NotchCoordinator` 联动抑制截屏期顶部吊坠。
4. **M4：设置面板、全局热键与打包校验**
   - 实现 `ScreenshotSettings`（「截图与翻译」分区）并在 `ShortcutRegistry` / `ShortcutsSettings` 接入 `⌥A` 与 `⇧⌥A` 自定义录制与冲突检测。
   - 更新 `scripts/run-app.sh` 的 `Info.plist` 描述，完成全量静态检查与单测。

### 验收清单

- [ ] **瞬时截屏与多屏 Retina 对齐**：按 `⌥A` 屏幕立即定格（动态菜单/Tooltip 不消失），悬停自动高亮窗口支持单击整窗选中，拖拽框选、8 手柄微调、`8×` 放大镜及按 `C` 复制 HEX 色值在内置 Retina 屏与外接显示器上均无坐标偏移或模糊。
- [ ] **7 类绘图与不可逆脱敏**：矩形、椭圆、流线箭头、平滑画笔、递增序号章、中文 IME 文字批注与马赛克/模糊打码全部可用；支持点选移动、删除、`⌘Z` / `⇧⌘Z` 多步撤销重做；导出 PNG 保持 2x Retina 锐度且打码区域原始像素彻底擦除。
- [ ] **DeepSeek Flash 视觉翻译与脱敏隔离**：真实接入 `deepseek-flash`（`thinking: disabled` 流式 SSE），验证英文文档、UI 界面与含代码报错截图的流式翻译速度与代码保留效果；**重点验证先打马赛克再点翻译时，发往 API 的图像已烘焙马赛克且不含红框箭头干扰**。
- [ ] **双翻译形态与多出口衔接**：选区旁翻译卡自动避让屏幕边缘，支持语种切换与「仅译文 / 原文对照」；`⇧⌥A` 框选松手即撤除全屏遮罩弹出独立可置顶快译卡；「贴入对话」「插入输入框」「图+译文贴入」均精准写入当前 `Composer` 且不覆盖既有草稿、不自动触发 ACP 发送。
- [ ] **设置、快捷键与异常兜底**：「截图与翻译」面板支持 DeepSeek API Key 钥匙串存取与 `[ 测试连接 ]`；「快捷键」面板可自定义 `⌥A` / `⇧⌥A` 并实时同步工具栏提示；覆盖无录屏权限、未配 API Key（不丢已画标注）、断网重试及会话 `syncing` 锁定降级复制等边界。
- [ ] **架构与设计系统合规**：不读取任何 CLI 凭据，不绕过 ACP 发送会话消息；`swift scripts/ds-validate.swift && swift build --package-path app` 与 `swift test --package-path app` 零警告通过。
