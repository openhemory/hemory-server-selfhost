# spec.domain.auth.apple-id-login (delta)

> 登录响应新增 `bound` 布尔字段，vault_endpoint 改为根据用户绑定关系返回

## MODIFIED Requirements

### Requirement: Token 签发
Router SHALL 在验证 Apple identity token 成功后签发 access token 和 refresh token。

#### Scenario: 登录成功签发 Token
- **WHEN** Apple identity token 验证通过且用户身份映射完成
- **THEN** router MUST 签发 JWT access token（RS256，15 分钟有效期）
- **THEN** router MUST 签发 opaque refresh token（hrt_ 前缀 + 64 位随机字符，30 天有效期）
- **THEN** router MUST 将 refresh token 的 SHA-256 hash 存入 Redis
- **THEN** router MUST 返回 access_token、refresh_token、token_type、expires_in、user_id、vault_endpoint、bound

#### Scenario: JWT access token 内容
- **WHEN** 签发 JWT access token
- **THEN** token MUST 包含 sub（user_id）、iss（hemory-router）、aud（hemory）、iat、exp、jti
- **THEN** token MUST 包含 sid（session_id，当前登录 session 的 UUID）
- **THEN** token MUST 包含 vault_url（用户绑定的 Vault 首选 endpoint URL，未绑定时为 default_vault_url）
- **THEN** token MUST 使用 RS256 算法签名
- **THEN** exp MUST 为 iat + 900 秒（15 分钟）

### Requirement: 登录请求模型
Router SHALL 使用 Pydantic 定义登录请求和响应模型。

#### Scenario: 请求体验证
- **WHEN** 客户端发送 POST /api/v1/auth/apple-login
- **THEN** 请求体 MUST 包含 `identity_token`（string，必填）
- **THEN** 请求体 MAY 包含 `display_name`（string，可选）和 `email`（string，可选）

#### Scenario: 响应体格式
- **WHEN** 登录成功
- **THEN** 响应 MUST 返回 200，包含 `access_token`、`refresh_token`、`token_type`（"Bearer"）、`expires_in`（900）、`user_id`、`vault_endpoint`、`bound`
- **THEN** `vault_endpoint` MUST 为用户绑定的 Vault 首选 endpoint URL（已绑定时），或 `default_vault_url`（未绑定时）
- **THEN** `bound` MUST 为布尔值：`true`（用户已绑定 Vault）或 `false`（用户未绑定）
- **THEN** `bound` 字段为可选（旧客户端可忽略）
