## Context

当前系统有一套简易的认证实现：
- **Token 生成**: 自制 HMAC-SHA256 签名（`user_id:timestamp:signature` → base64），不是标准格式
- **Token 验证**: 从 Redis 查 `auth_token:{token}` → user_id，24h 过期
- **Apple ID 验证**: 仅检查 `appleUserId.startsWith("00")`，没有真正验证 Apple 的 identity token
- **Session 概念混乱**: 当前的 "session" 实际是转录会话（transcription session），不是用户登录会话
- **vault 认证**: 使用 `X-Ingest-Secret` 共享密钥，不区分用户身份
- **无登出、无 Token 刷新、无 refresh token**

本次全新设计一套严谨的认证体系，第一阶段仅支持 iPhone 的 Sign in with Apple。

## Goals / Non-Goals

**Goals:**
- 实现标准的 Sign in with Apple 服务端验证（验证 Apple 签发的 identity token）
- 采用业界标准的 JWT access token + opaque refresh token 双 Token 机制
- 在 router 中建立用户登录会话（auth session），与转录会话（transcription session）明确分离
- worker、vault 通过 JWT 验证用户身份，不依赖 Redis 查询
- iOS 端实现完整的登录 UI、Token 管理、自动刷新

**Non-Goals:**
- 不支持 Apple ID 以外的登录方式（Google、邮箱密码等）
- 不支持 Watch App 登录（Watch 通过 iPhone 代理）
- 不实现多设备同时登录管理（踢出旧设备等）
- 不实现 RBAC 权限控制（当前只有普通用户角色）
- 不实现用户注册/资料管理（Apple ID 登录即注册）

## Decisions

### Decision 1: 认证架构 — JWT access token + opaque refresh token

**选择**: 短期 JWT access token（15 分钟）+ 长期 opaque refresh token（30 天，存 Redis）

**替代方案**:
- A) 纯 JWT（无 refresh token）：简单但无法撤销，过期时间长则不安全，短则体验差
- B) 纯 opaque token + Redis 查询：每次请求都查 Redis，增加延迟和 Redis 依赖
- C) JWT access + JWT refresh：refresh token 也无法撤销，不如 opaque 安全

**理由**:
- JWT access token 可被 vault/worker **本地验证**（只需公钥），无需每次请求都查 Redis
- Opaque refresh token 存在 Redis 中，可以随时**撤销**（登出、安全事件）
- 15 分钟的 access token 即使泄露，影响窗口也很小
- 这是业界最常见的做法（OAuth 2.0 + JWT 的标准模式）

**Token 结构**:

```
Access Token (JWT, RS256):
{
  "sub": "user_abc123",          // 内部 user_id（SHA-256 hash of Apple User ID）
  "iss": "hemory-router",
  "aud": "hemory",
  "iat": 1700000000,
  "exp": 1700000900,             // 15 分钟
  "jti": "unique-token-id"
}

Refresh Token (opaque):
"hrt_a1b2c3d4e5f6..."           // 前缀 hrt_ + 随机 64 字符
存储在 Redis: refresh_token:{token_hash} → { user_id, device_id, created_at, expires_at }
```

### Decision 2: Sign in with Apple 服务端验证

**选择**: 服务端验证 Apple 签发的 identity token（JWT），不使用 authorization code flow

**流程**:
```
iOS App                          Router                           Apple
  |                                |                                |
  |-- ASAuthorizationController -->|                                |
  |<-- identityToken (JWT) -------|                                |
  |                                |                                |
  |-- POST /auth/apple-login ---->|                                |
  |   { identity_token }          |-- GET appleid.apple.com/auth/keys ->|
  |                                |<-- JWKS (public keys) ---------|
  |                                |                                |
  |                                |-- 验证 JWT 签名 (RS256)        |
  |                                |-- 验证 iss = appleid.apple.com |
  |                                |-- 验证 aud = app bundle id     |
  |                                |-- 验证 exp 未过期              |
  |                                |-- 提取 sub (Apple User ID)     |
  |                                |                                |
  |                                |-- 查找/创建内部用户            |
  |                                |-- 签发 access + refresh token  |
  |<-- { access_token,            |                                |
  |      refresh_token,           |                                |
  |      expires_in } ------------|                                |
```

**理由**:
- Identity token 验证是 Apple 推荐的移动端方式
- 只需获取 Apple 的 JWKS 公钥即可验证，无需额外的 server-to-server 调用
- JWKS 公钥可缓存（Apple 很少轮换），减少外部依赖

**Apple JWKS 缓存策略**:
- 内存缓存 Apple 公钥，TTL 24 小时
- 如果验证失败且缓存未过期，尝试刷新公钥后重试一次（应对 Apple 轮换密钥）

**开发调试模式**:
- 配置项 `APPLE_PASS_THROUGH=true` 时跳过 Apple 服务器验证
- 直接从 identity_token 中提取 sub（不验证签名），用于本地开发和测试
- **生产环境 MUST 设置为 false**，否则存在严重安全风险

### Decision 3: 用户身份映射

**选择**: 内部 user_id = SHA-256(apple_user_id) 的前 16 位 hex

**理由**:
- 与 vault 的多用户隔离约束一致（vault spec 要求 user_id 为 hash 值）
- Apple User ID 不直接暴露在系统内部
- 16 位 hex = 64 bit，碰撞概率极低（当前用户规模）
- 首次登录时自动创建用户记录（Apple ID 登录即注册）

**用户记录存储**（Redis Hash）:
```
user:{user_id} → {
  apple_user_id: "001234...",
  email: "xxx@privaterelay.appleid.com",  // 可能为空
  display_name: "Bruce",                   // 首次登录时 Apple 提供，可能为空
  created_at: 1700000000,
  last_login_at: 1700000000
}
```

### Decision 4: Auth Session 与 Transcription Session 分离

**选择**: 引入独立的 auth session 概念，与现有的 transcription session 完全分离

**Auth Session**（登录会话）:
- 代表用户的一次登录状态
- 生命周期 = refresh token 的生命周期（30 天）
- 存储在 Redis: `auth_session:{session_id}` → { user_id, device_id, refresh_token_hash, ... }
- 登出时销毁

**Transcription Session**（转录会话）:
- 代表一次录音转录任务
- 保持现有逻辑不变
- 创建时需要有效的 auth session

**关系**: 一个 auth session 下可以有多个 transcription session。

### Decision 5: JWT 签名算法 — RS256

**选择**: RS256（RSA + SHA-256）非对称签名

**替代方案**:
- A) HS256（HMAC-SHA256）：对称密钥，vault/worker 需要共享密钥才能验证，密钥泄露风险高
- B) ES256（ECDSA）：更短的密钥和签名，但 Python 生态支持不如 RS256 成熟

**理由**:
- 非对称签名：router 持有私钥签发，vault/worker 只需公钥验证
- 公钥可以安全分发，不怕泄露
- 业界最广泛使用的 JWT 签名算法

**密钥管理**:
- RSA 密钥对在部署时生成，私钥通过环境变量注入 router
- 公钥通过 `GET /api/v1/auth/.well-known/jwks.json` 端点暴露
- vault/worker 启动时获取公钥并缓存

### Decision 6: Token 刷新机制

**选择**: 静默刷新 + refresh token rotation

**流程**:
```
iOS App                          Router
  |                                |
  |-- API 请求 (access token) --->|
  |<-- 401 Unauthorized ----------|  (access token 过期)
  |                                |
  |-- POST /auth/refresh -------->|
  |   { refresh_token }           |
  |                                |-- 验证 refresh token (Redis)
  |                                |-- 签发新 access token
  |                                |-- 签发新 refresh token (rotation)
  |                                |-- 废弃旧 refresh token
  |<-- { access_token,            |
  |      refresh_token,           |
  |      expires_in } ------------|
  |                                |
  |-- 重试原始 API 请求 --------->|
  |<-- 200 OK --------------------|
```

**Refresh Token Rotation**:
- 每次刷新时签发新的 refresh token，旧的立即失效
- 如果检测到旧 refresh token 被重用（可能被盗），立即撤销该用户所有 refresh token
- 这是 OWASP 推荐的最佳实践

**iOS 端策略**:
- access token 过期前 1 分钟主动刷新（避免请求失败）
- 如果主动刷新失败，在收到 401 时被动刷新
- refresh token 过期则跳转登录页

### Decision 7: vault/worker 认证集成

**选择**: vault/worker 通过 JWT 公钥本地验证 access token

**替代方案**:
- A) vault/worker 调用 router API 验证 token：增加延迟和 router 依赖
- B) 继续使用 X-Ingest-Secret：不区分用户身份，不满足需求

**理由**:
- JWT 本地验证无需网络调用，延迟最低
- vault 已有多用户隔离机制（user_id 目录），JWT 中的 sub 直接对应
- worker 转发 user_id 到 vault 时，vault 可独立验证

**集成方式**:
- vault/worker 启动时从 router 的 JWKS 端点获取公钥
- 公钥缓存在内存，定期刷新（每小时）
- 验证失败时尝试刷新公钥后重试一次

### Decision 8: 白名单机制（过渡期）

**选择**: 保留白名单机制作为可选的准入控制，与 Apple ID 验证分离

**理由**:
- 当前系统处于内测阶段，需要控制用户准入
- 白名单检查在 Apple identity token 验证**之后**执行
- 通过配置开关控制：`AUTH_WHITELIST_ENABLED=true/false`
- 白名单存储在 Redis Set: `auth:whitelist` → { apple_user_id_1, apple_user_id_2, ... }

## API 设计

### POST /api/v1/auth/apple-login
```json
// Request
{
  "identity_token": "eyJhbGciOiJSUzI1NiI...",  // Apple 签发的 JWT
  "display_name": "Bruce",                       // 首次登录时 Apple 提供
  "email": "xxx@privaterelay.appleid.com"         // 首次登录时 Apple 提供
}

// Response 200
{
  "access_token": "eyJhbGciOiJSUzI1NiI...",
  "refresh_token": "hrt_a1b2c3d4e5f6...",
  "token_type": "Bearer",
  "expires_in": 900,
  "user_id": "a1b2c3d4e5f6g7h8"
}
```

### POST /api/v1/auth/refresh
```json
// Request
{
  "refresh_token": "hrt_a1b2c3d4e5f6..."
}

// Response 200
{
  "access_token": "eyJhbGciOiJSUzI1NiI...",
  "refresh_token": "hrt_new_token...",
  "token_type": "Bearer",
  "expires_in": 900
}
```

### DELETE /api/v1/auth/logout
```
Authorization: Bearer <access_token>

// Response 204 No Content
```

### GET /api/v1/auth/.well-known/jwks.json
```json
// Response 200 (公开端点，无需认证)
{
  "keys": [
    {
      "kty": "RSA",
      "kid": "hemory-2024-01",
      "use": "sig",
      "alg": "RS256",
      "n": "...",
      "e": "AQAB"
    }
  ]
}
```

## Redis 数据结构

```
# 用户记录
user:{user_id}                    → Hash { apple_user_id, email, display_name, created_at, last_login_at }

# Refresh Token（存 hash 值，原始值只有客户端持有）
refresh_token:{sha256(token)}     → Hash { user_id, session_id, created_at, expires_at }
                                    TTL: 30 天

# Auth Session
auth_session:{session_id}         → Hash { user_id, device_info, created_at, last_active_at }
                                    TTL: 30 天

# 白名单（可选）
auth:whitelist                    → Set { apple_user_id_1, apple_user_id_2, ... }

# Apple JWKS 缓存
auth:apple_jwks                   → String (JSON)
                                    TTL: 24 小时
```

## Risks / Trade-offs

**[Risk] Apple JWKS 端点不可用** → 缓存公钥 24 小时，即使 Apple 服务暂时不可用也能继续验证。启动时如果获取失败则阻止启动。

**[Risk] JWT 私钥泄露** → access token 有效期仅 15 分钟，限制影响窗口。发现泄露后轮换密钥，所有旧 token 自动失效。通过环境变量注入，不进入代码仓库。

**[Risk] Refresh token 被盗** → Refresh token rotation 机制：每次使用后旧 token 失效。检测到旧 token 重用时撤销该用户所有 token。

**[Risk] Redis 不可用** → access token 验证不依赖 Redis（JWT 本地验证）。仅 refresh 和 logout 操作需要 Redis。Redis 恢复后自动恢复。

**[Trade-off] 15 分钟 access token 过期** → 安全性 vs 用户体验的平衡。iOS 端通过主动刷新（过期前 1 分钟）实现无感续期。

**[Trade-off] RS256 vs HS256** → RS256 的 token 更大（~800 bytes vs ~200 bytes），但换来了非对称验证的安全优势。对于 API 调用来说，这个大小差异可以忽略。

## Migration Plan

1. **Phase 1 — 部署新认证端点**: 在 router 中新增 `/api/v1/auth/apple-login`（新版）、`/auth/refresh`、`/auth/logout`、`/.well-known/jwks.json`，旧端点保留
2. **Phase 2 — iOS 端切换**: 更新 iOS app 使用新的登录流程和 Token 管理
3. **Phase 3 — vault/worker 集成**: vault 切换到 JWT 验证，保留 `X-Ingest-Secret` 作为 fallback
4. **Phase 4 — 清理**: 确认所有客户端已迁移后，移除旧的 HMAC token 逻辑和 `X-Ingest-Secret`

**回滚策略**: 每个 Phase 独立部署，如果出现问题可以回退到上一个 Phase。旧端点在 Phase 4 之前始终可用。

## Open Questions

1. **RSA 密钥管理**: 是否需要引入密钥管理服务（如 Azure Key Vault），还是环境变量足够？当前规模下环境变量应该足够。
2. **多设备登录**: 当前设计允许同一用户多设备同时登录。未来是否需要限制？
3. **Token 黑名单**: 是否需要 access token 黑名单（在 15 分钟窗口内强制失效）？当前设计认为 15 分钟窗口可接受。
