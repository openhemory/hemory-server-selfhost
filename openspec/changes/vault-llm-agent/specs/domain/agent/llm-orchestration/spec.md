# spec.domain.agent.llm-orchestration

> 跨端 LLM 编排 — Orchestrator LLM 步骤类型定义、Vault 侧 LLM 步骤执行、pi-bridge 集成

## Actors

| 端 | 职责 |
|----|------|
| **vault** | Orchestrator DAG 引擎调度 LLM 步骤，通过 pi-bridge 执行 |
| **worker** | 可选：Worker 侧 LLM 调用代理到 Vault pi-bridge |

## ADDED Requirements

### Requirement: LLM 步骤类型注册
Orchestrator SHALL 注册 LLM 相关的步骤类型，支持在 DAG 中编排 LLM 任务。

#### Scenario: 通用 LLM 处理步骤
- **WHEN** DAG 模板中包含 `llm_process` 类型步骤
- **THEN** Orchestrator MUST 识别该步骤，配置为 `execution: "vault"`、`provider: "hemory_llm"`、`min_profile: "cpu-only"`

#### Scenario: 内容增强步骤
- **WHEN** DAG 模板中包含 `content_enrichment` 类型步骤
- **THEN** Orchestrator MUST 识别该步骤，配置为 `execution: "vault"`、`provider: "hemory_llm"`

#### Scenario: 图片生成步骤
- **WHEN** DAG 模板中包含 `image_generation` 类型步骤
- **THEN** Orchestrator MUST 识别该步骤，配置为 `execution: "vault"`、`provider: "hemory_image"`

#### Scenario: 现有 conversation_segmentation 步骤
- **WHEN** DAG 模板中包含 `conversation_segmentation` 类型步骤（已注册）
- **THEN** Orchestrator MUST 将其执行方式更新为通过 pi-bridge 调用 LLM

### Requirement: Vault 侧 LLM 步骤执行
Orchestrator SHALL 支持在 Vault 侧直接执行 LLM 步骤，无需外部 Worker。

#### Scenario: Vault 侧步骤调度
- **WHEN** 一个标记为 `execution: "vault"` 的步骤变为就绪状态
- **THEN** Orchestrator MUST 直接在 Vault 进程内通过 PiBridgeClient 执行该步骤，MUST NOT 等待 Worker lease

#### Scenario: 步骤参数传递
- **WHEN** Vault 侧执行 LLM 步骤
- **THEN** MUST 从步骤的 `params` 中读取 `prompt_id`、`provider`、`model`、`input_artifact_uri` 等参数，构造 LLM 请求

#### Scenario: 步骤完成回调
- **WHEN** Vault 侧 LLM 步骤执行成功
- **THEN** MUST 调用 `engine.on_step_complete(step_id)` 触发 DAG 下游步骤

#### Scenario: 步骤失败处理
- **WHEN** Vault 侧 LLM 步骤执行失败
- **THEN** MUST 遵循步骤的 `max_retries` 配置进行重试，重试耗尽后调用 `engine.on_step_fail(step_id)`

#### Scenario: 并发控制
- **WHEN** 多个 LLM 步骤同时就绪
- **THEN** MUST 遵循 `hemory_llm` provider 的 circuit breaker 并发限制（`llm_max_concurrent`）

### Requirement: LLM 步骤与 prompt 文件关联
LLM 步骤 SHALL 通过 `prompt_id` 参数关联外置的 prompt 模板文件。

#### Scenario: 步骤使用外置 prompt
- **WHEN** LLM 步骤的 params 中包含 `prompt_id: "segmentation"`
- **THEN** MUST 将该 prompt_id 传递给 PiBridgeClient，由 pi-bridge 从 `prompts/segmentation.md` 加载 system prompt

#### Scenario: 步骤使用内联 prompt
- **WHEN** LLM 步骤的 params 中包含 `system_prompt` 字段
- **THEN** MUST 使用内联 prompt（优先于 prompt_id）

### Requirement: Worker 侧 LLM 代理
Worker SHALL 可选通过 Vault 的 pi-bridge 代理 LLM 调用。

#### Scenario: Worker 代理 LLM 调用
- **WHEN** Worker 需要调用 LLM（如 conversation_segmentation 步骤由 Worker 执行）
- **THEN** Worker MUST 通过 Vault 暴露的 LLM 代理端点调用，MUST NOT 自行维护 LLM provider 配置

#### Scenario: Worker 无 LLM 依赖
- **WHEN** Worker 部署
- **THEN** Worker MUST NOT 依赖 openai SDK 或其他 LLM SDK，LLM 调用统一通过 HTTP 代理
