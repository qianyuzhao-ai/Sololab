# Sololab 文档中心

**Sololab** 是面向 macOS 开发者的原生多 Agent 工作台。首批仅通过 ACP 接入 Google Antigravity（反重力）、Codex、Grok Build 与 Pi。

- **外观与交互标杆**：Dia · Arc · Craft（克制、温润、有雕塑感的外框画布、极致的物理交互动效）
- **技术栈**：**Swift（SwiftUI + AppKit）** 原生表现层 + **Rust（`sololab-core` / Tokio / UniFFI）** 核心业务与协议引擎

## 文档索引

| 文档 | 内容说明 |
| --- | --- |
| [architecture.md](./architecture.md) | Swift UI + Rust Core 整体技术架构、UniFFI 桥接、ACP 进程运行时、120fps 流式渲染与目录规范 |
| [design-system-and-ux.md](./design-system-and-ux.md) | Dia / Arc / Craft 风格视觉与交互规范、Phase 0 三大核心界面（侧边栏 / Focus 单会话 / 悬浮输入框）精雕蓝图 |
| [roadmap.md](./roadmap.md) | Phase 0 至 Phase 4 的交付范围与验收入口 |
| [product-spec.md](./product-spec.md) | 首版范围、用户流程、恢复路径与数据边界 |
| [acp-compatibility.md](./acp-compatibility.md) | 四家启动命令、本机握手记录、权限差异与依据 |
| [engine-contract.md](./engine-contract.md) | Mock 与真实引擎共用的状态、事件和进程生命周期 |
| [acceptance-criteria.md](./acceptance-criteria.md) | 各阶段可复现的验收场景 |

## 当前阶段

> **Phase 0 — UI/UX 精雕规划期**：仓库当前仅保留 `docs/` 用于沉淀设计与架构方案；确认视觉方向与细节后，优先围绕 **「窗口外框 + 侧边栏 + Focus 单会话 + 悬浮输入框」** 打磨至高完成度，再接入 Rust ACP 内核。
