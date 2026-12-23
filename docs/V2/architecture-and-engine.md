# Sololab V2 并发架构与引擎契约拓展

V2 延续 V1「**SwiftUI / AppKit 专注原生交互与渲染，Rust（`sololab-core` + `sololab-acp`）作为唯一业务与状态引擎**」的分层原则。多 Agent 协同能力在 Rust 内核中新增**协同编排层（Orchestration Layer）**，向下复用经 V1 验证的单会话 ACP 进程管理，向上通过 UniFFI 暴露值类型快照与命令。

---

## 1. 整体架构拓扑

```mermaid
flowchart TD
    UI["SwiftUI / AppKit (Focus · Split · Grid · Handoff)"] <--> Store["WorkbenchStore / CollaborationStore"]
    Store <--> FFI["SololabCore · UniFFI 强类型桥接"]
    FFI <--> Orch["sololab-core :: orchestrator (协同编排 · 广播 · 交接 · 待办聚合)"]
    Orch <--> WT["sololab-core :: worktree (Git Worktree 托管 · Diff 快照)"]
    Orch <--> Lock["独占资源仲裁 (Chrome MCP 锁 · 会话互斥锁)"]
    Orch <--> Sessions["独立会话池 (每活跃子会话独立任务与命令队列)"]
    Sessions <--> ACP["sololab-acp (按连接隔离 stdio 帧传输)"]
    ACP <-->|stdio| Agy["agy acp"]
    ACP <-->|stdio| Codex["codex-acp"]
    ACP <-->|stdio| Grok["grok agent stdio"]
    ACP <-->|stdio| Pi["pi-acp"]
    Orch <--> DB["SQLite · WAL (chats + collab_groups + worktrees + handoffs)"]
```

### 核心架构不变量

1. **ACP 绝对边界**：`orchestrator` 只在本地组装提示词、文件引用与 Diff 文本，再交由目标子会话的标准 ACP 通道执行 `session/new`、`session/load`、`session/prompt` 与 `session/cancel`。不引入任何绕过 ACP 的进程间黑盒调用。
2. **一活跃子会话一进程组**：即使同屏并排 3 个同一家 CLI（例如 2 个不同思考强度的 Codex + 1 个 Antigravity），每个活跃子会话仍然独占各自的 ACP 进程组与连接 ID，避免 `sessionId`、环境变量、工作目录或取消信号串线。
3. **故障域完全隔离**：任一子会话发生握手超时、JSON-RPC 协议异常、进程崩溃或未认证错误，只将该子会话置为中断/错误态，不影响同协同组内其他并行子会话的流式读取与持久化。

---

## 2. UniFFI 引擎契约拓展草案

在保持 V1 现有单会话调用（`submit`、`takeUpdate`、`answer`、`cancel`、`close` 等）向后兼容的基础上，V2 规划新增以下编排接口（草案阶段，落地前以 `core/crates/sololab-core` 导出为准）：

### 2.1 协同组与分栏生命周期

| 规划接口 | Rust 内核职责 | UI 侧行为 |
| --- | --- | --- |
| `createCollabGroup(projectId, mode, lanes)` | 在单个 SQLite 事务中创建协同组与各路子会话元数据；若 `mode == Worktree`，先校验 Git 仓库并初始化各路受管工作树 | 切换主画布至 Split 视图，按分栏展示就绪态或工作树准备进度 |
| `attachSessionToGroup(groupId, sessionId, position)` | 将现有空闲/历史会话编入指定分栏位置，校验项目路径兼容性 | 动态插入新分栏，保持其余在途分栏流式渲染不中断 |
| `detachSessionFromGroup(groupId, sessionId)` | 解除编组关联，不终止在途任务，保留原会话历史与 Worktree 绑定（如有） | 分栏平滑收拢，被移出会话回到侧栏普通会话列表 |

### 2.2 广播提交与单路重试

- `broadcastPrompt(groupId, targetSessionIds, text, files)`：
  1. **前置能力预检**：并行核对各目标子会话对应 CLI 的握手能力（如 `image`、`embeddedContext`）与当前运行态（拒绝已有在途 `prompt` 的子会话）。若某路不支持当前附件类型，返回结构化预检清单供前端提示用户确认，不发生「半路静默漏发」。
  2. **原子分发批次**：生成唯一 `broadcastId`，在事务中记录本次广播关联的各路 `turnId`，随后并发向各子会话命令队列投递独立 `submit` 任务。
  3. **独立重试**：某一路提交前或运行初失败时，调用单路 `retryBroadcastLane(broadcastId, sessionId)` 仅重发该失败子会话输入快照。

### 2.3 上下文交接（Handoff）构建与投递

- `prepareHandoffPreview(sourceSessionId, turnRange, includeDiff)`：
  - Rust 从本地快照提取指定轮次的用户问题与模型结论文本（自动剥离未选中的工具原始大载荷与临时截图），并针对源会话 `cwd` 执行只读 Git 状态与 Unified Diff 采集（单次采集设超时与字节上限，超大 Diff 自动转为文件列表摘要 + 按需勾选）。
  - 返回 `HandoffDraft`（含推荐摘要文本、文件变更统计、预估字节大小及目标 CLI 能力匹配提示）。
- `commitHandoff(draft, targetSessionSpec)`：
  - 若目标为新建会话则先创建本地记录，随后在 SQLite `handoff_links` 表写入双向溯源记录（`sourceSessionId`、`sourceTurnId`、`targetSessionId`、`targetTurnId`），并将确认后的交接内容通过目标会话的标准 ACP `submit` 通道发出。

### 2.4 全局活跃状态与待办聚合

- `pollActiveWorkbenchDigest()`（或基于版本号的增量快照）：
  - 以轻量摘要结构一次性返回所有在途会话的运行态、耗时、最新活动工具标题、上下文水位以及**全局待决审批/问答列表（`PendingDecisionItem`）**。
  - 每条 `PendingDecisionItem` 严格携带 `sessionId`、`connectionId`、`token`、所属项目/Worktree 标识、Agent 类型以及原样保留的选项数组。审批提交依然复用绑定 `sessionId + token` 的 `answer(id, token, choice)`，从接口层杜绝跨会话批量盲批。

---

## 3. 受管 Git Worktree 机制设计

为解决多 Agent 并行改代码的冲突，Rust 新增 `worktree` 模块管理受管工作树：

1. **目录规范**：统一存放于 `~/Library/Application Support/Sololab/Worktrees/<project-uuid>/<lane-short-id>/`，避免污染用户主项目父目录或触发主项目的文件监听器风暴。
2. **分支命名**：基于当前主项目 `HEAD` 创建受管分支 `sololab/collab-<group-short-id>-<lane>`。创建前检查仓库是否有效（空仓库无首笔 commit 时明确提示需先完成初始提交，降级为共享目录）。
3. **变更统计与补丁同步**：
   - 只读调用 `/usr/bin/git -C <worktree_path> status --porcelain=v2 --branch` 与 `git diff` 计算变更统计。
   - 用户选择「采纳某分栏改动到主工作区」时，先检查主工作区是否存在冲突的未提交脏文件；干净或用户确认后通过 `git diff --binary` 生成补丁并在主工作区先执行 `--check` 预检，预检通过才应用，遇到冲突立即中止并给出冲突文件列表，绝不执行破坏性的 `git reset --hard`。
4. **安全回收**：删除会话或解散协同组时，先执行脏状态检查（含未跟踪文件与未合并提交）。干净工作树自动执行 `git worktree remove` 与受管空分支清理；存在未采纳改动时返回需用户确认的提示。

---

## 4. 多路高频流式性能与背压控制

当 Split（3 路并发）或后台（4–6 路并发）同时以高频输出 Markdown 与工具流时，必须守住 **120Hz（帧预算 ≤ 8.33ms）** 的原生丝滑体验：

- **Rust 侧合批归约**：每路子会话仍在各自 Tokio 任务内独立解析 stdout 字节流并归约块状态，仅标记 `dirty` 位；UI 采样周期维持约 `16ms` 按需拉取当前可见分栏的 `TurnView` 增量，后台不可见会话降低 UI 摘要刷新频率至 `250ms`（仅刷新卡片状态词、耗时与待办计数，不触发后台完整 Markdown 排版树重建）。
- **已完成块冻结**：延续增量块缓存策略，已闭合的历史轮次与代码块锁定渲染结果，多栏并排流式输出只重排各栏最末尾活跃块。
- **退出与批量取消回收**：关闭协同组或应用退出（`shutdown`）时，并行向所有活跃子会话发出 `session/cancel` 并清理未决审批，统一共享 `2s` 取消等待 + `1s` `SIGTERM` → `SIGKILL` 进程组回收超时窗口（总阻塞时间不随会话数线性累加）。

---

## 5. SQLite 存储表拓展草案

在 `sololab.db` 现有 `workspace_layout`、`chats`、`archived_sessions` 基础上，采用向前兼容迁移新增：

| 表名 | 核心字段 | 用途 |
| --- | --- | --- |
| `collab_groups` | `id`, `project_id`, `title`, `workspace_mode`, `active_layout`, `created_at`, `updated_at` | 保存协同组元数据、共享/Worktree 模式与分栏顺序 |
| `collab_group_members` | `group_id`, `chat_id`, `slot_index`, `role_label`, `worktree_id` | 关联组内各子会话位置、角色标签（如 Planner / Coder / Reviewer） |
| `managed_worktrees` | `id`, `project_id`, `chat_id`, `path`, `branch_name`, `base_commit`, `state` | 追踪受管 Git Worktree 路径、基线提交与清理状态，防止孤儿目录残留 |
| `handoff_links` | `id`, `source_chat_id`, `source_turn_index`, `target_chat_id`, `target_turn_index`, `summary`, `created_at` | 记录跨会话交接谱系，支撑时间线双向溯源跳转 |
