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

- **左侧：音频响应视觉主体（参考视频为流体声波玻璃球）**
  - 参考视频中为深色半透明折射玻璃球体，内部光晕波带随音频电平实时形变：准备态微弱呼吸、聆听态随人声起伏提亮、转写态柔和收敛、完成态静止。
  - **Sololab 品牌化定制**：在 Sololab 中将该位置替换为我们的 **SoloLab 终端小幽灵 Logo（`VoiceGhostView`）**，通过身体悬浮、三瓣下摆波纹、终端 `>_` 五官表情与两侧电光蓝信号元素承载全部状态反馈（详见 2.2 节）。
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

### 2.1 触发入口与作用范围（仅快捷键触发）

为保持工作区极简，并从根本上避免与现有顶部用量面板的交互冲突，**语音输入仅支持通过快捷键触发**：

- **唯一触发入口**：按下自定义语音快捷键（默认 `⌥D`）开始录制，再次按下同一快捷键结束录制；面板激活期间按 `Esc` 随时取消/退出。
- **不增加额外鼠标入口**：不在 `Composer` 工具栏添加麦克风按钮，不在顶部菜单栏新增状态图标，也不占用顶部刘海鼠标悬停区。
- **与现有用量面板零冲突**：现有用量面板仅由鼠标点击菜单栏小幽灵图标或鼠标移入顶部刘海吊坠触发；语音输入仅由键盘快捷键触发，两者触发路径完全正交，互不干扰。

考虑到权限最小化与工程落地节奏，作用范围分两阶段演进：

1. **Phase 1（优先，零辅助功能权限）— Sololab 应用内语音输入**
   - Sololab 激活时按快捷键（默认 `⌥D`）开启/结束录制，`Esc` 随时取消。
   - **精准写入**：直接通过 `WorkbenchStore` / `Editor` 将最终文本插入当前活跃会话的 `Composer` 光标处（而非模拟键盘粘贴），**不污染用户剪贴板**、**不需要辅助功能（Accessibility）权限**。
2. **Phase 2（可选扩展）— 系统级全局听写模式**
   - 参考录屏中跨窗口使用的形态：允许用户在设置中主动开启「全局快捷键听写」，在非 Sololab 窗口按同一快捷键录音。
   - 需显式引导授权 macOS **辅助功能（Accessibility）** 权限，并在结束时通过 `AXUIElement` 写入当前焦点文本框（或短暂备份剪贴板 + `⌘V` 粘贴还原）；未授权或目标不支持写入时，自动降级为「已复制到剪贴板」并保留面板提示。

### 2.2 左栏品牌 Logo 动效设计（SoloLab 终端小幽灵）

将参考视频左栏的通用玻璃球替换为 SoloLab 品牌标识——[LaunchView.swift](../../app/Sources/Window/LaunchView.swift) 中的**终端小幽灵（Terminal Ghost）**，使其与启动页 `LaunchGhost`、菜单栏及顶部额度吊坠 `QuotaGhost` 形成完全统一的品牌生命力。

```text
╭──────────────────────────────────────────────────────────╮
│    ╭───╮        正在聆听                        ● 00:08  │
│  (( > ▁ ))      语音 输入测试喂喂喂，你好，这里是语音输入  │
│   ╰∿∿∿╯        相关 测试。                              │
│                 ┌──────────────────┐  ┌────────────────┐ │
│                 │  结束录制  ⌥D     │  │   退出  Esc    │ │
│                 └──────────────────┘  └────────────────┘ │
╰──────────────────────────────────────────────────────────╯
```

#### 视觉构成与复用

- **矢量同源**：抽离 `LaunchGhost` 的矢量绘制基元（圆顶机身、三瓣贝塞尔波浪下摆、`ghostEdge` 电光蓝外描边、`ghostHighlight` → `ghostBase` 冰白渐变填充、`ghostInk` 黑色内描边、终端 `>` 与 `_` 五官），在约 `84 × 84pt` 独立画布中以矢量 `Canvas` 绘制，任意分辨率下边缘锐利且支持各部位独立形变。
- **色彩零新增**：天然契合暗色刘海（`notch-top` `#000000` → `notch-bottom` `#1B1F2B`），直接复用 `DESIGN.md` 既有 `DS.Color.ghostEdge`（`#657BFF`）、`ghostHighlight`、`ghostBase`、`ghostInk`，仅在完成/异常角标处叠加 `status-success` / `status-danger`。

#### 分状态动效编排

| 状态 | 身体姿态与三瓣下摆（Body & Hem） | 终端五官 `>` 与 `_`（Face） | 外围信号与轮廓（Signals & Aura） | 节奏、包络与性能 |
| --- | --- | --- | --- | --- |
| **`preparing`**<br>正在准备 / 唤醒麦克风 | 随刘海展开微幅垂落进场，保持慢速悬浮呼吸（`y: ±2.5pt`），三瓣下摆轻柔正弦起伏（波幅 `1.5pt`） | `>` 偶发自然眨眼；`_` 呈终端光标周期慢闪（透明度 `0.25 ↔ 1.0`），传递「正在唤醒与握手」 | `ghostEdge` 外轮廓柔和呼吸，外缘泛起一圈极淡探测波纹 | 正弦周期 `~1.0s`，切入使用 `DS.Motion.panel` |
| **`listening` · 静默待机**<br>（RMS < 阈值） | 身体轻微前倾侧耳（旋转 `~3°`），轻幅悬浮（`±1.5pt`），下摆保持平缓微摆 | `>` 保持专注常开（减少眨眼）；`_` 保持常亮平稳，呈待命姿态 | 幽灵左右各浮现 1 层低透明度弧形声波纹（复用 `LaunchGhost.connecting` 弧线语法，透明度 `~0.28` 慢呼吸） | 对 RMS 做底噪门限过滤，避免环境底噪引起画面抖动 |
| **`listening` · 人声拾取**<br>（RMS 实时驱动） | 随音量电平弹性微浮与轻度纵向拉伸（`scaleY 1.0 → 1.05`），三瓣下摆波频与波幅实时放大（`1.5pt → 4.5pt`） | **核心交互细节**：`>` 微微侧倾弹动；右侧 `_` 光标根据实时音频能量动态演化为 **3 根紧凑竖向微声柱**随人声跳动，说话停顿时平滑回落为一字 `_` | `ghostEdge` 轮廓随音量提亮；左右两侧浮现 **2 层对称弧形声波**（内层紧跟瞬时 RMS，外层延迟 `~80ms` 跟随扩散，色值 `ghostEdge`，透明度上限 `0.85`） | `TimelineView(.animation)` 跟随 ProMotion 刷新率；RMS 包络采用快起慢落（Attack `~40ms` / Release `~140ms`） |
| **`finalizing`**<br>正在转写 / 标点定稿 | 身体回正居中，转为稳定小幅悬浮（`±1.5pt`），下摆收敛为均匀柔和波浪 | `>` 保持稳定；`_` 切换为节奏紧凑的呼吸脉冲，表示正在收尾定稿 | 两侧弧形声波平滑收拢并过渡为 **2–3 颗轻盈上浮的 `ghostEdge` 四角星芒**（复用 `LaunchGhost.models` 视觉语汇，暗示智能规整标点中） | 声波 → 星芒使用 `DS.Motion.disclosure` 淡入淡出衔接 |
| **`completed`**<br>已填入输入框 | 执行一次轻快微跃确认（`y: 0 → -5pt → 0`，复用 `DS.Motion.pendant` 轻弹性），随后平稳落定 | `>` 愉悦轻眨一次后定格；`_` 恢复稳态，右下角浮现紧凑的 `status-success` 完成角标（`checkmark.circle.fill`） | 星芒向外轻淡消散，机身外缘闪过一圈柔和的 `status-success` → `ghostEdge` 收尾光环 | 确认动效 `~320ms`，落定后暂停 `TimelineView` 零空转耗电 |
| **`copied`**<br>已复制到剪贴板 | 一次利落的弹性微缩回弹（`scale 1.0 → 1.06 → 1.0`，`DS.Motion.press`），随后静止 | 轻眨一次回应点击操作，随后保持静止 | `ghostEdge` 外轮廓向外扩散一道单次轻盈涟漪环（`~280ms` 淡出），呼应按钮「复制 → 已复制」 | 一次性触发动效，结束后即休眠重绘 |
| **`error`**<br>无权限 / 断网 / 未配 Key | 进场执行一次阻尼水平摇头（`x: ±4pt`，约 `300ms`），随后微幅下沉静止，传达受阻而非惊吓 | `>` 略微收窄，`_` 静止；右下角叠加 `status-danger` / `status-warning` 警示角标 | 外轮廓平滑过渡为低饱和警示描边并保持静止，不持续高频闪烁 | 一次性摇头提示后休眠重绘 |

#### 性能与 Reduce Motion 降级

- **按需驱动重绘**：仅在 `preparing`、`listening`、`finalizing` 以及状态切换的一次性确认窗口（`~350ms`）内激活 `TimelineView(.animation)`；进入 `completed` / `copied` / `error` 稳态后自动 `paused: true`，避免停留在完成态时持续占用 GPU。
- **Reduce Motion 静止语义**：当 `accessibilityReduceMotion == true` 时沿用 `LaunchGhost` 规范（`elapsed = nil`），取消悬浮、摇头与波浪位移，通过静态图标特征清晰区分状态：`preparing` 柔和蓝框、`listening` 双侧静置声波弧（仅亮度随音量低频渐变）、`finalizing` 两侧静置四角星芒、`completed`/`copied` 右下角绿色完成角标、`error` 右下角警示角标。

### 2.3 完整状态机与边界处理

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> preparing: 按下语音快捷键（默认 ⌥D）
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

### 2.4 文本写入与收起体验

- **光标处插入**：在 `Editor`（`NSTextView`）维护当前选区 `selectedRange`，转写完成时在光标处插入（有选区则替换选区），并将光标移至插入文本末尾；若原本为空草稿则直接写入；**绝不覆盖已有草稿或已添加的文件/图片附件**。
- **不自动发送**：语音定稿仅填入输入框，不自动触发 ACP `session/prompt`，便于用户审阅技术术语、补充 `@` 上下文或拼接多段口述。
- **收起策略**：
  - 点击「退出」或按 `Esc` 立即收起；
  - 处于 `completed` / `copied` 态时，若用户在 `Composer` 中继续键盘输入或发送消息，面板自动收起；
  - 设置项可选「填入后自动收起延迟」（默认：`手动关闭`，可选 `3 秒后自动收起`），默认保持与参考录屏一致，方便随时点「复制」或回看定稿内容。

### 2.5 与现有 `QuotaNotch` 刘海面板的协同（零交互冲突）

Sololab 已通过 [QuotaNotch.swift](../../app/Sources/Features/Quota/QuotaNotch.swift) 与 [QuotaController.swift](../../app/Sources/Features/Quota/QuotaController.swift) 实现了顶部刘海的 `NSPanel`、`NotchOutline` 凹肩圆弧裁剪、屏幕刘海几何探测（`auxiliaryTopLeftArea` / `auxiliaryTopRightArea`）与 `DS.Motion.panel` 弹性展开。两者在触发方式与展示期全面解耦：

1. **触发路径完全正交**：
   - 用量面板：仅响应**菜单栏图标点击**与**顶部刘海鼠标悬停吊坠点击**；
   - 语音面板：仅响应**键盘快捷键（默认 `⌥D`）**，不响应刘海悬停、不占用菜单栏图标。
2. **抽离共享刘海基座（`NotchSurface`）**：将 `NotchOutline`、`NotchWindowPanel`、`NotchPresentation` 和屏幕刘海区域探测抽离为独立共享组件（如 `app/Sources/Features/Notch/`），供 `QuotaNotch` 与 `VoiceNotch` 共同复用。
3. **展示期互斥协调（`NotchCoordinator`）**：
   - 语音快捷键触发时，若额度面板或小幽灵吊坠正处于展开态，先平滑收起额度面板，再展开语音刘海面板；
   - 语音面板处于活跃状态期间，临时**静默**刘海区域的鼠标悬停吊坠探测（`QuotaController.pointerMoved`），避免鼠标划过屏幕顶部时弹出吊坠干扰录音；
   - 正在录音或转写中点击菜单栏额度图标时，优先保护当前录音不被误中断（不强行顶掉语音面板）；处于 `completed` / `copied` 静态展示态时，点击菜单栏额度图标可直接收起语音面板并切换至额度面板；
   - 语音面板收起后立即恢复额度面板与刘海悬停吊坠的正常响应。
4. **无刘海屏幕兼容**：在外接显示器或无物理刘海 Mac 上，沿用 `QuotaController` 的兜底方案——居中锚定在当前激活窗口所在屏幕（或鼠标所在屏幕）顶部边缘，宽度从默认 `pendantWidth` 向下平滑展开。

### 2.6 设计系统与无障碍规范（对齐 `DESIGN.md`）

遵守 [DESIGN.md](../../DESIGN.md) 与 [AGENTS.md](../../AGENTS.md)，不硬编码颜色、字号、圆角或间距：

- **复用现有令牌**：
  - 容器渐变：`DS.Color.notchTop` → `DS.Color.notchBottom`；边框描边：`DS.Color.notchTrack`；次级按钮背景：`DS.Color.notchCell`。
  - 左栏小幽灵 Logo：`DS.Color.ghostInk`、`DS.Color.ghostEdge`、`DS.Color.ghostHighlight`、`DS.Color.ghostBase`（零新增品牌色）。
  - 录制红点：`DS.Color.statusDanger`；完成角标：`DS.Color.statusSuccess`；状态标题：`DS.Typography.controlSemibold`；实时转写正文：`DS.Typography.bodyReading`（行距 `bodyReadingLineSpacing`）；计时器与快捷键徽章：`DS.Typography.caption` + `.monospacedDigit()`。
  - 动效：`DS.Motion.panel`（刘海展开）、`DS.Motion.disclosure`（状态切换与收起）、`DS.Motion.press`（按钮按压与复制反馈）、`DS.Motion.pendant`（完成态小幽灵轻弹性微跃）。
- **需新增至 `DESIGN.md` 的语义令牌**（修改后运行 `swift scripts/ds-theme.swift` 生成）：
  - Color roles：`notch-primary-surface`（亮白主按钮底色，如 `#FFFFFF`）、`notch-primary-ink`（亮白主按钮文字色，如 `#111318`）、`notch-keycap`（按钮内快捷键胶囊底色）。
  - Size tokens：`voice-notch-width`（`448pt`）、`voice-notch-min-height`（`156pt`）、`voice-notch-max-height`（`216pt`）、`voice-ghost`（`84pt`）、`voice-rec-dot`（`6pt`）、`voice-transcript-max-height`（`68pt`，约 3 行可滚）。
- **无障碍降级**：
  - `accessibilityReduceMotion == true`：面板以 `150ms` 淡入淡出替代弹簧拉伸，左栏小幽灵进入静止语义模式（见 2.2 节）。
  - VoiceOver：面板展开时主动播报「语音输入已准备 / 正在聆听」，结束时播报「已填入输入框」与字数；小幽灵画布标记 `.accessibilityHidden(true)`，所有按钮提供明确 `accessibilityLabel` 与键盘快捷键说明。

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
    ├─ 计算归一化 RMS 振幅 (0.0...1.0) ──▶ VoiceGhostView (小幽灵 Logo 状态与声纹动效)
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
| `app/Sources/Features/VoiceInput/VoiceNotchView.swift` | 刘海语音面板 UI（对齐 `DESIGN.md`，含状态栏、可滚动实时转写区、上下文按钮与动态快捷键徽章） |
| `app/Sources/Features/VoiceInput/VoiceGhostView.swift` | 左侧 SoloLab 终端小幽灵 Logo 视图（复用 `LaunchGhost` 矢量绘制基元，实现 6 大状态及 RMS 实时声纹动效） |
| `app/Sources/Features/Settings/VoiceSettings.swift` | 设置页「语音输入」分区（Gemini API Key 输入/校验、识别模式、语言、自定义词库、麦克风与行为选项） |
| `app/Sources/Features/Settings/ShortcutsSettings.swift` | 设置页统一「快捷键」分区（集中管理语音输入、消息发送/插话与工作台导航快捷键，含录制器与冲突校验） |
| `app/Sources/Store/ShortcutRegistry.swift` | 统一快捷键模型（`ShortcutAction`、`ShortcutBinding`）、持久化与冲突检测，供工作台与语音面板共同读取 |
| `app/Sources/Store/KeychainSecretStore.swift` | 基于 `Security.framework` 的 Keychain 封装，安全存取 Gemini API Key |

### 4.3 设置面板设计（语音输入设置 + 统一快捷键设置）

在 [SettingsView.swift](../../app/Sources/Features/Settings/SettingsView.swift) 的 `SettingsSection` 中新增两个独立侧栏分区：**「语音输入」**（`mic`）与 **「快捷键」**（`command`），沿用既有 `settingsGroup` + `SettingRow` + `ActionButton` 布局风格。非敏感配置存 `AppSettings`（`UserDefaults`），API Key 独立存于 macOS Keychain。

#### 4.3.1 「语音输入」设置面板（`SettingsSection.voice`）

按职责分为三个配置卡片：

1. **服务与 API 配置（Gemini Transcribe Live 1）**
   - **启用语音输入**：总开关（`Toggle`），关闭后不响应语音快捷键、不初始化音频会话。
   - **Gemini API Key**：
     - 提供 `SecureField` 输入框（带显示/隐藏切换），已保存时显示脱敏状态（如 `已保存 · AIza…9xQ2`），配套 `[ 保存 ]` / `[ 清除 ]` 操作；
     - 提供 **`[ 测试连接 ]`** 按钮：向 `v1beta` `BidiGenerateContent` 发起一次仅含 `setup` 的轻量握手，收到 `setupComplete` 后立即断开，内联展示测试状态（`未配置` / `测试中…` / `连接正常` / 具体失败原因，如密钥无效或网络不可达）；
     - 辅助说明行：注明模型固定为 `gemini-transcribe-live-1`、独立于 CLI 凭据、参考官方费率约 `$0.0064/分钟`。
2. **识别与内容选项**
   - **转写模式**：分段切换 `智能顺滑（SMART，推荐）`（自动过滤口语语气词、补全自然标点与中英文空格规整）或 `逐字原样（VERBATIM）`（完整保留原话）。
   - **识别语言**：下拉选择 `自动检测（88 种语言，支持中英混说，默认）`、`中文优先（zh-CN + en-US）`、`英文优先（en-US）` 或 `自定义语言列表`（手动填 BCP-47 代码）。
   - **自定义词库（Speech Biasing）**：多行词条编辑区（换行或逗号分隔），右上角实时展示词条计数（`N / 1,000`）；提供 `[ 填入常用开发词 ]`（如 `Sololab`, `ACP`, `SwiftUI`, `Rust`, `UniFFI`, `Codex`, `Antigravity`, `Grok`, `Pi`）与 `[ 清空 ]` 按钮。
   - **自动附加工作区术语**：可选开关（默认开启），开启后自动把当前项目名称及已接入 Agent 名称并入当次 `customVocabulary`（受 1,000 词上限截断），提升中英混说代码术语的命中率。
3. **音频与交互选项**
   - **麦克风设备**：下拉选择 `跟随系统默认` 或本机可用 `AVCaptureDevice` 输入设备，并附带当前系统麦克风权限状态标识（已授权 / 未授权 + `[ 打开系统设置 ]` 按钮）。
   - **完成后自动收起**：下拉选择 `手动关闭（默认）`、`3 秒后自动收起`、`5 秒后自动收起`（注：用户在输入框继续打字或发送消息时也会自动收起）。
   - **开始 / 结束提示音**：可选开关（默认关闭），开启后在进入聆听与完成写入时播放极轻的系统音效。
   - **触发快捷键概览**：只读展示当前语音输入快捷键（如 `⌥D`），右侧提供 **`[ 在快捷键设置中修改 ]`** 按钮一键跳转至 `SettingsSection.shortcuts`（单一配置入口，避免两处重复编辑）。

#### 4.3.2 统一「快捷键」设置面板（`SettingsSection.shortcuts`）

将当前分散在 `SettingsView`（「通用 → 发送快捷键」）、[Workbench.swift](../../app/Sources/Window/Workbench.swift)（硬编码 `⌘N`、`⌃⌘S`、`⇧⌘D`）以及新增的语音输入快捷键，全部收拢至统一的「快捷键」面板中集中管理与防冲突校验：

| 分组 | 动作项 | 默认快捷键 | 可编辑性 | 说明 |
| --- | --- | --- | --- | --- |
| **语音输入** | 开始 / 结束语音输入 | `⌥D` | 可自定义录制 | 唯一语音触发入口；修改后顶部语音刘海面板内的快捷键徽章同步更新 |
| **语音输入** | 取消 / 关闭语音面板 | `Esc` | 只读 | 语音面板激活期间生效 |
| **消息发送与编辑** | 发送消息 / 换行模式 | `Return` 发送 / `⇧Return` 换行 | 可切换模式 | 复用现有 `SendShortcut`（`Return` 或 `⌘Return`），原「通用」中的同项同步收敛至此 |
| **消息发送与编辑** | 排队发送 / 插话打断 | `⏎` / `⌘⏎`（或 `⌘⏎` / `⌥⌘⏎`） | 随发送模式联动只读展示 | 直观展示忙碌时的排队与插话组合键 |
| **工作台导航** | 新建无项目分组聊天 | `⌘N` | 可自定义录制 | 替代 `Workbench.swift` 中硬编码键位 |
| **工作台导航** | 折叠 / 展开侧边栏 | `⌃⌘S` | 可自定义录制 | 替代 `Workbench.swift` 中硬编码键位 |
| **工作台导航** | 打开设计系统规范总览 | `⇧⌘D` | 可自定义录制 | 替代 `Workbench.swift` 中硬编码键位 |
| **工作台导航** | 打开设置 | `⌘,` | 只读 | macOS 系统标准偏好设置快捷键 |

**快捷键录制与冲突校验规则**：

- **录制交互（`ShortcutRecorderControl`）**：点击右侧快捷键胶囊进入「按下快捷键…」态；按下合法组合键即保存；按 `Esc` 取消本次录制；支持单行「恢复默认」与面板底部「恢复全部默认快捷键」。
- **合法性约束**：自定义键位必须包含至少一个修饰键（`⌘` / `⌥` / `⌃` 或组合，禁止纯单字母/数字/空格/纯 `⇧+字符` 以免正常打字误触）。
- **冲突检测**：保存前实时检索 `ShortcutRegistry` 中所有应用内快捷键及系统保留键（`⌘Q`、`⌘W`、`⌘H`、`⌘M`、`⌘C`、`⌘V`、`⌘X`、`⌘A`、`⌘Z`、`⌘,`）；发生冲突时阻止写入并内联提示具体冲突动作名。
- **单一数据源**：`ShortcutRegistry` 统一存储于 `AppSettings`，`Workbench` 菜单/命令绑定、`VoiceInputController` 热键监听及 `VoiceNotchView` 按钮内的键帽提示实时读取同一份配置。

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
   - 实现 `VoiceNotchView` 与 `VoiceGhostView`（与 `LaunchGhost` 共享小幽灵矢量基元），通过 `swift scripts/ds-validate.swift && swift build --package-path app`。
3. **M3：工作台、设置与打包集成**
   - 实现 `ShortcutRegistry`、统一「快捷键」设置面板（`SettingsSection.shortcuts`）及「语音输入」设置面板（`SettingsSection.voice`，含 Gemini API Key 输入与测试连接、内容选项与跳转联动）。
   - 接入 `VoiceInputController` 快捷键监听（仅快捷键触发，不改 `Composer` 按钮栏）、`Editor` 光标处插入与动态键帽回显。
   - 更新 `scripts/run-app.sh` 的 `Info.plist` 与 Hardened Runtime entitlements。
4. **M4（可选）：系统级全局听写扩展**
   - 评估需求后再引入全局快捷键、辅助功能权限引导与跨应用写入/剪贴板降级。

### 验收清单

- [ ] **协议实测**：真实连接 `models/gemini-transcribe-live-1`，验证中文、英文及中英混说（含自定义词库术语）的流式 interim 与最终 SMART 定稿输出。
- [ ] **交互还原**：按 `⌥D` 顶部刘海平滑展开，完整经历 `正在准备 → 正在聆听（红点计时 + 小幽灵 Logo 声波/微声柱实时响应 + 实时上屏）→ 正在转写（小幽灵星芒）→ 已填入输入框（轻跃 + 完成角标）→ 已复制到剪贴板（轮廓涟漪）→ 退出收起`，并验证 `error` 摇头与 Reduce Motion 降级。
- [ ] **防吞字与草稿安全**：按下快捷键后立即说话不丢失开头；已有草稿和附件时在光标处精准插入而不覆盖原内容；不自动发送 ACP 消息。
- [ ] **仅快捷键触发与刘海零冲突**：确认主界面无新增语音按钮或菜单栏图标；语音输入仅由快捷键触发，展开时自动收起额度面板并静默顶部悬停小幽灵吊坠，录音中点击菜单栏额度图标不中断录制，关闭后额度面板与吊坠交互完全恢复；无刘海显示器上居中贴顶正常展示。
- [ ] **设置与统一快捷键面板**：「语音输入」面板支持 API Key 安全保存/清除/测试连接，以及转写模式、语言、词库、麦克风与自动收起配置；「快捷键」面板集中展示并管理语音、发送/插话与工作台全部快捷键，修改语音快捷键后冲突检测生效且刘海面板键帽文案实时同步。
- [ ] **异常与边界**：覆盖未配置 API Key、拒绝麦克风权限、空语音结束、录制中途断网保留已识别文本、按 `Esc` 立即释放麦克风（系统红点熄灭）与接近 10 分钟自动收尾。
- [ ] **合规与校验**：`Keychain` 存储无明文泄露；不触碰任何 CLI 凭据与非 ACP 对话路径；`swift scripts/ds-validate.swift && swift build --package-path app` 与 Release 打包签名全部通过。
