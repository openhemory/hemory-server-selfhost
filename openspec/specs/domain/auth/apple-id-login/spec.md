# spec.domain.auth.apple-id-login

> Apple Sign-In 登录流程：验证 Apple identity token，签发 access/refresh token，根据用户绑定关系返回 vault_endpoint 和 bound 状态

## Actors

| 端 | 职责 |
|----|------|
| **router** | 验证 Apple identity token，映射用户身份，签发 JWT access token 和 refresh token |
| **iosapp** | 发起 Apple Sign-In，将 identity token 发送给 Router 换取 access/refresh token |
| **watchapp** | 发起 Apple Sign-In，将 identity token 发送给 Router 换取 access/refresh token |

## API Contract

| 接口 | 方法 | 认证 |
|------|------|------|
| `/api/v1/auth/apple-login` | POST | 无（identity token 在请求体中） |

## Requirements

### Requirement: Apple Identity Token 验证
Router SHALL 验证客户端提交的 Apple identity token 的真实性和有效性。

#### Scenario: Token 验证成功
- **WHEN** 客户端提交有效的 Apple identity token
- **THEN** Router MUST 从 Apple JWKS 获取公钥验证签名
- **THEN** Router MUST 验证 iss 为 `https://appleid.apple.com`
- **THEN** Router MUST 验证 aud 包含 App 的 Bundle ID
- **THEN** Router MUST 验证 token 未过期

#### Scenario: Token 验证失败
- **WHEN** Apple identity token 无效（签名错误、过期、aud 不匹配）
- **THEN** Router MUST 返回 401

### Requirement: 用户身份映射
Router SHALL 将 Apple 用户标识映射为系统内部用户。

#### Scenario: 首次登录
- **WHEN** Apple identity token 中的 sub（Apple User ID）在系统中不存在
- **THEN** Router MUST 创建新用户记录
- **THEN** Router MUST 生成内部 user_id

#### Scenario: 再次登录
- **WHEN** Apple User ID 在系统中已存在
- **THEN** Router MUST 复用已有的 user_id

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
