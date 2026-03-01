# spec.domain.auth.token-refresh

> Access token 15 分钟过期后，客户端使用 refresh token 调用 Router 续期，获取新的 access token + refresh token（rotation）

## Requirements

### Requirement: 新 Token 签发
Router SHALL 在 refresh token 验证通过后签发新的 access token 和 refresh token。

#### Scenario: 刷新成功
- **WHEN** refresh token 验证通过
- **THEN** router MUST 签发新的 JWT access token（15 分钟有效期）
- **THEN** router MUST 签发新的 opaque refresh token（30 天有效期）
- **THEN** router MUST 返回 access_token、refresh_token、token_type、expires_in、user_id、vault_endpoint、bound

#### Scenario: 新 access token 内容
- **WHEN** 签发新 access token
- **THEN** token MUST 包含与原 token 相同的 user_id（sub）
- **THEN** token MUST 包含与原 session 相同的 sid（session_id）
- **THEN** token MUST 包含当前 Router 配置的 vault_url（可能与旧 token 不同）
- **THEN** token MUST 有新的 jti（唯一标识符）
- **THEN** token MUST 有新的 iat 和 exp

### Requirement: Refresh Token Rotation
Router SHALL 在每次 refresh 时轮换 token，旧 token 立即作废。

#### Scenario: Rotation
- **WHEN** refresh token 验证通过
- **THEN** router MUST 标记旧 refresh token 为 `used`
- **THEN** router MUST 签发新的 refresh token 返回给客户端
- **THEN** 客户端 MUST 用新 refresh token 覆盖旧值

#### Scenario: Token 重用检测
- **WHEN** 已标记 `used` 的 refresh token 再次被提交
- **THEN** router MUST 检测为 token 重用攻击
- **THEN** router MUST 撤销该用户该 session 的所有 token
- **THEN** router MUST 返回 HTTP 401

### Requirement: iOS 客户端续期流程
iOS App SHALL 在 access token 过期时自动调用 refresh 接口续期。

#### Scenario: ensureValidToken 触发续期
- **WHEN** 调用 `AuthManager.ensureValidToken()`
- **WHEN** 缓存和 Keychain 中的 access token 均已过期
- **WHEN** Keychain 中存在非空 refresh token
- **THEN** App MUST 调用 `POST /api/v1/auth/refresh`，body: `{"refresh_token": "<token>"}`
- **THEN** 成功后 MUST 保存新 access_token 和 refresh_token 到 Keychain
- **THEN** MUST 更新 vault_bound 和 vault_endpoint（如响应中有）
- **THEN** MUST 同步新 token 到 Watch App（`WatchConnectivityService.syncTokensToWatch`）
- **THEN** MUST 返回新 access_token 给调用方

#### Scenario: 续期失败处理
- **WHEN** refresh 请求返回 HTTP 401（token 无效/过期/被撤销）
- **THEN** App MUST 调用 `handleUnauthorized()` 清空认证数据并通知 UI 登出
- **WHEN** refresh 请求失败（网络错误/超时/5xx）
- **THEN** App MUST 同样触发登出流程
