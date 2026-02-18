## Why

用户使用多种 AI 工作流工具（Cursor、Windsurf、Claude Desktop 等），这些工具需要访问历史沟通上下文才能提供有价值的协助。目前各工具只能访问碎片化数据，缺乏统一的事实来源（Single Source of Truth）。

Hemory 系统需要一个专门的数据服务——**vault**——集中管理用户的所有核心数据（转写记录、声纹档案、摘要、AI 对话产出、笔记、文档等），为未来的 MCP 对外服务和其他数据消费方提供统一的数据基础。

vault 的引入同时厘清了各端点的职责边界：
- **Router** 回归纯代理角色：身份验证、API 代理、vault 寻址、Worker 分配
- **Worker** 回归纯计算角色：被动执行转写任务，不管理任何用户数据
- **vault** 成为用户数据的唯一归属地：所有与用户数据相关的能力（声纹管理与检索、摘要生成、上下文维护）全部归入 vault

## What Changes

- **新增 vault 端点**：独立的数据服务，负责用户核心数据的全生命周期管理
- vault 承担声纹档案管理与检索（从 Worker 移入）
- vault 承担摘要生成（从 Router 移入，vault 自行调用 LLM）
- vault 承担会话上下文（hemory.md）的生成与维护
- **Router 职责收窄**：仅做身份验证、API 代理、vault 服务器寻址、Worker 任务分配
- **Worker 职责收窄**：仅做被动的音频处理（转码→转写→SRT 输出），不管理声纹、不生成摘要
- 项目新增 `vault/` 顶层目录，与 `router/`、`worker/` 平级

## Capabilities

### New Capabilities（vault 端点）
- `dom_core-data`: 用户核心数据领域模型，管理会话、转写、声纹、摘要等数据
- `dom_voiceprint`: 声纹档案管理与识别（从 Worker 移入 vault）
- `dom_summarize`: 摘要生成，vault 自行调用 LLM 生成会话摘要和上下文
- `inf_storage`: vault 存储基础设施，Storage Backend 抽象层 + 多用户隔离（user_id hash）+ 功能域目录 + 每用户独立 index.db 索引
- `app_ingest`: 数据摄入编排，接收 Worker 的转写结果并触发后续处理（声纹→摘要→上下文）

### Modified Capabilities
<!-- 此 change 聚焦 vault 新建，Router/Worker 的职责收窄将在后续 change 中处理 -->

## Impact

- **架构**: 新增 vault 端点，系统从 4 端点扩展为 5 端点；各端点职责重新划分
- **Worker**: 大幅简化——只做转码+转写+SRT 输出，声纹识别移至 vault
- **Router**: 大幅简化——移除摘要生成等数据处理逻辑，回归纯代理
- **数据流变更**: Worker 产出 SRT → 推送 vault → vault 自行完成声纹匹配、摘要生成、上下文维护
- **依赖**: vault 需引入 WeSpeaker（声纹）、LLM SDK（摘要）
- **部署**: 私有模式下 vault 作为独立进程运行
- **spec 体系**: 需新增 `spec.arch.vault`；Worker 的 `dom_voiceprint` 和 Router 的 `agent.summary` 将在后续 change 中标记迁移
- **后续 change**: MCP Server 和 MCP Resources/Tools 将在独立 change 中规划
