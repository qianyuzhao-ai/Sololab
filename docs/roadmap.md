# Sololab 分阶段实施路线图

> 原则：**先立审美与手感，再接真实协议内核，最后做多 Agent 规模化编排**。每个阶段都有可独立验证的交付标准，避免半成品堆砌。

---

## Phase 0：Focus 核心界面与 UI/UX 极致打磨（当前重点）

**范围严格收敛**：只做 **窗口外框 + 侧边栏 + Focus 单会话 + 悬浮输入框**（以及用于自我打磨的 Design Lab），暂不做 Split / Grid / Inspector 等次级视图，把 100% 精力集中在每天看 8 小时的核心画面。

### 关键交付物
1. **AppKit 融合窗口壳**：Arc / Dia 式「通透外壳 + 圆角浮起内容画布」、精准对齐的红绿灯、平滑侧边栏折叠联动。
2. **Design Tokens & 动效基座**：Light（温润纸感）/ Dark（静谧碳黑）双主题完整调色板、同心圆角尺度、临界阻尼弹簧与 `Reduce Motion` 适配。
3. **侧边栏精雕**：工作区分组、零换行噪音的会话列表、细腻呼吸状态点、原生半透明选中态。
4. **Focus 单会话流**：单行极简顶栏、柔和左对齐用户提问块、无边框内联思考链与工具调用时间线、建筑感权限审批卡、Craft 级 Markdown 与代码块。
5. **雕塑感悬浮输入框**：AppKit 中文 IME 安全多行编辑器、按需展开的 `@` 上下文轻胶囊、Agent 源定位切换 Popover、Send ↔ Stop 丝滑形变按钮。
6. **Design Lab 沙盒（`⌘⇧D`）**：全组件平铺 + 慢放动效滑块（1× / 0.5× / 0.25×）+ Light/Dark 双主题对照。

### 阶段验收标准
- Light 与 Dark 两种模式下，连续审视真实截图无视觉刺点、无多余边框与拥挤感。
- 侧边栏折叠、思考链/工具详情展开、审批卡决策、输入框高度伸缩、流式滚底均可随时打断且稳定 120fps。
- 模拟高密度流式对话（思考 + 多工具 + 权限审批 + 长代码块）体验自然流畅。

---

## Phase 1：Rust 核心内核与真实 ACP 协议接入

**目标**：建立 `core/` Rust Workspace 并通过 UniFFI 桥接到 Swift，无缝替换 Mock 引擎，真正驱动本机 ACP CLI。

### 关键交付物
1. **`sololab-acp` Crate**：
   - 完整实现 ACP JSON-RPC 2.0 NDJSON 协议（`initialize` / `session/new` / `session/prompt` / `session/update` / `session/request_permission` / `session/cancel`）。
   - macOS 登录 Shell `$PATH` 与环境变量自动探测与缓存。
   - 独立进程组（`setpgid`）托管、优雅取消（`session/cancel` → `SIGTERM` → `SIGKILL`）、stderr 环形诊断日志。
2. **帧对齐事件合批器（`EventCoalescer`）**：后台 16ms 合批 delta，跨 UniFFI 推送至 Swift `@MainActor`。
3. **`sololab-ffi` & Swift 桥接**：通过 `uniffi-rs` 自动生成强类型 Swift 绑定与 `SololabCore.xcframework` 构建脚本。
4. **通用 ACP CLI 注册表界面**：支持配置、探测与一键健康检查 `claude-code-acp`、`codex-acp`、`gemini --experimental-acp`、`opencode acp` 及任意自定义本机 CLI。

### 阶段验收标准
- 至少实测跑通 2 个本机真实 ACP CLI 的完整多轮对话、思考流、工具调用与权限审批。
- 强制中止会话或关闭 App 后无任何残留后台 CLI 进程。

---

## Phase 2：持久化与工作区深度感知

**目标**：让 Sololab 成为每天可稳定信赖的主力桌面工具。

### 关键交付物
1. **`sololab-storage`（SQLite + WAL + FTS5）**：会话、消息、工具调用、草稿与 Agent 注册表全量落盘，重启秒级无损恢复。
2. **`⌘K` 零延迟命令面板**：接入 Rust FTS5 毫秒级全历史会话检索 + 快捷切换工作区/会话/新建 Agent。
3. **`sololab-workspace`**：基于 `ignore` 的极速 `@` 文件路径模糊补全（严格遵循 `.gitignore`），基于 `notify` (FSEvents) 的工作区变更与 Git 分支/Diff 感知。
4. **增量 Markdown / 代码高亮缓存**：已闭合段落冻结缓存，超长对话（100+ 轮）依然零卡顿。

---

## Phase 3：多 Agent 并行协同与进阶视图

**目标**：在核心 Focus 体验与 Rust 并发内核成熟后，按统一视觉语言扩展多 Agent 协同能力。

### 关键交付物
1. **Split 并排对比模式**：2–3 个 Agent 同屏并排运行 + 同步广播提问（Broadcast Prompt）。
2. **Mission Grid 并行监控**：后台多 Agent 实时状态卡片、跨会话一键权限审批与动态状态胶囊。
3. **Agent 接力与内嵌审查**：将 Agent A 的产出/Diff 一键作为上下文转交给 Agent B 评审；内嵌代码 Diff 查看与按会话持久化的权限策略。

---

## Phase 4：工程化与发布打磨

- 标准 Xcode 工程整合（AppIcon、签名、公证、Instruments 内存与帧率剖析）。
- 长会话压力测试（多 CLI 并发高频流式输出下的 CPU/内存与 120fps 稳定性验证）。
- 自动更新（Sparkle）与诊断日志导出。
