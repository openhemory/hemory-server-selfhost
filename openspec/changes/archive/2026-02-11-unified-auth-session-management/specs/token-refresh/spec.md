# spec.domain.auth.token-refresh (delta)

> 刷新后的新 access token 保持相同的 `sid`，更新 `vault_url`（如有变更），响应新增 `vault_endpoint`

## MODIFIED Requirements

### Requirement: 新 Token 签发
Router SHALL 在 refresh token 验证通过后签发新的 access token 和 refresh token。

#### Scenario: 刷新成功
- **WHEN** refresh token 验证通过
- **THEN** router MUST 签发新的 JWT access token（15 分钟有效期）
- **THEN** router MUST 签发新的 opaque refresh token（30 天有效期）
- **THEN** router MUST 返回 access_token、refresh_token、token_type、expires_in、vault_endpoint

#### Scenario: 新 access token 内容
- **WHEN** 签发新 access token
- **THEN** token MUST 包含与原 token 相同的 user_id（sub）
- **THEN** token MUST 包含与原 session 相同的 sid（session_id）
- **THEN** token MUST 包含当前 Router 配置的 vault_url（可能与旧 token 不同）
- **THEN** token MUST 有新的 jti（唯一标识符）
- **THEN** token MUST 有新的 iat 和 exp
