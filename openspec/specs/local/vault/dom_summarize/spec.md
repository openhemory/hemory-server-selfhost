# spec.local.vault.dom_summarize

> 摘要生成，vault 自行调用 LLM 生成会话摘要和上下文（从 Router 移入 vault）

## Purpose

管理 LLM 驱动的会话摘要和上下文自动生成，支持多种 LLM 提供商配置和摘要重新生成。

## Requirements

### Requirement: 会话摘要自动生成
vault SHALL 在新会话数据摄入并完成声纹匹配后，自动调用 LLM 生成摘要。

#### Scenario: 摘要生成触发
- **WHEN** 新会话的声纹匹配完成（或声纹匹配被禁用/跳过）
- **THEN** vault MUST 异步触发摘要生成

#### Scenario: 摘要生成输入
- **WHEN** 执行摘要生成
- **THEN** MUST 将以下内容作为 LLM 输入：conv.srt（说话人替换为真实姓名）、全局 hemory.md、会话 meta.json

#### Scenario: 摘要写入
- **WHEN** LLM 返回摘要结果
- **THEN** MUST 写入 `conv_xxx/summary.md`，格式为 Markdown

#### Scenario: 摘要内容要求
- **WHEN** 生成摘要
- **THEN** 摘要 MUST 包含：会话主题、关键讨论点、决策事项、待办事项（如有），总长度不超过 500 字

### Requirement: 会话上下文自动生成
vault SHALL 在摘要生成完成后，自动生成会话级 hemory.md。

#### Scenario: 上下文生成触发
- **WHEN** 摘要生成完成
- **THEN** vault MUST 异步触发会话上下文生成

#### Scenario: 上下文生成内容
- **WHEN** 执行上下文生成
- **THEN** MUST 生成 hemory.md 包含：说话人识别结果（spk_NN = 姓名）、本次会议主题、关键术语、与其他会话的关联（如有）

#### Scenario: 上下文写入
- **WHEN** 上下文生成完成
- **THEN** MUST 写入 `conv_xxx/hemory.md`

### Requirement: LLM 调用配置
vault SHALL 支持可配置的 LLM 调用方式。

#### Scenario: OpenRouter API
- **WHEN** 配置文件中指定 `llm_provider: openrouter` 和 `llm_api_key`
- **THEN** MUST 通过 OpenRouter API 调用 LLM

#### Scenario: 自定义 API 端点
- **WHEN** 配置文件中指定 `llm_base_url` 和 `llm_model`
- **THEN** MUST 使用指定的 API 端点和模型

#### Scenario: LLM 不可用
- **WHEN** LLM API 调用失败
- **THEN** vault MUST 记录错误日志，标记该会话摘要为待生成，支持后续重试；MUST NOT 影响其他功能

#### Scenario: 禁用摘要生成
- **WHEN** 配置文件中指定 `summarize_enabled: false`
- **THEN** vault MUST 跳过摘要和上下文生成步骤

### Requirement: 摘要重新生成
vault SHALL 支持对已有会话重新生成摘要。

#### Scenario: 手动触发重新生成
- **WHEN** 通过 API 或命令行请求重新生成指定 conv_id 的摘要
- **THEN** MUST 重新调用 LLM 生成摘要，覆盖已有 summary.md

#### Scenario: 声纹更新后重新生成
- **WHEN** 用户为某说话人设置姓名后，该说话人参与的历史会话
- **THEN** 可选择批量重新生成受影响会话的摘要（使用更新后的姓名）
