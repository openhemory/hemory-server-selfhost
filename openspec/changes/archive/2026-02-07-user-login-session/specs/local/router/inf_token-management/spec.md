# Delta spec for spec.local.router.inf_token-management

> 变更：从 HMAC-SHA256 升级到 JWT RS256，增加 refresh token 和 rotation 机制

## REMOVED Requirements

### Requirement: [TODO]
**Reason**: 原 TODO 骨架被完整的 Token 管理规范替代
**Migration**: 参见下方 ADDED Requirements

## ADDED Requirements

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

#### Scenario: RS256 签名
- **WHEN** 生成 JWT
- **THEN** MUST 使用 RSA 私钥签名（RS256 算法）
- **THEN** 私钥 MUST 从环境变量 `JWT_PRIVATE_KEY` 读取
- **THEN** 私钥 MUST NOT 硬编码或提交到版本控制

#### Scenario: Token 有效期
- **WHEN** 签发 access token
- **THEN** 有效期 MUST 为 15 分钟（900 秒）

### Requirement: Opaque Refresh Token 生成
Router SHALL 生成不透明的 refresh token。

#### Scenario: Token 格式
- **WHEN** 生成 refresh token
- **THEN** token MUST 为 `hrt_` 前缀 + 64 位随机字符（base64url 编码）
- **THEN** 随机字符 MUST 使用密码学安全的随机数生成器

#### Scenario: Token 存储
- **WHEN** 生成 refresh token
- **THEN** MUST 计算 token 的 SHA-256 hash
- **THEN** MUST 将 hash 作为 key 存入 Redis：`refresh_token:{hash}`
- **THEN** Redis 记录 MUST 包含 user_id、session_id、created_at、expires_at
- **THEN** TTL MUST 为 30 天（2592000 秒）

#### Scenario: Token 有效期
- **WHEN** 签发 refresh token
- **THEN** 有效期 MUST 为 30 天

### Requirement: RSA 密钥对管理
Router SHALL 管理 RSA 密钥对用于 JWT 签名和验证。

#### Scenario: 密钥加载
- **WHEN** router 启动
- **THEN** MUST 从环境变量加载 RSA 私钥（PEM 格式）
- **THEN** 加载失败时 MUST 阻止启动并记录错误日志

#### Scenario: 公钥暴露
- **WHEN** 请求 GET /api/v1/auth/.well-known/jwks.json
- **THEN** MUST 返回 RSA 公钥（JWKS 格式）
- **THEN** 响应 MUST 包含 kty、kid、use、alg、n、e 字段

#### Scenario: 密钥轮换
- **WHEN** 需要轮换密钥（如私钥泄露）
- **THEN** 更新环境变量中的私钥后重启 router
- **THEN** 所有旧 access token 自动失效（签名验证失败）

### Requirement: Token 验证
Router SHALL 验证 access token 的有效性。

#### Scenario: 本地验证
- **WHEN** 验证 access token
- **THEN** MUST 使用 RSA 公钥验证签名
- **THEN** MUST 验证 iss、aud、exp
- **THEN** MUST NOT 查询 Redis（本地验证）

#### Scenario: 验证失败处理
- **WHEN** token 验证失败
- **THEN** MUST 返回 401，包含具体错误码（INVALID_TOKEN/TOKEN_EXPIRED/INVALID_AUDIENCE）

### Requirement: Refresh Token Rotation
Router SHALL 实施 refresh token rotation 机制。

#### Scenario: 使用后失效
- **WHEN** refresh token 被成功使用一次
- **THEN** MUST 立即删除旧 token 的 Redis 记录
- **THEN** MUST 签发新的 refresh token

#### Scenario: 重用检测
- **WHEN** 检测到已使用的 refresh token 被重新提交
- **THEN** MUST 撤销该用户的所有 refresh token
- **THEN** MUST 删除该用户的所有 auth session
- **THEN** MUST 返回 401，错误码 `TOKEN_REUSE_DETECTED`
- **THEN** MUST 记录 WARN 日志

#### Scenario: 标记已使用
- **WHEN** refresh token 被使用
- **THEN** MUST 在删除前标记为 "已使用"（设置 `used:true`）
- **THEN** 标记记录 MUST 保留 1 小时用于重用检测

### Requirement: Token 撤销
Router SHALL 支持撤销 refresh token。

#### Scenario: 登出时撤销
- **WHEN** 用户登出
- **THEN** MUST 删除该用户当前的 refresh token 记录
- **THEN** MUST 删除关联的 auth session

#### Scenario: 安全事件撤销
- **WHEN** 检测到安全事件（如 token 重用）
- **THEN** MUST 撤销该用户的所有 refresh token
- **THEN** MUST 删除该用户的所有 auth session

### Requirement: 滑动过期
Token 的有效期 SHALL 在活跃使用时自动延长。

#### Scenario: Access token 不滑动
- **WHEN** access token 被使用
- **THEN** 有效期 MUST NOT 延长（固定 15 分钟）

#### Scenario: Refresh token 滑动
- **WHEN** refresh token 被成功使用
- **THEN** 新签发的 refresh token 有效期 MUST 重置为 30 天
- **THEN** 关联的 auth session TTL MUST 重置为 30 天

### Requirement: 依赖库
Router SHALL 使用标准的 JWT 库。

#### Scenario: Python 依赖
- **WHEN** 实现 JWT 功能
- **THEN** MUST 使用 `PyJWT` 库（版本 2.8+）
- **THEN** MUST 使用 `cryptography` 库提供 RSA 支持
