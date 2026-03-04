# spec.local.vault.inf_pi-bridge

> pi-bridge 内嵌微服务 — 基于 @mariozechner/pi-ai 的 Node.js HTTP server，提供统一的多 Provider LLM API、配置热重载、prompt 文件管理

## ADDED Requirements

### Requirement: pi-bridge HTTP 服务
pi-bridge SHALL 提供 HTTP API 作为 Vault 所有 LLM/Agent 调用的统一入口。

#### Scenario: 服务启动
- **WHEN** pi-bridge 进程启动
- **THEN** MUST 在配置端口（默认 3100）上监听 HTTP 请求，加载 providers.json 配置

#### Scenario: 健康检查
- **WHEN** 收到 `GET /health` 请求
- **THEN** MUST 返回 200 响应，包含 `{"status": "ok", "providers": [...]}`，列出已加载的 provider 名称

#### Scenario: 服务关闭
- **WHEN** 收到 SIGTERM 信号
- **THEN** MUST 完成正在处理的请求后优雅关闭，超时 10 秒后强制退出

### Requirement: 多 Provider LLM 完成
pi-bridge SHALL 通过 pi-ai 的 `getModel()` + `complete()` 支持 20+ LLM provider 的统一调用。

#### Scenario: 单轮完成
- **WHEN** 收到 `POST /v1/complete` 请求，包含 `provider`、`model`、`messages`、`system_prompt`
- **THEN** MUST 通过 pi-ai 调用指定 provider 和 model，返回 `{"content": "...", "model": "...", "provider": "...", "usage": {...}}`

#### Scenario: 流式完成
- **WHEN** 收到 `POST /v1/stream` 请求
- **THEN** MUST 通过 pi-ai 的 `stream()` 返回 SSE 格式的流式响应，每个事件包含 `data: {"delta": "...", "type": "text_delta"}`

#### Scenario: Provider 未配置
- **WHEN** 请求中指定的 provider 未在 providers.json 中配置
- **THEN** MUST 返回 422 响应，包含错误消息说明可用的 provider 列表

#### Scenario: API key 缺失
- **WHEN** 指定的 provider 需要 API key 但对应环境变量未设置
- **THEN** MUST 返回 500 响应，错误消息中说明需要设置的环境变量名（MUST NOT 泄露 key 值）

#### Scenario: LLM 调用失败
- **WHEN** pi-ai 调用 provider API 失败（网络错误、429、5xx 等）
- **THEN** MUST 返回对应的 HTTP 错误码，响应体包含 `{"error": "...", "provider": "...", "retryable": true/false}`

#### Scenario: Fallback 链
- **WHEN** 请求未指定 provider 且 routing.default provider 调用失败
- **THEN** MUST 按 routing.fallback_chain 顺序尝试下一个 provider，直到成功或全部失败

#### Scenario: stopReason 透传
- **WHEN** pi-ai 的 `complete()` 返回响应
- **THEN** MUST 将 pi-ai 的 `stopReason` 透传为 `finish_reason`（`end_turn` 映射为 `stop`），MUST NOT 硬编码为 `"stop"`

#### Scenario: 空内容 + 异常 stopReason 触发 Fallback
- **WHEN** pi-ai 返回空 content 且 stopReason 不是 `stop` 或 `end_turn`（如安全过滤）
- **THEN** MUST 将该 provider 视为失败，记录 ERROR 日志，继续 fallback 链下一个 provider

#### Scenario: baseUrl 路径要求
- **WHEN** provider 配置了 `base_url` 或 `base_url_env` 指向 OpenAI 兼容代理
- **THEN** baseUrl 值 MUST 包含完整的 API 路径前缀（如 `https://example.com/v1`），因为 pi-ai 会在 baseUrl 后直接拼接 `/chat/completions`

#### Scenario: OpenAI 兼容代理 API 类型
- **WHEN** provider 使用第三方 OpenAI 兼容代理（非官方 Google/OpenRouter 端点）
- **THEN** MUST 使用 `"api": "openai-completions"` 而非 `"openai-responses"`

### Requirement: Model Tier 路由
pi-bridge SHALL 支持通过 `model_tier` 字段将逻辑模型层级映射到各 provider 的具体模型。

#### Scenario: model_tier 配置
- **WHEN** providers.json 的 `routing.model_tiers` 中定义了层级（如 `cheap_1m`、`sota_1m`）
- **THEN** 每个层级 MUST 包含各 provider 对应的具体模型 ID，格式为 `{ "google": "gemini-3-flash-preview", "openrouter": "google/gemini-3-flash-preview" }`

#### Scenario: model_tier 请求解析
- **WHEN** 请求体中包含 `model_tier` 字段（如 `"cheap_1m"`）
- **THEN** MUST 根据当前 provider 从 `routing.model_tiers[tier][provider]` 解析出具体模型 ID
- **THEN** 解析优先级 MUST 为：`body.model` > `body.model_tier` 解析结果 > provider 的 `default_model`

#### Scenario: model_tier 与 fallback 链协同
- **WHEN** 请求指定了 `model_tier` 且 fallback 到其他 provider
- **THEN** MUST 为每个 fallback provider 重新解析 model_tier 对应的模型（不同 provider 可能使用不同模型 ID）

#### Scenario: model_tier 未找到
- **WHEN** 请求的 `model_tier` 在配置中不存在
- **THEN** MUST 回退到 provider 的 `default_model`

### Requirement: HTTP 代理支持
pi-bridge SHALL 支持通过 HTTP 代理访问外部 LLM API。

#### Scenario: 代理配置
- **WHEN** 环境变量 `HTTP_PROXY` 或 `HTTPS_PROXY` 已设置
- **THEN** pi-ai 的 undici `EnvHttpProxyAgent` MUST 自动使用该代理转发所有出站请求

#### Scenario: Docker 代理传递
- **WHEN** 通过 Docker Compose 部署
- **THEN** docker-compose.yml MUST 将 `HTTP_PROXY`、`HTTPS_PROXY`、`NO_PROXY` 环境变量传递给 pi-bridge 容器

### Requirement: Agent 工具调用循环
pi-bridge SHALL 支持 Agent loop（LLM → 工具调用 → 执行 → 返回 → 迭代）。

#### Scenario: Agent 执行
- **WHEN** 收到 `POST /v1/agent/run` 请求，包含 `system_prompt`、`input`、`tools`、`max_iterations`
- **THEN** MUST 执行 agent loop：调用 LLM → 检查 tool_calls → 执行工具 → 将结果追加到消息 → 再次调用 LLM → 直到无 tool_calls 或达到 max_iterations

#### Scenario: Agent 内置工具 — read_file
- **WHEN** LLM 在 agent loop 中调用 `read_file` 工具
- **THEN** MUST 从 `vault_data_path` 下读取指定路径的文件内容并返回给 LLM，路径 MUST 限制在 vault_data_path 内（防止路径遍历）

#### Scenario: Agent 内置工具 — write_file
- **WHEN** LLM 在 agent loop 中调用 `write_file` 工具
- **THEN** MUST 将内容写入 `vault_data_path` 下指定路径，路径 MUST 限制在 vault_data_path 内

#### Scenario: Agent 最大迭代限制
- **WHEN** agent loop 达到 max_iterations（默认 10）
- **THEN** MUST 停止循环，返回 `{"status": "max_iterations", "output": "...", "steps": [...]}`

#### Scenario: Agent 正常完成
- **WHEN** LLM 返回文本响应而非工具调用
- **THEN** MUST 返回 `{"status": "completed", "output": "...", "steps": [...], "total_usage": {...}}`

### Requirement: 图片生成
pi-bridge SHALL 支持通过配置的图片 provider 生成图片。

#### Scenario: 图片生成请求
- **WHEN** 收到 `POST /v1/image/generate` 请求，包含 `prompt`、`width`、`height`
- **THEN** MUST 调用 routing.image 配置的 provider，返回 `{"image_base64": "...", "mime_type": "image/png"}`

#### Scenario: 图片 provider 未配置
- **WHEN** routing.image 未配置或对应 provider 不可用
- **THEN** MUST 返回 422 响应，说明图片生成未配置

### Requirement: 模型列表查询
pi-bridge SHALL 提供可用模型的查询接口。

#### Scenario: 列出所有模型
- **WHEN** 收到 `GET /v1/models` 请求
- **THEN** MUST 返回所有已配置 provider 及其支持的模型列表 `{"providers": [{"name": "...", "models": [...]}]}`

### Requirement: Provider 配置管理
pi-bridge SHALL 从外置的 providers.json 文件加载 LLM provider 配置。

#### Scenario: 配置加载
- **WHEN** pi-bridge 启动
- **THEN** MUST 从 `PI_BRIDGE_CONFIG_DIR/providers.json` 加载配置，包含 providers 定义和 routing 规则

#### Scenario: 配置热重载 — 文件监听
- **WHEN** providers.json 文件内容变更
- **THEN** MUST 在 5 秒内自动重新加载配置，新请求使用新配置，正在处理的请求不受影响

#### Scenario: 配置热重载 — 手动触发
- **WHEN** 收到 `POST /v1/config/reload` 请求
- **THEN** MUST 立即重新加载 providers.json 和所有 prompt 文件，返回 `{"ok": true, "providers_loaded": [...]}`

#### Scenario: 配置文件缺失
- **WHEN** providers.json 不存在
- **THEN** MUST 使用内置默认配置启动（仅支持通过环境变量配置的 provider），日志记录 WARNING

#### Scenario: API key 通过环境变量注入
- **WHEN** providers.json 中 provider 配置了 `api_key_env` 字段
- **THEN** MUST 从对应环境变量读取 API key 值，MUST NOT 在配置文件、日志、响应中暴露 key 值

### Requirement: Prompt 文件管理
pi-bridge SHALL 支持从文件系统加载 prompt 模板。

#### Scenario: Prompt 文件加载
- **WHEN** 请求中包含 `prompt_id` 字段（如 `"summarize"`）
- **THEN** MUST 从 `PI_BRIDGE_CONFIG_DIR/prompts/{prompt_id}.md` 读取文件内容作为 system_prompt

#### Scenario: Prompt 优先级
- **WHEN** 请求中同时包含 `system_prompt` 和 `prompt_id`
- **THEN** MUST 优先使用 `system_prompt`（直接传入的内容优先于文件）

#### Scenario: Prompt 文件不存在
- **WHEN** 请求的 `prompt_id` 对应的文件不存在
- **THEN** MUST 返回 422 响应，说明 prompt 文件未找到

#### Scenario: Prompt 文件热更新
- **WHEN** prompts/ 目录下的文件被修改
- **THEN** 下次请求该 prompt_id 时 MUST 读取最新内容（每次请求从磁盘读取，不缓存）

### Requirement: 部署方式
pi-bridge SHALL 支持 Docker 容器和本地进程两种部署方式。

#### Scenario: Docker 部署
- **WHEN** 通过 Docker Compose 部署
- **THEN** MUST 作为独立 service 运行，通过环境变量 `PI_BRIDGE_CONFIG_DIR` 和 `PI_BRIDGE_PORT` 配置

#### Scenario: 独立二进制 / npx
- **WHEN** 本地开发环境
- **THEN** MUST 支持通过 `node server.mjs` 或 `npx` 直接启动

#### Scenario: Node.js 版本要求
- **WHEN** 启动 pi-bridge
- **THEN** MUST 要求 Node.js >= 20.0.0，版本不满足时打印明确错误信息并退出
