# spec.domain.auth.identity-session

> 身份认证与会话管理

## Actors

| 端 | 职责 |
|----|------|
| **iosapp** | Apple ID 登录、Token 存储(Keychain)、自动刷新 |
| **router** | Apple identity token 验证、JWT 签发、Session 管理 |
| **vault** | JWT 验证、用户数据隔离 |
| **worker** | 传递 user_id 到 vault |

## API Contract

| 接口 | 方法 |
|------|------|
| `/api/v1/auth/apple-login` | POST |
| `/api/v1/auth/refresh` | POST |
| `/api/v1/auth/logout` | DELETE |
| `/api/v1/auth/session` | GET |
| `/api/v1/auth/.well-known/jwks.json` | GET |

## Requirements

### Requirement: 认证体系概述
系统 SHALL 采用 JWT access token + opaque refresh token 双 Token 机制实现用户认证。

#### Scenario: 认证架构
- **WHEN** 用户通过 Apple ID 登录
- **THEN** router MUST 签发 JWT access token（RS256，15 分钟有效期）和 opaque refresh token（30 天有效期）
- **THEN** access token MUST 可被 vault/worker 本地验证（无需 Redis）
- **THEN** refresh token MUST 存储在 Redis 中，支持撤销

#### Scenario: 认证流程
- **WHEN** 客户端调用需要认证的 API
- **THEN** MUST 在 Authorization header 中携带 `Bearer <access_token>`
- **THEN** 服务端 MUST 验证 JWT 签名、iss、aud、exp
- **THEN** 验证通过后 MUST 从 sub 字段提取 user_id

### Requirement: API 端点定义
Auth 域 SHALL 提供以下 API 端点。

#### Scenario: 登录端点
- **WHEN** 客户端发送 POST /api/v1/auth/apple-login
- **THEN** router MUST 验证 Apple identity token 并签发 access/refresh token

#### Scenario: 刷新端点
- **WHEN** 客户端发送 POST /api/v1/auth/refresh
- **THEN** router MUST 验证 refresh token 并签发新的 token 对

#### Scenario: 登出端点
- **WHEN** 客户端发送 DELETE /api/v1/auth/logout
- **THEN** router MUST 销毁 auth session 和关联的 refresh token

#### Scenario: Session 查询端点
- **WHEN** 客户端发送 GET /api/v1/auth/session
- **THEN** router MUST 返回当前用户的 session 信息

#### Scenario: JWKS 端点
- **WHEN** 请求 GET /api/v1/auth/.well-known/jwks.json
- **THEN** router MUST 返回 RSA 公钥（JWKS 格式），无需认证

### Requirement: iOS 端 Token 管理
iOS App SHALL 使用 Keychain 安全存储 Token，并实现自动刷新。

#### Scenario: Token 存储
- **WHEN** 登录成功获得 token
- **THEN** iOS app MUST 将 access_token 和 refresh_token 存储到 Keychain
- **THEN** MUST NOT 使用 UserDefaults 存储 token

#### Scenario: Token 自动刷新
- **WHEN** access token 距离过期还有 1 分钟
- **THEN** iOS app MUST 主动调用刷新接口
- **THEN** 刷新成功后 MUST 更新 Keychain 中的 token

#### Scenario: 登录状态恢复
- **WHEN** iOS app 启动
- **THEN** MUST 从 Keychain 读取 token
- **THEN** 如果 access token 有效则直接进入主界面
- **THEN** 如果 access token 过期但 refresh token 有效则自动刷新
- **THEN** 如果 refresh token 也过期则跳转登录页

### Requirement: 跨端身份传递
系统 SHALL 确保用户身份在 router → worker → vault 链路中正确传递。

#### Scenario: router 到 worker
- **WHEN** router 创建转录任务分发给 worker
- **THEN** 任务元数据 MUST 包含 user_id

#### Scenario: worker 到 vault
- **WHEN** worker 调用 vault 摄入接口
- **THEN** MUST 携带有效的 access token
- **THEN** vault MUST 从 token 中提取 user_id 用于数据隔离
