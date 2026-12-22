# Sololab 分阶段实施路线图

> 优先验证 Focus 核心体验，再接入真实 CLI。各阶段必须记录[验收场景](acceptance-criteria.md)的环境、结果和失败原因。首批始终限定四家，后续并行视图不扩大 CLI 名单。

---

## Phase 0：Focus 核心界面与 UI/UX 极致打磨（当前重点）

**前置工作**：先按[四家输出与界面适配](output-and-ui.md)采集并对比真实 CLI 输出和历史回放，再确定组件边界与 Mock 数据。Phase 0 可使用独立采样工具，无需先完成 Rust 引擎。

**范围严格收敛**：只做 **窗口外框 + 侧边栏 + Focus 单会话 + 悬浮输入框**（以及用于自我打磨的 Design Lab），暂不做 Split / Grid / Inspector 等次级视图，把 100% 精力集中在每天看 8 小时的核心画面。

### 关键交付物
1. **AppKit 融合窗口壳**：Arc / Dia 式「通透外壳 + 圆角浮起内容画布」、精准对齐的红绿灯、平滑侧边栏折叠联动。
2. **Design Tokens & 动效基座**：Light（温润纸感）/ Dark（静谧碳黑）双主题完整调色板、同心圆角尺度、临界阻尼弹簧与 `Reduce Motion` 适配。
3. **侧边栏精雕**：工作区分组、零换行噪音的会话列表、细腻呼吸状态点、原生半透明选中态。
4. **Focus 单会话流**：单行极简顶栏、柔和左对齐用户提问块、无边框内联思考链与工具调用时间线、建筑感权限审批卡、Craft 级 Markdown 与代码块。
5. **雕塑感悬浮输入框**：AppKit 中文 IME 安全多行编辑器、按需展开的 `@` 上下文轻胶囊、Agent 源定位切换 Popover、Send ↔ Stop 丝滑形变按钮。
6. **Design Lab 沙盒（`⌘⇧D`）**：全组件平铺 + 慢放动效滑块（1× / 0.5× / 0.25×）+ Light/Dark 双主题对照。
7. **Mock 引擎**：覆盖四家询问、异常、停止和只读历史。搜索、配置和附件使用模拟数据。

### 阶段验收标准
- Light 与 Dark 两种模式下，连续审视真实截图无视觉刺点、无多余边框与拥挤感。
- 侧边栏、工具详情、审批、输入框与滚动均可打断。在 120Hz 设备上以 120fps 为目标，按验收清单记录实测数据。
- 模拟高密度流式对话（思考 + 多工具 + 权限审批 + 长代码块）体验自然流畅。

---

## Phase 1：Rust 核心内核与真实 ACP 协议接入

**目标**：在独立的 `Sololab-Rust` 仓库构建 Rust 核心引擎 Workspace，并通过 UniFFI（`SololabCore.xcframework`）桥接到 `Sololab-Swift` 的 `EngineBridge/` 层，无缝替换 Mock 引擎，真正驱动本机 ACP CLI。

### 关键交付物
1. **`sololab-acp` Crate**：
   - 实现 ACP v1 握手、认证状态、能力协商、新建、多轮对话、反向请求和取消。逐家用终端创建的测试会话验证 session/list 可见性和 session/load 回放，跨重启恢复在 Phase 2 交付。
   - macOS 登录 Shell `$PATH` 与环境变量自动探测与缓存。
   - 每个活跃会话独占一个 ACP 入口进程及独立进程组，按引擎契约停止和回收。
2. **事件合批器**：后台按约 16ms 合并相邻增量，全局有界队列向 Swift 投递，审批和终态及时刷新。
3. **`sololab-ffi` & Swift 桥接**：通过 `uniffi-rs` 自动生成强类型 Swift 绑定与 `SololabCore.xcframework` 构建脚本。
4. **四家配置与健康检查**：仅支持 [Google Antigravity、Codex、Grok Build 与 Pi](acp-compatibility.md)，分别报告 CLI、适配器、协议及认证状态。

### 阶段验收标准
- 四家逐一跑通真实多轮对话、工具事件、停止和各自支持的询问路径。思考流按能力验证，不能以其他 CLI 通过替代。
- 关闭会话后无本会话专属进程残留，其他会话可继续；正常退出应用后回收所有专属进程。

---

## Phase 2：持久化与工作区深度感知

**目标**：让 Sololab 成为每天可稳定信赖的主力桌面工具。

### 关键交付物
1. **本地持久化**：SQLite + WAL + FTS5 保存历史、草稿和配置引用。按[产品规格](product-spec.md)区分原生续接、历史带入新会话和只读浏览。
2. **⌘K 命令面板**：FTS5 全文检索与工作区、会话切换。
3. **`sololab-workspace`**：基于 `ignore` 的极速 `@` 文件路径模糊补全（严格遵循 `.gitignore`），基于 `notify` (FSEvents) 的工作区变更与 Git 分支/Diff 感知。
4. **增量 Markdown / 代码高亮缓存**：冻结已完成内容块，验证 100 轮以上对话。
5. **本地 CLI 历史**：四家均需支持从空白 Sololab 数据库发现、预览和续接终端旧会话，刷新时合并同一来源的记录。

**验收**见[历史恢复与检索](acceptance-criteria.md#phase-2)。

---

## Phase 3：多 Agent 并行协同与进阶视图

**目标**：在核心 Focus 体验与 Rust 并发内核成熟后，按统一视觉语言扩展多 Agent 协同能力。

### 关键交付物
1. **Split 并排对比模式**：2–3 个 Agent 同屏并排运行 + 同步广播提问（Broadcast Prompt）。
2. **Mission Grid 并行监控**：后台多 Agent 实时状态卡片、跨会话一键权限审批与动态状态胶囊。
3. **Agent 接力与内嵌审查**：预览并确认交接的 Diff 和上下文。跨会话审批始终绑定原请求，禁止批量放行。

**验收**见[并行协作](acceptance-criteria.md#phase-3)。

---

## Phase 4：工程化与发布打磨

- 标准 Xcode 工程整合（AppIcon、签名、公证、Instruments 内存与帧率剖析）。
- 长会话压力测试（多 CLI 并发高频流式输出下的 CPU/内存与 120fps 稳定性验证）。
- 自动更新（Sparkle）与诊断日志导出。

**验收**见[发布检查](acceptance-criteria.md#phase-4)。
