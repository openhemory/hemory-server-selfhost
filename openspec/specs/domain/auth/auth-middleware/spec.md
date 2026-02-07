# spec.domain.auth.auth-middleware

> 认证中间件：JWT 验证、user_id 注入、跨服务集成

## Actors

| 端 | 职责 |
|----|------|
| **router** | 提供认证中间件，验证 access token 并注入 user_id |
| **vault** | 集成认证中间件，保护摄入接口 |
| **worker** | 传递 user_id 到 vault |

## API Contract

所有需要认证的接口 MUST 在 HTTP Header 中携带：
```
Authorization: Bearer <access_token>
```

## ADDED Requirements

### Requirement: JWT Access Token 验证
认证中间件 SHALL 验证客户端提交的 JWT access token。

#### Scenario: 验证合法的 access token
- **WHEN** 请求携带有效的 access token
- **THEN** 中间件 MUST 使用 RSA 公钥验证 JWT 签名（RS256）
- **THEN** 中间件 MUST 验证 `iss` 为 `hemory-router`
- **THEN** 中间件 MUST 验证 `aud` 为 `hemory`
- **THEN** 中间件 MUST 验证 `exp` 未过期
- **THEN** 中间件 MUST 从 `sub` 字段提取 user_id

#### Scenario: access token 签名无效
- **WHEN** access token 的签名验证失败
- **THEN** 中间件 MUST 返回 401，错误码 `INVALID_TOKEN`

#### Scenario: access token 已过期
- **WHEN** access token 的 `exp` 已过期
- **THEN** 中间件 MUST 返回 401，错误码 `TOKEN_EXPIRED`

#### Scenario: access token aud 不匹配
- **WHEN** access token 的 `aud` 不为 `hemory`
- **THEN** 中间件 MUST 返回 401，错误码 `INVALID_AUDIENCE`

#### Scenario: 缺少 Authorization header
- **WHEN** 请求未携带 Authorization header
- **THEN** 中间件 MUST 返回 401，错误码 `MISSING_TOKEN`

#### Scenario: Authorization header 格式错误
- **WHEN** Authorization header 不以 `Bearer ` 开头
- **THEN** 中间件 MUST 返回 401，错误码 `INVALID_AUTH_HEADER`

### Requirement: user_id 注入
认证中间件 SHALL 将验证通过的 user_id 注入到请求上下文。

#### Scenario: FastAPI 依赖注入（router）
- **WHEN** router 的 API 端点使用 `Depends(verify_token)`
- **THEN** 中间件 MUST 返回 user_id（string）
- **THEN** 端点函数 MUST 能通过参数接收 user_id

#### Scenario: vault 请求上下文注入
- **WHEN** vault 的认证中间件验证通过
- **THEN** 中间件 MUST 将 user_id 注入到请求上下文（如 request.state.user_id）
- **THEN** 后续处理函数 MUST 能从上下文读取 user_id

### Requirement: RSA 公钥获取与缓存
vault/worker SHALL 从 router 获取 RSA 公钥用于 JWT 验证。

#### Scenario: 启动时获取公钥
- **WHEN** vault/worker 启动
- **THEN** MUST 从 router 的 `/api/v1/auth/.well-known/jwks.json` 获取 JWKS
- **THEN** MUST 将公钥缓存在内存中
- **THEN** 获取失败时 MUST 阻止启动并记录错误日志

#### Scenario: 公钥缓存刷新
- **WHEN** vault/worker 运行中
- **THEN** MUST 每小时刷新一次公钥缓存
- **THEN** 刷新失败时 MUST 继续使用旧缓存，记录 WARN 日志

#### Scenario: 验证失败时刷新公钥
- **WHEN** JWT 验证失败且公钥缓存未过期
- **THEN** MUST 尝试从 router 重新获取公钥
- **THEN** 使用新公钥重试验证一次
- **THEN** 仍然失败则返回 401

### Requirement: router JWKS 端点
Router SHALL 提供 JWKS 端点暴露 RSA 公钥。

#### Scenario: 返回 JWKS 格式
- **WHEN** 请求 GET /api/v1/auth/.well-known/jwks.json
- **THEN** router MUST 返回 200，Content-Type 为 application/json
- **THEN** 响应 MUST 符合 JWKS 标准格式
- **THEN** keys 数组 MUST 包含当前使用的 RSA 公钥
- **THEN** 每个 key MUST 包含 kty、kid、use、alg、n、e 字段

#### Scenario: 公开端点
- **WHEN** 请求 JWKS 端点
- **THEN** MUST NOT 需要认证（公开端点）

### Requirement: vault 摄入接口认证
Vault 的所有摄入接口 SHALL 集成认证中间件。

#### Scenario: 摄入接口需要认证
- **WHEN** 请求 vault 的 POST /ingest/* 接口
- **THEN** MUST 携带有效的 access token
- **THEN** vault MUST 验证 token 并提取 user_id
- **THEN** vault MUST 使用 user_id 隔离用户数据

#### Scenario: 未认证请求摄入接口
- **WHEN** 请求 vault 的摄入接口但未携带 token
- **THEN** vault MUST 返回 401，错误码 `MISSING_TOKEN`

#### Scenario: X-Ingest-Secret 废弃
- **WHEN** vault 集成 JWT 认证后
- **THEN** MUST 移除 `X-Ingest-Secret` 认证方式
- **THEN** 旧的共享密钥认证 MUST NOT 再被接受

### Requirement: worker 传递 user_id
Worker SHALL 在调用 vault 摄入接口时传递 user_id。

#### Scenario: worker 获取 user_id
- **WHEN** worker 处理转录任务
- **THEN** MUST 从任务元数据中读取 user_id
- **THEN** user_id MUST 在任务创建时由 router 注入

#### Scenario: worker 调用 vault
- **WHEN** worker 调用 vault 的摄入接口
- **THEN** MUST 使用 router 签发的 service token（或传递原始 access token）
- **THEN** vault MUST 能从 token 中提取 user_id

### Requirement: 本地验证无 Redis 依赖
JWT 验证 SHALL 完全本地化，不依赖 Redis 查询。

#### Scenario: vault/worker 本地验证
- **WHEN** vault/worker 验证 access token
- **THEN** MUST 仅使用内存中的 RSA 公钥验证
- **THEN** MUST NOT 调用 Redis 或 router API
- **THEN** 验证延迟 MUST 小于 1ms

#### Scenario: 无 Redis 时仍可验证
- **WHEN** Redis 不可用
- **THEN** vault/worker MUST 仍能验证 access token
- **THEN** 仅 refresh 和 logout 操作受影响
