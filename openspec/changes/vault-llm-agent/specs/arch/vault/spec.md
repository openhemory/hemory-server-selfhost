# spec.arch.vault (delta)

> 技术栈新增 pi-bridge 内嵌微服务依赖，llm/ 子域加入 DDD 划分

## MODIFIED Requirements

### Requirement: 技术栈约束
Vault SHALL 使用以下技术栈：
- 语言：Python 3.11+
- Web 框架：FastAPI 0.104+
- ASGI 服务器：Uvicorn
- 数据验证：Pydantic 2.x
- 配置管理：pydantic-settings
- 数据库：SQLite 3.35+ (FTS5 支持)
- LLM 调用：pi-bridge 内嵌微服务（@mariozechner/pi-ai，Node.js HTTP server）
- LLM 调用（Legacy）：OpenAI SDK（兼容 OpenRouter），pi-bridge 不可用时回退
- 项目构建：hatchling

#### Scenario: Python 版本检查
- **WHEN** 编写新的 vault 代码
- **THEN** MUST 使用 Python 3.11+ 语法特性

#### Scenario: 异步优先
- **WHEN** 定义 API 端点或 I/O 操作
- **THEN** MUST 使用 async def，MUST NOT 使用同步函数（除非操作本身是同步的，如 SQLite）

#### Scenario: 项目结构
- **WHEN** 组织 vault 代码
- **THEN** MUST 使用 src layout：`src/hemory_vault/`

#### Scenario: pi-bridge 依赖
- **WHEN** vault 部署包构建
- **THEN** MUST 包含 `pi-bridge/` 目录（Node.js HTTP server），Docker 模式下作为独立 service，本地模式下作为子进程

### Requirement: DDD 子域划分约束
Vault SHALL 按 DDD 子域组织代码：
```
src/hemory_vault/
├── config.py
├── cli.py
├── shared/
├── ingest/
├── core_data/
├── voiceprint/
├── summarize/
├── orchestrator/
├── llm/                         # 新增：LLM 客户端子域
│   ├── client.py                # PiBridgeClient — HTTP 客户端
│   ├── models.py                # LLMResponse, AgentResult 数据模型
│   └── process.py               # PiBridgeProcess — 子进程管理
├── timeline/
├── mcp/
├── admin/
├── scheduler/
└── user_config/
```

#### Scenario: 子域职责
- **WHEN** 新增功能
- **THEN** MUST 先确定归属子域：
  - **llm**: PiBridgeClient、LLM 调用路由、pi-bridge 进程管理
  - **summarize**: LLM 摘要生成、上下文生成（通过 llm 子域调用）
  - 其他子域职责不变

#### Scenario: 子域依赖
- **WHEN** 编写代码
- **THEN** MUST 遵循依赖方向：`ingest → core_data/voiceprint/summarize → llm → shared`，llm 子域 MUST NOT 依赖业务子域

### Requirement: LLM 集成约束
Vault SHALL 通过 pi-bridge 统一所有 LLM 调用。

#### Scenario: LLM 调用统一入口
- **WHEN** vault 代码需要调用 LLM
- **THEN** MUST 通过 `hemory_vault.llm.client.PiBridgeClient` 调用，MUST NOT 在其他子域中直接 import openai 或其他 LLM SDK

#### Scenario: pi-bridge 不可用时回退
- **WHEN** pi-bridge 不可达且配置了 legacy LLM 配置（`llm_provider`、`llm_api_key`）
- **THEN** MUST 回退到 OpenAI SDK 直调模式，行为与迁移前一致

#### Scenario: LLM 失败处理
- **WHEN** LLM API 调用失败（无论通过 pi-bridge 还是 legacy）
- **THEN** MUST 记录错误日志，MUST NOT 影响数据摄入和索引
