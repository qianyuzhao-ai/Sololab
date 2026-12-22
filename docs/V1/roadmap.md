# Sololab 分阶段实施路线图

当前进入 Phase 1。Rust 是唯一引擎，现有 Antigravity、Codex 与后续适配器共享同一套进程和会话管理。每项功能分别记录离线协议测试和真实 CLI 验收结果，按[验收清单](acceptance-criteria.md)追踪缺口。

## Phase 0

窗口、侧栏、Focus 会话、悬浮输入框和 Design Lab 已有原生实现。侧栏支持文件夹与无目录聊天混排，置顶与普通区分别排序。主应用已经移除模拟引擎。协议样本只用于测试与设计验证。

继续执行[输出采样](output-and-ui.md)和[界面验收](acceptance-criteria.md#phase-0)。重点覆盖 IME、长文本选区、审批、窗口与全屏切换、减少动态效果和高频流式性能。四家真实采样与帧率指标按实测结果单独标记。

## Phase 1

### 已实现

- [同仓构建](architecture.md)由 Cargo 生成静态库，UniFFI 提供强类型绑定。启动脚本和 CI 均先构建内核。
- Rust 负责 Antigravity 和 Codex 双向通信、每会话独立进程组、多轮、工具更新、权限队列、附件和取消。真实双轮已验证，离线测试覆盖审批回传、准备阶段停止及已发轮次取消。
- Rust SQLite 已保存项目和侧栏布局，覆盖旧数据导入、同区混排和失效条目过滤。
- Antigravity 和 Codex 支持本地聊天及草稿恢复、CLI 历史发现和原 ID 续接。已用独立会话验证终端发起、重新打开数据库后在应用内续接、终端接续和刷新去重。

### 仍需验证与扩展

| 工作项 | 通过条件 |
| --- | --- |
| Antigravity、Codex 故障测试 | 真实工具允许与拒绝、取消后重发、进程树回收和两会话同 ID 竞争按[验收清单](acceptance-criteria.md#phase-1)记录 |
| 诊断与性能 | CLI 路径配置、认证与协议状态分开显示，脱敏 stderr。测试高频长输出的内存和界面延迟 |
| Grok Build、Pi | 在 Rust 中分别实现能力和反向请求差异，逐家验证 session/list 与 session/load。UI 仅启用已通过验收的入口 |

## Phase 2：持久化与工作区深度感知

**目标**：让 Sololab 成为每天可稳定信赖的主力桌面工具。

### 关键交付物
1. **本地持久化**：在现有聊天快照基础上增加配置引用及 FTS5 索引。按[产品规格](product-spec.md)区分原生续接、历史带入新会话和只读浏览。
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
