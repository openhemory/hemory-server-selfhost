# spec.domain.auth.auth-middleware (delta)

> Vault 端认证中间件增强，解析 `sid` claim，可选地回调 Router 验证 session

## MODIFIED Requirements

### Requirement: JWT Access Token 验证
认证中间件 SHALL 验证客户端提交的 JWT access token。

#### Scenario: 验证合法的 access token
- **WHEN** 请求携带有效的 access token
- **THEN** 中间件 MUST 使用 RSA 公钥验证 JWT 签名（RS256）
- **THEN** 中间件 MUST 验证 `iss` 为 `hemory-router`
- **THEN** 中间件 MUST 验证 `aud` 为 `hemory`
- **THEN** 中间件 MUST 验证 `exp` 未过期
- **THEN** 中间件 MUST 从 `sub` 字段提取 user_id
- **THEN** 中间件 MUST 从 `sid` 字段提取 session_id（如存在）
- **THEN** 中间件 MUST 将 user_id 和 session_id 注入到请求上下文

#### Scenario: access token 无 sid claim
- **WHEN** access token 不包含 `sid` claim（旧版 Router 签发）
- **THEN** 中间件 MUST 正常通过验证
- **THEN** session_id MUST 为 None
- **THEN** 后续 session 回调验证 MUST 被跳过

### Requirement: user_id 注入
认证中间件 SHALL 将验证通过的 user_id 注入到请求上下文。

#### Scenario: vault 请求上下文注入
- **WHEN** vault 的认证中间件验证通过
- **THEN** 中间件 MUST 将 user_id 注入到请求上下文
- **THEN** 中间件 MUST 将 session_id 注入到请求上下文（可为 None）
- **THEN** 后续处理函数 MUST 能从上下文读取 user_id 和 session_id

## ADDED Requirements

### Requirement: Vault 认证中间件返回 session_id
Vault 的 verify_jwt_token 依赖 SHALL 同时返回 user_id 和 session_id。

#### Scenario: 返回值扩展
- **WHEN** JWT 验证通过
- **THEN** `verify_jwt_token` MUST 返回包含 user_id 和 session_id 的结构（如 NamedTuple 或 dataclass）
- **THEN** session_id MAY 为 None（旧版 token 无 sid claim）

#### Scenario: 向后兼容
- **WHEN** 现有端点仅使用 user_id
- **THEN** 端点函数 MUST 能继续正常工作
- **THEN** session_id 仅在需要 session 回调验证的端点中使用
