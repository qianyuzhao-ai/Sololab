# Sololab 单仓架构

## 1. 运行边界

**CLI 连接只走 ACP。** 无论是原生入口还是适配器，Rust 都通过本地 stdio 协商 ACP。历史导入、同步和续接与实时聊天遵循同一[连接规则](acp-compatibility.md#连接规则)。Swift 不启动 CLI，Rust 不提供非 ACP 备用通道。

**Rust 是唯一业务引擎。** 主应用、Xcode 调试和集成测试链接同一套 Rust 实现。SwiftUI 与 AppKit 负责原生窗口、表单、输入法、拖拽、选区和渲染。Rust 负责 CLI 探测、附件读取、ACP、会话、进程、权限、工具更新、取消、排序及持久化。缺少 Rust 产物时构建失败，应用不提供引擎切换开关。

```mermaid
flowchart TD
    UI["SwiftUI / AppKit"] <--> Store["WorkbenchStore / Conversation"]
    UI <--> Client["RustCoreEngineClient"]
    Client <--> Bindings["SololabCore · UniFFI"]
    Store <--> Bindings
    Bindings <--> Core["sololab-core · Tokio"]
    Core <--> ACP["sololab-acp"]
    ACP <-->|stdio| Agent["agy acp"]
    ACP <-->|stdio| Codex["codex-acp"]
    Core <--> DB["SQLite · WAL"]
```

| 仓库入口 | 代码责任 |
| --- | --- |
| [app/Sources/](../../app/Sources/) | `SololabApp` 组装依赖。Store 提供可观察的展示数据，窗口退出时调用 shutdown |
| [EngineBridge](../../app/Sources/EngineBridge/) | 将会话 ID、工作目录和输入快照交给 Rust，转换返回类型。视图不持有管道、JSON-RPC 请求或 CLI 进程 |
| [sololab-core](../../core/crates/sololab-core/src/) | 直接导出 UniFFI 接口。一个引擎持有一个 Tokio 运行时，每个会话独立任务、命令队列和快照 |
| [sololab-acp](../../core/crates/sololab-acp/src/) | 进程与标准流传输，按连接隔离帧缓存。无 SwiftUI、SQLite 或 UniFFI 依赖 |
| [协议样本](fixtures/cli-output.synthetic.jsonl) | Rust 读帧回放。Swift 集成测试另用受控 stdio 进程测试交互 |

## 2. 构建和交付

从仓库根目录构建。只需要当前检出、稳定 Rust 工具链与支持 macOS 27 的 Xcode。首次打开 Xcode 工程前先执行第一行。

```sh
./scripts/build-core.sh
swift scripts/ds-validate.swift && swift build --package-path app
swift test --package-path app
cargo fmt --manifest-path core/Cargo.toml --all -- --check
cargo clippy --manifest-path core/Cargo.toml --workspace --all-targets --locked -- -D warnings
cargo test --manifest-path core/Cargo.toml --workspace --locked
```

1. [构建脚本](../../scripts/build-core.sh)用同一份 Cargo.lock 编译绑定生成器和内核。动态库仅供 UniFFI 提取元数据，最终应用链接静态库。
2. 生成的 Swift 代码放在 `app/Generated/Bindings/`，C 头文件、module map 与静态库放在 `app/Generated/sololab_coreFFI.xcframework`。SwiftPM 的 SololabCore target 依赖本地 binary target。仅构建本机架构。
3. 生成目录和 Cargo target 目录均不提交。改动 Rust、依赖或导出接口后重跑脚本；[一键启动](../../scripts/run-app.sh)已包含生成步骤。发布与调试配置分别使用 `release` 和 `debug` 参数。
4. [Rust CI](../../.github/workflows/core.yml)运行格式、Clippy 和测试。[应用 CI](../../.github/workflows/ds-validate.yml)执行设计系统检查、生成桥接、链接与离线集成测试。普通 CI 不登录模型服务。

## 3. 一次对话如何执行

1. 用户发送时，Swift 传入本地会话 UUID、可选项目路径、文本与附件路径。Rust 在 PATH、用户本地安装目录和常见 Homebrew 路径查找 agy 和 codex-acp。直接传递参数数组，使用项目 cwd 或独立持久目录。工作目录不构成文件沙箱。
2. 首轮启动独立进程组并协商 ACP v1。Rust 校验普通文件，图片以 image 发送（合计最多 5 MiB），UTF-8 文本以内嵌 resource 发送（合计最多 256 KiB）。视频、其他二进制文件和超出各自剩余内嵌额度的图片或文本自动以本地 resource_link 引用，不占用内嵌额度。缺少所需的 image 或 embeddedContext 能力时终止发送并保留草稿。准备阶段超时 30 秒。认证由 CLI 处理，握手只证明协议可用。
3. 对于支持 loadSession 的 ACP 入口，每轮释放进程，下一轮复核目录并调用 session/load，仍使用原 sessionId。单会话同一时刻只接收一个 prompt。stdout 按字节分帧，单帧上限 8 MiB，保留跨分片 UTF-8 和原始请求 ID 类型。stdin 使用独立写任务。当前 stderr 丢弃，后续诊断需先脱敏。
4. Rust 归约工具、文本与审批，维护当前轮最新快照。Swift 只在该轮活跃时约每 16 ms 读取变化，替换当前轮显示，已结束轮次留在画布。快照数量有界，单轮内容大小仍随输出增长。性能验收单独记录长轮次传输量与帧耗时。
5. 取消先处理未决审批再发送取消通知。等待 2 秒仍无终态时关闭本连接，向所属进程组发送 TERM，最多等 1 秒再升级 KILL 并回收。关闭应用时等待会话释放。协议错误或异常退出不自动重发提示词。详见[引擎契约](engine-contract.md)。

## 4. SQLite 与旧数据

Rust 的 [WorkspaceDb](../../core/crates/sololab-core/src/workspace.rs) 打开 `~/Library/Application Support/Sololab/sololab.db`。SQLite 启用 WAL，`workspace_layout` 用一条记录原子保存项目、颜色、排序和置顶。拖拽跨越置顶边界会被拒绝，移动时保留另一区占用的位置。

首次打开且表中无布局时，Swift 提供 `workspace.projects.v1` 与 `sidebarLayout.v2` 的旧数据。Rust 解析后执行 INSERT OR IGNORE。已保存的空布局也算有效，禁止下次启动重新导入。旧偏好保留作备份，正常写入只到 SQLite。打开或读取失败时提示用户并暂停保存，写入失败时显示错误。

[历史存储](../../core/crates/sololab-core/src/history.rs)使用 chats 表按本地 UUID 保存快照，索引以 CLI 来源和原生 ID 组合去重，发往 ACP 的 ID 保持原样。旧库中的会话和归档标记在同一事务中迁移到 Antigravity 名下。chat_selection 保存上次选择。启动先读取本地快照，再按需同步当前聊天。快照包含工作目录、展示内容、草稿、附件引用和中断标记，排除审批令牌、交互式问题和原始工具参数及输出。

启动时先显示本地快照，并行准备 Antigravity 和 Codex。每个来源使用独立的 Rust Engine，连接、错误状态、权限令牌和缓存版本互相隔离。Rust 通过 `initialize` 建立只读 ACP 连接，缓存握手能力，复用连接查询 `session/list`。连接失效时允许重新握手一次。此连接不加载会话、不提交消息，退出时回收。启动动画上限为 1.2 秒，网络和进程等待不阻塞窗口。

默认在启动和回到前台时分页获取列表元数据。Rust 在事务中按来源和原生 ID 去重，跳过 archived_sessions 中已归档的 ID。仅同步仍跟随 CLI 的标题，保留用户改名、草稿、置顶和排序。自动同步关闭时仍准备连接。

优先检查当前会话，各 CLI 并行检查各自最近 3 条，同一来源内串行回放，重复 ID 只处理一次。用原生 ID、工作目录和上次成功回放的 `updatedAt` 判断缓存命中。命中时跳过正文请求。缺失时间戳的旧缓存按需复核。回放成功后才保存版本、模型和合并结果，失败保留旧版本并允许重试。其他会话按需加载。增量以会话为单位，变化的会话仍需完整回放，发送前始终重新核对原会话。

独立连接调用 session/load 回放指定 ID 的内容，拒绝交互请求。按提问顺序核对本地与回放，补全截断的回复并追加终端新增轮次。回放不完整或提问分叉时保留本地内容并报错。侧栏归档不删除 CLI 历史。
