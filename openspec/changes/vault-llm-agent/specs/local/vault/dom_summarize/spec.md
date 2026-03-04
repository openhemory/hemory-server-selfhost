# spec.local.vault.dom_summarize (delta)

> LLM 调用从 OpenAI SDK 迁移到 PiBridgeClient，prompt 从代码常量迁移到外置文件

## MODIFIED Requirements

### Requirement: LLM 调用配置
vault SHALL 支持可配置的 LLM 调用方式。

#### Scenario: 通过 pi-bridge 调用 LLM
- **WHEN** `pi_bridge_url` 已配置（非空）
- **THEN** MUST 通过 PiBridgeClient 发起 LLM 调用，使用 `prompt_id` 引用外置 prompt 文件，MUST NOT 直接使用 openai SDK

#### Scenario: Legacy 模式回退
- **WHEN** `pi_bridge_url` 为空或 pi-bridge 不可用
- **THEN** MUST 回退到现有的 OpenAI SDK 直调模式（使用 `llm_provider`、`llm_api_key`、`llm_base_url` 配置）

#### Scenario: 摘要 prompt 外置
- **WHEN** 通过 pi-bridge 调用摘要生成
- **THEN** MUST 使用 `prompt_id: "summarize"` 引用 `prompts/summarize.md` 文件作为 system prompt，MUST NOT 使用代码中的硬编码 prompt 常量

#### Scenario: 上下文 prompt 外置
- **WHEN** 通过 pi-bridge 调用上下文生成
- **THEN** MUST 使用 `prompt_id: "context"` 引用 `prompts/context.md` 文件作为 system prompt

#### Scenario: OpenRouter API
- **WHEN** 配置文件中指定 `llm_provider: openrouter` 和 `llm_api_key`
- **THEN** MUST 通过 OpenRouter API 调用 LLM

#### Scenario: 自定义 API 端点
- **WHEN** 配置文件中指定 `llm_base_url` 和 `llm_model`
- **THEN** MUST 使用指定的 API 端点和模型

#### Scenario: LLM 不可用
- **WHEN** LLM API 调用失败（无论通过 pi-bridge 还是 legacy 模式）
- **THEN** vault MUST 记录错误日志，标记该会话摘要为待生成，支持后续重试；MUST NOT 影响其他功能

#### Scenario: 禁用摘要生成
- **WHEN** 配置文件中指定 `summarize_enabled: false`
- **THEN** vault MUST 跳过摘要和上下文生成步骤
