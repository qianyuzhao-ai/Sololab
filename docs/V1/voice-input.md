# 语音输入方案

**状态**　2026-12-23 草案，尚未实现。基于参考交互录屏拆解，拟采用 Google **Gemini Transcribe Live 1**（`gemini-transcribe-live-1`）实时流式 API 实现。

Sololab 提供贴合 MacBook 顶部刘海的轻量语音输入体验：用户按下快捷键即可就地口述需求，实时看到流式识别结果，结束后自动规整标点并填入当前输入框，同时保留一键复制兜底。

---

## 与 ACP 约束的边界

Sololab 与所有 Agent CLI 的通信仍严格遵守 [ACP 连接规则](acp-compatibility.md#连接规则)：

- **仅作本地输入辅助**：语音输入模块（STT）只负责把用户麦克风音频实时转写为纯文本草稿，填入 `Composer` 输入框（或剪贴板）。**不会**代替 ACP 直接向模型发起对话、工具调用或会话同步，消息发送仍由用户经原 `Composer` 走 ACP 提交。
- **凭据完全隔离**：Gemini API Key 由用户在「设置 → 语音输入」中单独配置并存于 macOS Keychain，**不读取、不提取、不复用**任何 CLI（如 Antigravity / Codex / Grok / Pi）的登录凭据、Cookie 或环境变量。
- **按需建连与零静默录音**：仅在用户主动触发语音输入时开启麦克风并建立 WebSocket 会话，退出或结束后立即释放硬件与网络连接；不留存原始音频文件。

---

## 一、参考视频交互拆解

参考录屏（`17.66s`，`60fps`）完整展示了一次「唤起 → 唤醒麦克风 → 实时聆听与流式字幕 → 结束录制与定稿转写 → 自动填入输入框 → 一键复制兜底 → 退出收起」的闭环交互。

### 1.1 容器形态与空间层级

| 维度 | 表现特征 | 交互意义 |
| --- | --- | --- |
| **锚点位置** | 紧贴屏幕顶部中央物理刘海向下生长，两侧带凹形外扩圆弧肩部，底部大圆角（`~20pt`） | 与系统顶部硬件融为一体，不遮挡主工作区对话流与底部输入框 |
| **视觉材质** | 深黑至深灰渐变暗色面板（与 Sololab 现有 `QuotaNotch` 的 `notch-top` → `notch-bottom` 一致） | 无论系统浅色还是深色模式，都与黑色物理刘海无缝衔接 |
| **窗口焦点** | 非激活悬浮面板（`NSPanel`，层级高于菜单栏），唤起时不抢占当前输入框焦点 | 录音结束后可直接写回原输入框，无需用户重新点击编辑器 |
| **进出场动效** | 约 `160–250ms` 从刘海尺寸向下弹性展开；退出时向上收缩回刘海轮廓后消失 | 空间来源明确、中断感低，视觉连续性强 |

### 1.2 内部版式结构

面板采用**左右两栏非对称布局**（整体紧凑，约 `420–460pt × 156–180pt`）：

```text
╭──────────────────────────────────────────────────────────╮
│   ╭─────────╮   正在聆听                        ● 00:08  │
│   │ 流体声波 │   语音 输入测试喂喂喂，你好，这里是语音输入  │
│   │  玻璃球  │   相关 测试。                              │
│   ╰─────────╯   ┌──────────────────┐  ┌────────────────┐ │
│                 │  结束录制  ⌥D     │  │   退出  Esc    │ │
│                 └──────────────────┘  └────────────────┘ │
╰──────────────────────────────────────────────────────────╯
```

- **左侧：流体声波球（Audio-Reactive Orb）**
  - 深色半透明折射玻璃球体，内部有一条随音频电平起伏的光晕波带。
  - 不同状态下视觉语意清晰：准备态微弱呼吸、聆听态随人声音量实时形变与提亮、静默时恢复平缓、转写态柔和收敛、完成态静止。
- **右侧顶部：状态栏**
  - 左侧为主状态标题（白色半粗体）；
  - 右侧仅在聆听态显示红色录制点 + 等宽计时器（`00:00` 起步，`monospacedDigit`），并与 macOS 系统菜单栏麦克风红点同步亮灭。
- **右侧中部：引导文案 / 实时转写区**
  - 未识别到声音前显示操作提示（`正在唤醒麦克风...` → `说完后，再按 ⌥D 结束录制。`）；
  - 一旦有语音输入，原地切换为实时流式文本，支持临时假设动态纠偏（录屏 `00:07.0`「您输入」→ `00:07.5`「语音输入测试」）与多行自动折行；
  - 结束录制后进入最终规整，录屏可见流式中间态的中文分词空格与缺失标点（`语音 输入测试喂喂喂，你好，这里是语音输入 相关 测试。`）在定稿态被自动清理与重排为自然句式（`语音输入测试，喂喂喂，你好，这里是语音输入相关测试。`）。
- **右侧底部：上下文操作栏**
  - 按当前阶段只暴露最必要的 1–2 个按钮，按钮内嵌快捷键提示徽章（`⌥D`、`Esc`），降低记忆负担。

### 1.3 五阶段状态流转（逐帧还原）

| 阶段 | 标题 | 中部内容 | 底部按钮 | 触发进入 / 退出 |
| --- | --- | --- | --- | --- |
| **1. 正在准备** | `正在准备` | `正在唤醒麦克风...` | `[ 退出 ]`（通栏次级按钮） | 按 `⌥D` 唤起；硬件与网络就绪后自动进入下一阶段 |
| **2. 正在聆听** | `正在聆听` + `● 00:xx` | 先显示 `说完后，再按 ⌥D 结束录制。`，开口后切换为实时流式文本 | `[ 结束录制 ⌥D ]`（白底主按钮）+ `[ 退出 Esc ]`（深灰次按钮） | 再次按 `⌥D` 或点击「结束录制」进入转写；按 `Esc` / 点「退出」直接放弃 |
| **3. 正在转写** | `正在转写`（红点与计时消失） | 保留当前已识别文本，等待最终定稿 | `[ 退出 ]`（通栏次级按钮） | 服务端返回最终文本并写入输入框后进入完成态 |
| **4. 已填入输入框** | `已填入输入框` | 展示最终标点规整后的完整文本 | `[ 复制 ]`（白底主按钮）+ `[ 退出 ]`（深灰次按钮） | 已自动插入输入框；可继续核对、点击「复制」或点「退出」关闭 |
| **5. 已复制到剪贴板** | `已复制到剪贴板` | 保留最终文本 | `[ 已复制 ]`（态切换）+ `[ 退出 ]` | 在阶段 4 点击「复制」触发；点「退出」或 `Esc` 收缩回刘海 |

---

## 二、Sololab 交互与产品设计

### 2.1 触发入口与作用范围

考虑到权限最小化与工程落地节奏，作用范围分两阶段演进：

1. **Phase 1（优先，零辅助功能权限）— Sololab 应用内语音输入**
   - **快捷键触发**：Sololab 激活时按 `⌥D`（可在设置中自定义，避免与终端/系统快捷键冲突）开启/结束录制，`Esc` 随时取消。
   - **Composer 按钮触发**：在 [Composer.swift](../../app/Sources/Features/Composer/Composer.swift) 底部工具栏右侧（发送/停止按钮左侧）提供麦克风 `IconButton("mic", label: "语音输入")`，点击同样展开顶部刘海语音面板；录制中按钮可呈激活态或再次点击结束录制。
   - **精准写入**：直接通过 `WorkbenchStore` / `Editor` 将最终文本插入当前活跃会话的 `Composer` 光标处（而非模拟键盘粘贴），**不污染用户剪贴板**、**不需要辅助功能（Accessibility）权限**。
2. **Phase 2（可选扩展）— 系统级全局听写模式**
   - 参考录屏中跨窗口使用的形态：允许用户在设置中主动开启「全局快捷键听写」，在非 Sololab 窗口按 `⌥D` 录音。
   - 需显式引导授权 macOS **辅助功能（Accessibility）** 权限，并在结束时通过 `AXUIElement` 写入当前焦点文本框（或短暂备份剪贴板 + `⌘V` 粘贴还原）；未授权或目标不支持写入时，自动降级为「已复制到剪贴板」并保留面板提示。

### 2.2 完整状态机与边界处理

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> preparing: 触发 ⌥D / 点击麦克风按钮
    preparing --> listening: 麦克风就绪 且 Gemini setupComplete
    preparing --> error: 无权限 / 未配 Key / 建连失败
    preparing --> idle: 点击「退出」或 Esc

    listening --> finalizing: 再按 ⌥D / 点击「结束录制」/ 达 09:50 上限
    listening --> idle: 点击「退出」或 Esc（丢弃结果）
    listening --> error: 运行中断网 / 麦克风断开 / API 异常

    finalizing --> completed: 收到最终文本 或 超时降级定稿
    finalizing --> idle: 点击「退出」或 Esc（放弃填入）
    finalizing --> error: 无任何可识别文本 且 服务报错

    completed --> copied: 点击「复制」
    completed --> idle: 点击「退出」/ Esc / 再次输入 / 自动收起
    copied --> idle: 点击「退出」/ Esc / 自动收起

    error --> preparing: 点击「重试」
    error --> idle: 点击「退出」/ 前往设置 / Esc
```

**关键异常与边界策略**：

| 场景 | 面板表现与恢复方式 |
| --- | --- |
| **未配置 Gemini API Key** | 展开面板直接提示「尚未配置 Gemini API Key」，主按钮 `[ 前往设置 ]`（直达「设置 → 语音输入」），次按钮 `[ 退出 ]`。 |
| **麦克风权限未授权 / 被拒绝** | 首次触发调用系统权限弹窗；若此前已拒绝，提示「需要麦克风权限」，主按钮 `[ 打开系统设置 ]`（跳转 `x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone`），次按钮 `[ 退出 ]`。 |
| **静默结束（未检测到语音）** | 结束录制后若最终文本为空白，不修改输入框，状态提示「未检测到语音」，提供 `[ 重新录制 ⌥D ]` 与 `[ 退出 ]`。 |
| **录制中途断网 / WebSocket 异常断开** | 立即停止麦克风采集；若已收到部分已识别文本，保留展示并提示「连接中断，已保留已识别内容」，提供 `[ 填入当前文本 ]` / `[ 复制 ]` / `[ 退出 ]`，不静默丢失用户已说的话。 |
| **接近 10 分钟单次会话上限** | `09:00` 起在计时器旁以柔和提示标出剩余时间；`09:50` 自动触发 `audioStreamEnd` 并定稿写入，避免被服务端硬断导致尾句丢失。 |
| **输入框锁定或无聚焦编辑器** | 若当前会话处于 `syncing` / `syncError` 锁定状态，或 Phase 2 下目标应用无法直接插入，不覆盖或丢弃文本，自动写入剪贴板并将标题显示为 `已复制到剪贴板`。 |

### 2.3 文本写入与收起体验

- **光标处插入**：在 `Editor`（`NSTextView`）维护当前选区 `selectedRange`，转写完成时在光标处插入（有选区则替换选区），并将光标移至插入文本末尾；若原本为空草稿则直接写入；**绝不覆盖已有草稿或已添加的文件/图片附件**。
- **不自动发送**：语音定稿仅填入输入框，不自动触发 ACP `session/prompt`，便于用户审阅技术术语、补充 `@` 上下文或拼接多段口述。
- **收起策略**：
  - 点击「退出」或按 `Esc` 立即收起；
  - 处于 `completed` / `copied` 态时，若用户在 `Composer` 中继续键盘输入或发送消息，面板自动收起；
  - 设置项可选「填入后自动收起延迟」（默认：`手动关闭`，可选 `3 秒后自动收起`），默认保持与参考录屏一致，方便随时点「复制」或回看定稿内容。

### 2.4 与现有 `QuotaNotch` 刘海面板的协同

Sololab 已通过 [QuotaNotch.swift](../../app/Sources/Features/Quota/QuotaNotch.swift) 与 [QuotaController.swift](../../app/Sources/Features/Quota/QuotaController.swift) 实现了顶部刘海的 `NSPanel`、`NotchOutline` 凹肩圆弧裁剪、屏幕刘海几何探测（`auxiliaryTopLeftArea` / `auxiliaryTopRightArea`）与 `DS.Motion.panel` 弹性展开。语音面板应直接复用并升级这套基础能力：

1. **抽离共享刘海基座（`NotchSurface`）**：将 `NotchOutline`、`NotchWindowPanel`、`NotchPresentation` 和屏幕刘海区域探测抽离为独立共享组件（如 `app/Sources/Features/Notch/`），供 `QuotaNotch` 与 `VoiceNotch` 共同复用。
2. **互斥协调（`NotchCoordinator`）**：
   - 语音面板展开期间，自动收起已展开的额度面板，并**暂停**鼠标滑过刘海触发的小幽灵吊坠（`QuotaController.pointerMoved`），避免两块刘海面板重叠或误触。
   - 语音面板收起后恢复额度吊坠响应。
3. **无刘海屏幕兼容**：在外接显示器或无物理刘海 Mac 上，沿用 `QuotaController` 的兜底方案——居中锚定在当前激活窗口所在屏幕（或鼠标所在屏幕）顶部边缘，宽度从默认 `pendantWidth` 向下平滑展开。

### 2.5 设计系统与无障碍规范（对齐 `DESIGN.md`）

遵守 [DESIGN.md](../../DESIGN.md) 与 [AGENTS.md](../../AGENTS.md)，不硬编码颜色、字号、圆角或间距：

- **复用现有令牌**：
  - 容器渐变：`DS.Color.notchTop` → `DS.Color.notchBottom`；边框描边：`DS.Color.notchTrack`；次级按钮背景：`DS.Color.notchCell`。
  - 录制红点：`DS.Color.statusDanger`；状态标题：`DS.Typography.controlSemibold`；实时转写正文：`DS.Typography.bodyReading`（行距 `bodyReadingLineSpacing`）；计时器与快捷键徽章：`DS.Typography.caption` + `.monospacedDigit()`。
  - 动效：`DS.Motion.panel`（刘海展开）、`DS.Motion.disclosure`（状态切换与收起）、`DS.Motion.press`（按钮按压与复制反馈）。
- **需新增至 `DESIGN.md` 的语义令牌**（修改后运行 `swift scripts/ds-theme.swift` 生成）：
  - Color roles：`notch-primary-surface`（亮白主按钮底色，如 `#FFFFFF`）、`notch-primary-ink`（亮白主按钮文字色，如 `#111318`）、`notch-keycap`（按钮内快捷键胶囊底色）、`voice-orb-glow`（声波球高光色）。
  - Size tokens：`voice-notch-width`（`448pt`）、`voice-notch-min-height`（`156pt`）、`voice-notch-max-height`（`216pt`）、`voice-orb`（`80pt`）、`voice-rec-dot`（`6pt`）、`voice-transcript-max-height`（`68pt`，约 3 行可滚）。
- **无障碍降级**：
  - `accessibilityReduceMotion == true`：面板以 `150ms` 淡入淡出替代弹簧拉伸，声波球降级为平滑亮度变化（无高频位移波纹）。
  - VoiceOver：面板展开时主动播报「语音输入已准备 / 正在聆听」，结束时播报「已填入输入框」与字数；所有按钮提供明确 `accessibilityLabel` 与键盘快捷键说明。

---

## 三、Google Gemini Transcribe Live 1 API 技术方案

### 3.1 模型规格与能力边界

本方案选用 Google 面向实时流式语音识别的专用模型 **`gemini-transcribe-live-1`**（通过 Gemini Live API `BidiGenerateContent` WebSocket 调用）：

| 项目 | 规格 / 限制 | 对本方案的设计影响 |
| --- | --- | --- |
| **Model ID** | `models/gemini-transcribe-live-1` | 专用于流式 STT，低延迟且仅输出文本，无需消耗音频生成额度 |
| **传输协议** | Gemini Live API 双向 WebSocket（`v1beta` `BidiGenerateContent`） | 使用 macOS 原生 `URLSessionWebSocketTask`，零第三方 SDK 依赖 |
| **音频输入格式** | Raw **16-bit signed integer little-endian PCM**，单声道，`16 kHz`（或 `8 kHz`） | 客户端用 `AVAudioConverter` 从麦克风硬件采样率实时转为 `16kHz / Mono / Int16`，`mimeType: "audio/pcm;rate=16000"` |
| **输出形态** | 流式 **Interim（实时草稿）** + **Final（定稿片段）** 文本 | 完美对应录屏中「说话时实时上屏纠偏 + 停顿/结束后规整标点」的交互 |
| **多语言与混说** | 支持 **88 种语言**自动检测与实时语码切换（code-switching） | 默认不锁死单语种，天然适配开发者中英混说（如「把 `Composer` 的 padding 调成 `DS.Space.lg`」） |
| **智能规整** | 支持 `SMART`（去语气词/顺滑格式）与 `VERBATIM`（逐字原样） | 默认启用 `SMART`，可在设置中切换为 `VERBATIM` |
| **自定义词库** | 最多支持 **1,000 个自定义词条**（Speech Biasing） | 允许用户维护项目术语/专有名词，并可按需附带当前工作区高频符号（如类名、Agent 名）提升命中率 |
| **会话硬上限** | 单次连续流最长 **10 分钟**；输入上限 `32,768` tokens，输出上限 `8,192` tokens | 客户端在 `09:00` 提醒、`09:50` 自动收尾定稿 |
| **不支持项** | 不支持说话人分离（Diarization）、词级时间戳、Context Caching、工具调用 | 单人听写场景均不需要，无业务阻塞 |
| **成本参考** | 输入约 `$2.50 / 1M` tokens，输出约 `$15.00 / 1M` tokens，综合约 **`$0.0064 / 分钟`**（约 `$0.38 / 小时`） | 日常开发口述成本极低，仍应在设置页标注官方计费说明，避免用户误解为免费本地识别 |

### 3.2 WebSocket 接入协议与消息生命周期

#### 1) 建立连接

```text
wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent
```

- **鉴权方式**：通过 `URLRequest` HTTP Header 传入 `x-goog-api-key: <API_KEY>`（优先于 `?key=` 查询参数，避免密钥意外出现在代理日志或崩溃栈中；如 `v1beta` 实测握手要求 query param，再记录并做好日志脱敏）。
- **超时设置**：建连与 `setupComplete` 握手超时 `8s`；开启 WebSocket Ping 保活（每 `20s` 一次）避免长停顿被中间网关掐断。

#### 2) 会话初始化帧（Client → Server）

连接建立后立即发送唯一一条 `setup` 帧：

```json
{
  "setup": {
    "model": "models/gemini-transcribe-live-1",
    "generationConfig": {
      "responseModalities": ["TEXT"]
    },
    "inputAudioTranscription": {
      "mode": "SMART",
      "languageCodes": [],
      "customVocabulary": ["Sololab", "ACP", "SwiftUI", "UniFFI", "Antigravity", "Codex"]
    }
  }
}
```

- 等待服务端返回 `{"setupComplete": {}}` 后，状态从 `preparing` 切换为 `listening`。
- **防首字丢失（Pre-roll Ring Buffer）**：麦克风采集与 WebSocket 建连并行启动；在 `setupComplete` 到达前最多缓存最近 `500ms` 的 PCM 音频帧，握手成功后立即顺序补发，避免用户按下 `⌥D` 立刻开口导致前两三个字被截断。

#### 3) 持续推送音频帧（Client → Server）

每累计约 `80ms–100ms`（`16kHz × 0.1s = 1600` 个 Int16 采样点 = `3200` 字节原始 PCM）编码为 Base64 并发送一帧：

```json
{
  "realtimeInput": {
    "audio": {
      "mimeType": "audio/pcm;rate=16000",
      "data": "<base64-encoded-pcm16le>"
    }
  }
}
```

> **实现前实测核对项**：Gemini Live API 不同版本 SDK 中音频字段存在 `realtimeInput.audio` 与 `realtimeInput.mediaChunks` 两种结构，以及 `inputAudioTranscription` 配置项的具体字段命名。进入编码前需用最小独立脚本针对本机 API Key 实测确认线缆 JSON schema，并固化为契约测试样例。

#### 4) 接收实时转写帧（Server → Client）

服务端异步下推 `serverContent` JSON 消息：

- **Interim（临时假设）**：`serverContent.interimInputTranscription.text`
  - 覆盖当前的 `interimText`，UI 实时拼接展示 `committedText + interimText`（支持在同一句中动态纠偏）。
- **Final（定稿片段）**：`serverContent.inputTranscription.text`（部分响应若通过 `serverContent.modelTurn.parts[].text` 返回，解析层需在实测后做统一归口）
  - 追加并固化到 `committedText`，同时清空 `interimText`。
  - 同步记录 `languageCode`（可选，用于本地标点/空格轻度后处理）。

#### 5) 结束录制与最终定稿（Client → Server）

用户再次按 `⌥D` 或点击「结束录制」时：

1. 立即停止 `AVAudioEngine` 采集（macOS 系统麦克风红点即刻熄灭）。
2. 将残余尾帧（不足 100ms 的最后一段 PCM）flush 发出。
3. 发送音频流结束信号：

```json
{
  "realtimeInput": {
    "audioStreamEnd": true
  }
}
```

4. UI 切换至 `正在转写`，开启 `4.0s` 定稿看门狗定时器：
   - 正常情况：收到服务端最后一段 `inputTranscription` / `turnComplete`（或服务端优雅关闭）后，立即合并最终文本、关闭 WebSocket、填入输入框并进入 `completed`。
   - 超时兜底：若 `4.0s` 内未收到完结信号，采用 `committedText + interimText` 执行本地轻度空白规整（移除中文汉字间异常流式空格、保留中英文间正常排版），主动关闭连接并进入 `completed`，保证绝不卡死在「正在转写」。

---

## 四、macOS 客户端架构与模块划分

语音输入作为纯客户端输入辅助能力，放在 `app/Sources/Features/VoiceInput/` 下（无需改动 Rust ACP 内核），复用 Swift 6 并发与原生框架（`AVFoundation`、`Security`、`AppKit`、`SwiftUI`）。

### 4.1 音频与数据流架构

```text
麦克风硬件 (44.1 / 48 kHz Float32)
    │ AVAudioEngine inputNode Tap (实时音频回调线程)
    ▼
AudioCaptureEngine
    ├─ 计算归一化 RMS 振幅 (0.0...1.0) ──▶ VoiceOrbView (60/120fps 流体波形)
    └─ AVAudioConverter 重采样 → 16kHz / Mono / Int16 PCM
           │ 每 80–100ms 切片 + 500ms 握手前环形缓冲
           ▼
GeminiTranscribeClient (URLSessionWebSocketTask)
    │ wss://.../BidiGenerateContent (v1beta)
    ├─ 上行：setup → realtimeInput (Base64 PCM) → audioStreamEnd
    └─ 下行：setupComplete / interimInputTranscription / inputTranscription
           │
           ▼
VoiceInputController (@Observable @MainActor)
    ├─ 状态机管理 & 计时器 & 10 分钟上限守卫
    ├─ NotchCoordinator 互斥协调 (暂停 QuotaNotch)
    ├─ VoiceNotchView (顶部刘海悬浮面板)
    └─ 文本写回 → Composer / Editor 光标处 (或降级剪贴板)
```

### 4.2 建议目录与模块清单

| 路径 | 职责 |
| --- | --- |
| `app/Sources/Features/Notch/NotchShell.swift` | 从 `QuotaNotch.swift` 抽离的共享刘海几何探测、`NotchOutline`、`NotchWindowPanel` 与 `NotchPresentation` |
| `app/Sources/Features/Notch/NotchCoordinator.swift` | 协调 `QuotaController` 与 `VoiceInputController` 的顶部刘海占用权与鼠标悬停抑制 |
| `app/Sources/Features/VoiceInput/VoiceInputState.swift` | 状态枚举（`idle` / `preparing` / `listening` / `finalizing` / `completed` / `copied` / `error`）、配置模型与错误类型 |
| `app/Sources/Features/VoiceInput/AudioCaptureEngine.swift` | 封装 `AVAudioEngine`、`AVAudioConverter`、设备选择、权限探测、RMS 电平计算与 16kHz PCM 分帧 |
| `app/Sources/Features/VoiceInput/GeminiTranscribeClient.swift` | 封装 `URLSessionWebSocketTask` 建连、`setup`、`realtimeInput`、`audioStreamEnd` 与流式字幕事件解析 |
| `app/Sources/Features/VoiceInput/VoiceInputController.swift` | 核心编排器：快捷键监听、并行预热、状态流转、超时兜底、文本插入 `Composer` 与剪贴板复制 |
| `app/Sources/Features/VoiceInput/VoiceNotchView.swift` | 刘海语音面板 UI（对齐 `DESIGN.md`，含状态栏、可滚动实时转写区、上下文按钮与快捷键徽章） |
| `app/Sources/Features/VoiceInput/VoiceOrbView.swift` | 左侧流体声波球视图（Metal/Canvas 渲染或 SwiftUI `TimelineView` + `Canvas`，遵循 Reduce Motion） |
| `app/Sources/Store/KeychainSecretStore.swift` | 基于 `Security.framework` 的 Keychain 封装，安全存取 Gemini API Key |

### 4.3 设置页配置项

在 [SettingsView.swift](../../app/Sources/Features/Settings/SettingsView.swift) 的 `SettingsSection` 中新增 **「语音输入」**（`mic` 图标），非敏感配置存 `AppSettings`（`UserDefaults`），密钥存 Keychain：

- **API 配置**
  - Gemini API Key（`SecureField` + 「测试连接」按钮，发起一次轻量 `setup` 握手并立即关闭，验证密钥与网络可用性；显示模型固定为 `gemini-transcribe-live-1` 及参考费率提示）。
- **快捷键与行为**
  - 触发快捷键：默认 `⌥D`（支持录制自定义快捷键，禁用无修饰键单字母以防打字冲突）。
  - 完成后自动收起：`手动关闭（默认）` / `3 秒后` / `5 秒后`。
- **识别与词库**
  - 转写模式：`智能顺滑（SMART，推荐）` / `逐字原样（VERBATIM）`。
  - 语言偏好：`自动检测（支持中英混说）` / 自定义优先语言列表（如 `zh-CN, en-US`）。
  - 自定义词库：多行文本或标签列表（上限 `1,000` 词，实时计数），默认可一键导入常用开发词（`Sololab`, `ACP`, `SwiftUI`, `Rust`, `UniFFI`, `Codex`, `Antigravity` 等）。
  - 音频输入设备：`跟随系统默认` 或枚举当前可用 `AVCaptureDevice` 麦克风。

### 4.4 隐私、安全与打包权限

- **密钥保护**：API Key 仅存于用户登录钥匙串（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`），不写入 `sololab.db`、`UserDefaults` 或任何调试日志。
- **录音隐私**：无本地音频落盘；应用退出（`NSApplication.willTerminateNotification`）或面板关闭时强制 `audioEngine.stop()` + WebSocket `cancel(with: .normalClosure)`。
- **Bundle 配置与签名**（同步更新 [scripts/run-app.sh](../../scripts/run-app.sh)）：
  - `Info.plist` 增加 `NSMicrophoneUsageDescription`：`SoloLab 需要使用麦克风进行实时语音输入转写。`
  - Release 启用 `--options runtime`（Hardened Runtime）时，附带 entitlements 文件声明：
    - `com.apple.security.device.audio-input` = `true`
    - `com.apple.security.network.client` = `true`

---

## 五、分阶段实施计划与验收清单

### 实施阶段

1. **M1：协议实测与核心音频/网络管线**
   - 实测 `gemini-transcribe-live-1` 在 `v1beta` `BidiGenerateContent` 下的真实建连、Header 鉴权、`setup`、`realtimeInput`、`audioStreamEnd` 及 `interim` / `final` 返回载荷，补齐契约单元测试。
   - 实现 `KeychainSecretStore`、`AudioCaptureEngine`、`GeminiTranscribeClient`。
2. **M2：共享刘海基座与语音面板 UI**
   - 抽离 `NotchShell` 与 `NotchCoordinator`，确保 `QuotaNotch` 现有行为零回归。
   - 在 `DESIGN.md` 补充语音面板令牌并运行 `swift scripts/ds-theme.swift`。
   - 实现 `VoiceNotchView` 与 `VoiceOrbView`，通过 `swift scripts/ds-validate.swift && swift build --package-path app`。
3. **M3：工作台、设置与打包集成**
   - 接入 `Composer` 麦克风按钮、`Editor` 光标处插入、`⌥D` / `Esc` 快捷键与「设置 → 语音输入」。
   - 更新 `scripts/run-app.sh` 的 `Info.plist` 与 Hardened Runtime entitlements。
4. **M4（可选）：系统级全局听写扩展**
   - 评估需求后再引入全局快捷键、辅助功能权限引导与跨应用写入/剪贴板降级。

### 验收清单

- [ ] **协议实测**：真实连接 `models/gemini-transcribe-live-1`，验证中文、英文及中英混说（含自定义词库术语）的流式 interim 与最终 SMART 定稿输出。
- [ ] **交互还原**：按 `⌥D` 顶部刘海平滑展开，完整经历 `正在准备 → 正在聆听（红点计时 + 声波球实时响应 + 实时上屏）→ 正在转写 → 已填入输入框 → 已复制到剪贴板 → 退出收起`。
- [ ] **防吞字与草稿安全**：按下快捷键后立即说话不丢失开头；已有草稿和附件时在光标处精准插入而不覆盖原内容；不自动发送 ACP 消息。
- [ ] **刘海互斥**：语音面板开启时自动收起额度面板并抑制悬停小幽灵吊坠；无刘海显示器上居中贴顶正常展示。
- [ ] **异常与边界**：覆盖未配置 API Key、拒绝麦克风权限、空语音结束、录制中途断网保留已识别文本、按 `Esc` 立即释放麦克风（系统红点熄灭）与接近 10 分钟自动收尾。
- [ ] **合规与校验**：`Keychain` 存储无明文泄露；不触碰任何 CLI 凭据与非 ACP 对话路径；`swift scripts/ds-validate.swift && swift build --package-path app` 与 Release 打包签名全部通过。
