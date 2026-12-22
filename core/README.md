# Sololab Rust 内核

所有 CLI 连接只允许使用 ACP。新增适配器和调试工具必须遵循[连接规则](../docs/V1/acp-compatibility.md#连接规则)，不得实现非 ACP 回退。

[macOS 应用](../app/README.md)直接链接本目录编译的静态库。Rust 是唯一 CLI 引擎。SwiftUI 负责原生显示、编辑与拖拽交互。

| 入口 | 职责 |
| --- | --- |
| [sololab-acp](crates/sololab-acp/src/transport.rs) | 子进程组、管道、增量读帧、写入和回收 |
| [sololab-core](crates/sololab-core/src/lib.rs) | UniFFI 导出、Tokio 运行时、会话隔离、当前轮快照 |
| [session.rs](crates/sololab-core/src/session.rs) | 握手、多轮、工具更新、审批、停止 |
| [prompt.rs](crates/sololab-core/src/prompt.rs) | 查找 agy 与 codex-acp、校验及读取附件 |
| [workspace.rs](crates/sololab-core/src/workspace.rs) | SQLite、旧偏好导入和跨类型排序 |

在仓库根目录使用稳定版 Rust、Cargo 和完整 Xcode。首次构建需要下载锁文件对应的依赖。SwiftPM 和 Xcode 在解析包前需要本地生成物。

```sh
./scripts/build-core.sh
swift build --package-path app
swift test --package-path app
```

修改 Rust 代码后再次执行构建脚本。`./scripts/run-app.sh` 会自动执行这一步。发布模式使用 `./scripts/build-core.sh release` 和 `swift build -c release --package-path app`。提交 `core/Cargo.lock`，忽略 `core/target/` 和 `app/Generated/`。

在本目录运行 Rust 离线测试

```sh
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
```

读帧测试使用[协议样本](../docs/V1/fixtures/cli-output.synthetic.jsonl)。真实 CLI 测试通过 Swift 集成测试显式开启。见[引擎契约](../docs/V1/engine-contract.md)。
