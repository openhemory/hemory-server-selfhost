# spec.local.vault.app_ingest (delta)

> Vault 摄入接口认证增强，可选的 session 回调验证

## MODIFIED Requirements

### Requirement: 摄入接口认证
vault 的摄入接口 SHALL 使用 JWT access token 进行用户级认证。

#### Scenario: JWT 认证
- **WHEN** 请求 vault 的 POST /ingest/* 接口
- **THEN** MUST 在 Authorization header 中携带 `Bearer <access_token>`
- **THEN** vault MUST 验证 JWT 签名（使用 router 的 RSA 公钥）
- **THEN** vault MUST 验证 iss、aud、exp
- **THEN** vault MUST 从 sub 字段提取 user_id
- **THEN** vault MUST 从 sid 字段提取 session_id（如存在）

#### Scenario: 未认证请求
- **WHEN** 请求未携带 Authorization header 或 token 无效
- **THEN** vault MUST 返回 401，错误码 `MISSING_TOKEN` 或 `INVALID_TOKEN`

#### Scenario: Token 过期
- **WHEN** access token 已过期
- **THEN** vault MUST 返回 401，错误码 `TOKEN_EXPIRED`
- **THEN** 客户端 MUST 刷新 token 后重试

## ADDED Requirements

### Requirement: 写操作 Session 回调验证
Vault 的写操作端点 SHALL 在配置开启时执行 session 回调验证。

#### Scenario: 音频摄入 session 验证
- **WHEN** 请求 POST `/ingest/audio` 且 `session_validate_enabled=true` 且 JWT 包含 `sid`
- **THEN** vault MUST 在 JWT 本地验证通过后，回调 Router 验证 session 有效性
- **THEN** session 无效时 MUST 返回 401，错误码 `SESSION_REVOKED`

#### Scenario: 转写摄入 session 验证
- **WHEN** 请求 POST `/ingest/transcription` 且 `session_validate_enabled=true` 且 JWT 包含 `sid`
- **THEN** vault MUST 在 JWT 本地验证通过后，回调 Router 验证 session 有效性
- **THEN** session 无效时 MUST 返回 401，错误码 `SESSION_REVOKED`

#### Scenario: Agent 结果摄入 session 验证
- **WHEN** 请求 POST `/ingest/agent-result` 且 `session_validate_enabled=true` 且 JWT 包含 `sid`
- **THEN** vault MUST 在 JWT 本地验证通过后，回调 Router 验证 session 有效性
- **THEN** session 无效时 MUST 返回 401，错误码 `SESSION_REVOKED`

#### Scenario: 读操作不验证 session
- **WHEN** 请求 GET `/ingest/status/*` 或 GET `/health`
- **THEN** vault MUST NOT 执行 session 回调验证
