## ADDED Requirements

### Requirement: MCP 协议端点
Vault SHALL 提供 MCP (Model Context Protocol) 协议端点，支持 SSE transport，挂载在 `/mcp/sse` 路径下。MCP 端点 SHALL 与现有 FastAPI 应用共存，不影响现有 REST API。

#### Scenario: MCP SSE 连接建立
- **WHEN** MCP 客户端向 `/mcp/sse` 发起 GET 请求并携带有效的设备 API Key 或 JWT token
- **THEN** Vault 返回 SSE 连接，客户端收到 `session_id` 和可用 tools 列表

#### Scenario: MCP SSE 连接无认证
- **WHEN** MCP 客户端向 `/mcp/sse` 发起 GET 请求但未携带 Authorization header
- **THEN** Vault 返回 HTTP 401 错误

#### Scenario: MCP SSE 连接 API Key 已撤销
- **WHEN** MCP 客户端携带已撤销的 API Key 发起连接
- **THEN** Vault 返回 HTTP 401 错误，message 为 "Invalid or revoked API key"

### Requirement: MCP 双重认证（设备 API Key + JWT）
MCP 端点 SHALL 支持两种认证方式，通过 `Authorization: Bearer <token>` header 传递：
1. **设备 API Key**（推荐）：`hmk_` 前缀的长期有效 Key，每个 MCP 客户端设备独立
2. **JWT token**（兼容）：复用现有 JWT 认证，作为 fallback

认证逻辑：token 以 `hmk_` 开头时走 API Key 验证，否则走 JWT 验证。

#### Scenario: API Key 认证成功
- **WHEN** MCP 请求携带有效的 `hmk_` 前缀 API Key
- **THEN** Vault 从 `mcp_keys_index.json` 查找 user_id，验证 Key 未被撤销，更新 `last_used_at`

#### Scenario: JWT token 认证成功（兼容）
- **WHEN** MCP 请求携带有效的 JWT token（非 `hmk_` 前缀）
- **THEN** Vault 使用现有 `verify_jwt_token` 逻辑验证 token 并提取 `user_id`

#### Scenario: 跨用户数据隔离
- **WHEN** 用户 A 的 MCP 连接尝试查询用户 B 的数据
- **THEN** Vault 仅返回用户 A 的数据，不暴露其他用户的任何信息

### Requirement: 设备 API Key 管理
Vault SHALL 提供 API Key 管理功能，使用 JSON 文件存储（非数据库），支持创建、列表、撤销、删除操作。

**存储结构**：
- `{user_id}/mcp.json` — 用户级 Key 详情列表
- `mcp_keys_index.json` — 全局 key→user_id 反查索引（vault 根目录）

**Key 格式**：`hmk_` + 64 字符随机 hex（256-bit，由 `secrets.token_hex(32)` 生成）

#### Scenario: 创建 API Key
- **WHEN** 调用 `create_api_key(backend, user_id, device_name)`
- **THEN** 生成 `hmk_` 前缀的随机 Key，写入用户 `mcp.json` 和全局 `mcp_keys_index.json`
- **AND** 返回完整 Key 记录（id、device_name、created_at）

#### Scenario: 验证 API Key
- **WHEN** 调用 `verify_api_key(backend, key)`
- **THEN** 从全局索引查找 user_id，验证 Key 存在且未被撤销，更新 `last_used_at`，返回 user_id
- **WHEN** Key 不存在或已撤销
- **THEN** 返回 None

#### Scenario: 列表 API Key（脱敏）
- **WHEN** 调用 `list_api_keys(backend, user_id)`
- **THEN** 返回用户所有 Key，原始 Key 替换为脱敏版本（`hmk_a1b2...ef01`）

#### Scenario: 撤销 API Key
- **WHEN** 调用 `revoke_api_key(backend, user_id, key_prefix)`
- **THEN** 将 Key 标记为 `revoked: true`，从全局索引中移除

### Requirement: API Key 管理 REST 端点
Vault SHALL 提供 `/mcp/keys` REST API 供 iOS App 管理设备 Key。所有端点需 JWT 认证（用户必须通过 iOS App 登录）。

**注意**：`/mcp/keys` router 必须在 `/mcp` SSE mount 之前注册，否则会被 SSE app 拦截。

#### Scenario: 创建设备 Key
- **WHEN** `POST /mcp/keys` 携带 `{"device_name": "Claude Desktop"}` 和有效 JWT
- **THEN** 返回 `{"id": "hmk_...", "device_name": "Claude Desktop", "created_at": "..."}`
- **AND** 完整 Key 仅在此响应中返回一次

#### Scenario: 创建 Key 缺少设备名
- **WHEN** `POST /mcp/keys` 未提供 `device_name` 或为空
- **THEN** 返回 HTTP 422，`{"error": "device_name is required"}`

#### Scenario: 列出设备 Key
- **WHEN** `GET /mcp/keys` 携带有效 JWT
- **THEN** 返回 `{"keys": [...]}` 列表，每个 Key 包含 `id_masked`、`device_name`、`created_at`、`last_used_at`、`revoked`

#### Scenario: 撤销设备 Key
- **WHEN** `DELETE /mcp/keys/{key_prefix}` 携带有效 JWT
- **THEN** 撤销匹配前缀的 Key，返回 `{"status": "revoked"}`

#### Scenario: 撤销不存在的 Key
- **WHEN** `DELETE /mcp/keys/{key_prefix}` 指定不存在的前缀
- **THEN** 返回 HTTP 404，`{"error": "Key not found"}`

### Requirement: list_conversations Tool
Vault SHALL 提供 `list_conversations` MCP tool，列出当前用户的对话记录。支持按时间范围过滤和分页。

#### Scenario: 列出最近对话
- **WHEN** 客户端调用 `list_conversations` 不带参数
- **THEN** 返回最近 20 条对话，包含 `conv_id`、`title`、`recorded_at`、`duration_ms` 字段

#### Scenario: 按时间范围过滤
- **WHEN** 客户端调用 `list_conversations` 并指定 `start_date="2025-01-01"` 和 `end_date="2025-01-31"`
- **THEN** 仅返回 2025 年 1 月内的对话记录

#### Scenario: 分页查询
- **WHEN** 客户端调用 `list_conversations` 并指定 `limit=10` 和 `offset=10`
- **THEN** 返回第 11-20 条对话，响应包含 `total` 总数用于分页

#### Scenario: 用户无对话记录
- **WHEN** 用户没有任何对话记录
- **THEN** 返回空列表 `{"items": [], "total": 0}`

### Requirement: get_conversation Tool
Vault SHALL 提供 `get_conversation` MCP tool，获取指定对话的完整详情，包括元数据、说话人信息、摘要和转写内容。

#### Scenario: 获取对话详情
- **WHEN** 客户端调用 `get_conversation` 并指定有效的 `conv_id`
- **THEN** 返回对话详情，包含 `meta`（元数据）、`speakers`（说话人列表）、`summary`（摘要）、`srt_content`（SRT 转写文本）

#### Scenario: 对话不存在
- **WHEN** 客户端调用 `get_conversation` 并指定不存在的 `conv_id`
- **THEN** 返回错误信息 "Conversation not found"

#### Scenario: 对话无摘要
- **WHEN** 对话尚未生成摘要（summary.md 不存在）
- **THEN** 返回对话详情，`summary` 字段为 null

### Requirement: get_timeline Tool
Vault SHALL 提供 `get_timeline` MCP tool，获取指定日期的时间线数据。

#### Scenario: 获取某日时间线
- **WHEN** 客户端调用 `get_timeline` 并指定 `date="2025-02-20"`
- **THEN** 返回该日的时间线数据，包含 `segments` 列表（每个 segment 含 `base_name`、`duration_ms`、`speakers`）

#### Scenario: 无数据日期
- **WHEN** 客户端调用 `get_timeline` 并指定没有数据的日期
- **THEN** 返回空时间线 `{"date": "2025-02-20", "version": 0, "segments": []}`

#### Scenario: 日期格式错误
- **WHEN** 客户端调用 `get_timeline` 并指定格式错误的日期（如 "20250220"）
- **THEN** 返回错误信息 "Invalid date format, expected YYYY-MM-DD"

### Requirement: search_utterances Tool
Vault SHALL 提供 `search_utterances` MCP tool，基于 FTS5 全文搜索用户的对话内容。支持关键词、时间范围、说话人过滤。

#### Scenario: 关键词搜索
- **WHEN** 客户端调用 `search_utterances` 并指定 `keyword="项目进度"`
- **THEN** 返回包含该关键词的 utterance 列表，每条包含 `conv_id`、`text`、`speaker_label`、`recorded_at`

#### Scenario: 组合过滤搜索
- **WHEN** 客户端调用 `search_utterances` 并指定 `keyword="会议"`、`start_date="2025-02-01"`、`speaker="张三"`
- **THEN** 仅返回 2025 年 2 月以来、由张三说出的、包含"会议"的 utterance

#### Scenario: 搜索无结果
- **WHEN** 搜索关键词在用户数据中无匹配
- **THEN** 返回空结果 `{"items": [], "total": 0}`

#### Scenario: 搜索结果带上下文
- **WHEN** 客户端调用 `search_utterances` 并指定 `context_window=2`
- **THEN** 每条搜索结果额外包含前后各 2 条 utterance 作为上下文

### Requirement: MCP 依赖管理
Vault SHALL 在 `pyproject.toml` 中新增 `mcp>=1.8.0` 依赖。MCP 模块 SHALL 位于 `vault/src/hemory_vault/mcp/` 目录下。

#### Scenario: 依赖安装
- **WHEN** 执行 `pip install -e .` 安装 Vault
- **THEN** `mcp` 包及其依赖被正确安装

#### Scenario: MCP 模块结构
- **WHEN** 查看 Vault 源码目录
- **THEN** 存在以下文件：
  - `hemory_vault/mcp/__init__.py`
  - `hemory_vault/mcp/auth.py`（双重认证：API Key + JWT）
  - `hemory_vault/mcp/keys.py`（API Key 管理：创建/验证/撤销/删除）
  - `hemory_vault/mcp/tools.py`（4 个 MCP tool 实现）
  - `hemory_vault/mcp/server.py`（SSE transport 服务端）
  - `hemory_vault/mcp/api.py`（Key 管理 REST 端点）
