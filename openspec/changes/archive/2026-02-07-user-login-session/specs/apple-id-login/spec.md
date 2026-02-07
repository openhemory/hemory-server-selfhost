# spec.domain.auth.apple-id-login

> Apple ID 登录：Sign in with Apple 服务端验证、用户身份映射、Token 签发

## Actors

| 端 | 职责 |
|----|------|
| **iosapp** | 调用 ASAuthorizationController 获取 Apple identity token，发送到 router |
| **router** | 验证 Apple identity token，映射内部用户，签发 access/refresh token |

## API Contract

| 接口 | 方法 | 认证 |
|------|------|------|
| `/api/v1/auth/apple-login` | POST | 无（公开端点） |

## ADDED Requirements

### Requirement: Apple Identity Token 服务端验证
Router SHALL 验证 iOS 端提交的 Apple identity token（JWT），确认用户身份真实性。

#### Scenario: 验证合法的 Apple identity token
- **WHEN** 客户端提交有效的 Apple identity token 且 `APPLE_PASS_THROUGH=false`
- **THEN** router MUST 使用 Apple JWKS 公钥验证 JWT 签名（RS256）
- **THEN** router MUST 验证 `iss` 为 `https://appleid.apple.com`
- **THEN** router MUST 验证 `aud` 为应用的 Bundle ID
- **THEN** router MUST 验证 `exp` 未过期
- **THEN** router MUST 从 `sub` 字段提取 Apple User ID

#### Scenario: 开发调试模式跳过验证
- **WHEN** 配置 `APPLE_PASS_THROUGH=true`
- **THEN** router MUST 跳过 Apple JWKS 公钥验证
- **THEN** router MUST 直接解码 identity token（不验证签名）
- **THEN** router MUST 从 `sub` 字段提取 Apple User ID
- **THEN** router MUST 记录 WARN 日志："Apple pass-through mode enabled, skipping signature verification"

#### Scenario: Apple identity token 签名无效
- **WHEN** 客户端提交的 identity token 签名验证失败 且 `APPLE_PASS_THROUGH=false`
- **THEN** router MUST 返回 401，错误码 `INVALID_IDENTITY_TOKEN`
- **THEN** router MUST 记录警告日志（不包含 token 原文）

#### Scenario: Apple identity token 已过期
- **WHEN** 客户端提交的 identity token 的 `exp` 已过期 且 `APPLE_PASS_THROUGH=false`
- **THEN** router MUST 返回 401，错误码 `IDENTITY_TOKEN_EXPIRED`

#### Scenario: Apple identity token aud 不匹配
- **WHEN** identity token 的 `aud` 与配置的 Bundle ID 不匹配 且 `APPLE_PASS_THROUGH=false`
- **THEN** router MUST 返回 401，错误码 `INVALID_AUDIENCE`

### Requirement: Apple JWKS 公钥缓存
Router SHALL 缓存 Apple 的 JWKS 公钥，减少对 Apple 服务的依赖。

#### Scenario: 首次获取 Apple 公钥
- **WHEN** router 启动且缓存中无 Apple 公钥
- **THEN** router MUST 从 `https://appleid.apple.com/auth/keys` 获取 JWKS
- **THEN** router MUST 将公钥缓存到 Redis，TTL 为 24 小时
- **THEN** 获取失败时 router MUST 阻止启动并记录错误日志

#### Scenario: 使用缓存的公钥验证
- **WHEN** 缓存中存在有效的 Apple 公钥
- **THEN** router MUST 使用缓存的公钥验证 identity token，MUST NOT 每次请求都调用 Apple

#### Scenario: 公钥轮换应对
- **WHEN** 使用缓存公钥验证失败且缓存未过期
- **THEN** router MUST 尝试从 Apple 重新获取公钥
- **THEN** 使用新公钥重试验证一次
- **THEN** 仍然失败则返回 401

### Requirement: 用户身份映射
Router SHALL 将 Apple User ID 映射为内部 user_id，保护用户隐私。

#### Scenario: 首次登录（自动注册）
- **WHEN** Apple User ID 在系统中不存在
- **THEN** router MUST 生成内部 user_id = SHA-256(apple_user_id) 的前 16 位 hex
- **THEN** router MUST 创建用户记录，存储 apple_user_id、email（如有）、display_name（如有）、created_at
- **THEN** router MUST 记录 INFO 日志：新用户注册

#### Scenario: 已有用户登录
- **WHEN** Apple User ID 在系统中已存在
- **THEN** router MUST 返回已有的内部 user_id
- **THEN** router MUST 更新 last_login_at 时间戳

#### Scenario: user_id 唯一性
- **WHEN** 生成内部 user_id
- **THEN** user_id MUST 为 SHA-256 hash 的前 16 位 hex
- **THEN** user_id MUST NOT 包含用户真实身份信息（邮箱、姓名等）

### Requirement: Token 签发
Router SHALL 在验证 Apple identity token 成功后签发 access token 和 refresh token。

#### Scenario: 登录成功签发 Token
- **WHEN** Apple identity token 验证通过且用户身份映射完成
- **THEN** router MUST 签发 JWT access token（RS256，15 分钟有效期）
- **THEN** router MUST 签发 opaque refresh token（hrt_ 前缀 + 64 位随机字符，30 天有效期）
- **THEN** router MUST 将 refresh token 的 SHA-256 hash 存入 Redis
- **THEN** router MUST 返回 access_token、refresh_token、token_type、expires_in、user_id

#### Scenario: JWT access token 内容
- **WHEN** 签发 JWT access token
- **THEN** token MUST 包含 sub（user_id）、iss（hemory-router）、aud（hemory）、iat、exp、jti
- **THEN** token MUST 使用 RS256 算法签名
- **THEN** exp MUST 为 iat + 900 秒（15 分钟）

### Requirement: 白名单准入控制（可选）
Router SHALL 支持可选的白名单机制控制用户准入。

#### Scenario: 白名单开启时验证
- **WHEN** `AUTH_WHITELIST_ENABLED=true` 且用户的 Apple User ID 不在白名单中
- **THEN** router MUST 返回 403，错误码 `NOT_IN_WHITELIST`

#### Scenario: 白名单开启时放行
- **WHEN** `AUTH_WHITELIST_ENABLED=true` 且用户的 Apple User ID 在白名单中
- **THEN** router MUST 继续正常登录流程

#### Scenario: 白名单关闭
- **WHEN** `AUTH_WHITELIST_ENABLED=false` 或未配置
- **THEN** router MUST 跳过白名单检查，允许所有通过 Apple 验证的用户登录

### Requirement: 登录请求模型
Router SHALL 使用 Pydantic 定义登录请求和响应模型。

#### Scenario: 请求体验证
- **WHEN** 客户端发送 POST /api/v1/auth/apple-login
- **THEN** 请求体 MUST 包含 `identity_token`（string，必填）
- **THEN** 请求体 MAY 包含 `display_name`（string，可选）和 `email`（string，可选）

#### Scenario: 响应体格式
- **WHEN** 登录成功
- **THEN** 响应 MUST 返回 200，包含 `access_token`、`refresh_token`、`token_type`（"Bearer"）、`expires_in`（900）、`user_id`

### Requirement: 配置项管理
Router SHALL 通过配置管理 Apple 验证行为。

#### Scenario: 生产环境配置
- **WHEN** 部署到生产环境
- **THEN** `APPLE_PASS_THROUGH` MUST 设置为 `false` 或不设置（默认 false）
- **THEN** `APPLE_BUNDLE_ID` MUST 设置为应用的真实 Bundle ID

#### Scenario: 开发环境配置
- **WHEN** 本地开发或测试环境
- **THEN** `APPLE_PASS_THROUGH` MAY 设置为 `true` 以跳过 Apple 服务器验证
- **THEN** 启动时 MUST 记录 WARN 日志提示 pass-through 模式已启用

#### Scenario: 配置验证
- **WHEN** router 启动
- **THEN** MUST 验证 `APPLE_PASS_THROUGH` 为 boolean 类型
- **THEN** 如果 `APPLE_PASS_THROUGH=true` 且环境变量包含 `PRODUCTION=true`，MUST 阻止启动并记录 ERROR 日志
