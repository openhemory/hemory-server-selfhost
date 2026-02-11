# spec.local.router.inf_token-management (delta)

> JWT claims 扩展，新增 `sid` 和 `vault_url`

## MODIFIED Requirements

### Requirement: JWT Access Token 生成
Router SHALL 使用 RS256 算法生成 JWT access token。

#### Scenario: Token 结构
- **WHEN** 签发 access token
- **THEN** token MUST 包含以下 claims：
  - `sub`: user_id（内部用户标识）
  - `iss`: "hemory-router"
  - `aud`: "hemory"
  - `iat`: 签发时间戳
  - `exp`: 过期时间戳（iat + 900 秒）
  - `jti`: 唯一 token ID（UUID v4）
  - `sid`: session_id（当前登录 session 的 UUID）
  - `vault_url`: Vault API 地址（Router 配置的 default_vault_url）

#### Scenario: RS256 签名
- **WHEN** 生成 JWT
- **THEN** MUST 使用 RSA 私钥签名（RS256 算法）
- **THEN** 私钥 MUST 从环境变量 `JWT_PRIVATE_KEY` 读取
- **THEN** 私钥 MUST NOT 硬编码或提交到版本控制

#### Scenario: Token 有效期
- **WHEN** 签发 access token
- **THEN** 有效期 MUST 为 15 分钟（900 秒）
