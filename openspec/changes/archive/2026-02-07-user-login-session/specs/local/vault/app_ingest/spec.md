# Delta spec for spec.local.vault.app_ingest

> 变更：从共享密钥认证升级到 JWT 用户级认证，支持多用户数据隔离

## MODIFIED Requirements

### Requirement: 摄入接口认证
vault 的摄入接口 SHALL 使用 JWT access token 进行用户级认证，替代原有的共享密钥方式。

#### Scenario: JWT 认证
- **WHEN** 请求 vault 的 POST /ingest/* 接口
- **THEN** MUST 在 Authorization header 中携带 `Bearer <access_token>`
- **THEN** vault MUST 验证 JWT 签名（使用 router 的 RSA 公钥）
- **THEN** vault MUST 验证 iss、aud、exp
- **THEN** vault MUST 从 sub 字段提取 user_id

#### Scenario: 未认证请求
- **WHEN** 请求未携带 Authorization header 或 token 无效
- **THEN** vault MUST 返回 401，错误码 `MISSING_TOKEN` 或 `INVALID_TOKEN`

#### Scenario: Token 过期
- **WHEN** access token 已过期
- **THEN** vault MUST 返回 401，错误码 `TOKEN_EXPIRED`
- **THEN** 客户端 MUST 刷新 token 后重试

## ADDED Requirements

### Requirement: RSA 公钥获取
Vault SHALL 从 router 获取 RSA 公钥用于 JWT 验证。

#### Scenario: 启动时获取公钥
- **WHEN** vault 启动
- **THEN** MUST 从 router 的 `/api/v1/auth/.well-known/jwks.json` 获取 JWKS
- **THEN** MUST 将公钥缓存在内存中
- **THEN** 获取失败时 MUST 阻止启动并记录错误日志

#### Scenario: 公钥定期刷新
- **WHEN** vault 运行中
- **THEN** MUST 每小时刷新一次公钥缓存
- **THEN** 刷新失败时 MUST 继续使用旧缓存，记录 WARN 日志

#### Scenario: 验证失败时刷新公钥
- **WHEN** JWT 验证失败且公钥缓存未过期
- **THEN** MUST 尝试从 router 重新获取公钥
- **THEN** 使用新公钥重试验证一次
- **THEN** 仍然失败则返回 401

### Requirement: 用户数据隔离
Vault SHALL 使用 JWT 中的 user_id 隔离用户数据。

#### Scenario: 数据写入隔离
- **WHEN** 接收转写数据摄入请求
- **THEN** MUST 从 JWT 提取 user_id
- **THEN** MUST 将数据写入 `{vault_data_path}/{user_id}/conversations/...`
- **THEN** MUST 在 index.db 中记录 user_id

#### Scenario: 跨用户访问防护
- **WHEN** 验证 JWT 后提取的 user_id 与请求路径中的 user_id 不匹配
- **THEN** MUST 返回 403，错误码 `FORBIDDEN`

### Requirement: 本地 JWT 验证
Vault SHALL 完全本地化验证 JWT，不依赖 Redis 或 router API。

#### Scenario: 无网络依赖验证
- **WHEN** 验证 access token
- **THEN** MUST 仅使用内存中的 RSA 公钥
- **THEN** MUST NOT 调用 router API 或 Redis
- **THEN** 验证延迟 MUST 小于 1ms

#### Scenario: Redis 不可用时仍可验证
- **WHEN** Redis 不可用
- **THEN** vault MUST 仍能验证 access token 并接收摄入请求

### Requirement: 认证中间件集成
Vault SHALL 使用 FastAPI 依赖注入实现认证中间件。

#### Scenario: 中间件注入
- **WHEN** 定义摄入接口
- **THEN** MUST 使用 `Depends(verify_jwt_token)` 注入认证依赖
- **THEN** 验证通过后 MUST 将 user_id 注入到端点函数参数

#### Scenario: 中间件复用
- **WHEN** 多个端点需要认证
- **THEN** MUST 复用同一个 `verify_jwt_token` 依赖函数
- **THEN** MUST NOT 在每个端点重复实现验证逻辑

## REMOVED Requirements

### Requirement: 私有部署认证
**Reason**: 共享密钥 `X-Ingest-Secret` 认证方式被 JWT 用户级认证替代
**Migration**: 
- 移除 `ingest_secret` 配置项
- 移除 `X-Ingest-Secret` header 验证逻辑
- 所有摄入请求改用 `Authorization: Bearer <access_token>`
