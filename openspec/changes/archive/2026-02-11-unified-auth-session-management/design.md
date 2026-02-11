## Context

当前架构中，认证和服务发现存在以下现状：

1. **Vault 地址硬编码**：Watch App 的 `VaultUploader` 中 `vaultBaseURL` 硬编码为 `https://hemory.net`，iOS App 的 `NetworkUploadService` 通过外部传入 URL。未来多 Vault 实例部署时，客户端无法动态路由。

2. **JWT 无 session 感知**：Router 签发的 access token payload 仅包含 `sub`/`iss`/`aud`/`iat`/`exp`/`jti`，不含 `sid`（session_id）。Vault 做纯本地 JWT 验证，无法判断 session 是否已被撤销——用户登出后 access token 在 15 分钟内仍有效。

3. **Session 已存在但未暴露**：Router 的 `RedisService.create_auth_session()` 已创建 session 并绑定 refresh token，但 session_id 未写入 JWT claims，也未提供对外验证接口。

4. **Vault 认证纯本地**：`vault/shared/auth_middleware.py` 通过 JWKS 公钥本地验证 JWT，不回调 Router。这是设计上的优势（低延迟、无 Redis 依赖），但在安全敏感操作上存在窗口期风险。

```
当前认证流程:

┌──────────┐    identity_token    ┌──────────┐
│  Client  │─────────────────────▶│  Router  │
│(iOS/Watch)│◀─────────────────────│          │
│          │  access_token (JWT)  │  Redis   │
│          │  refresh_token       │  Session │
│          │                      └──────────┘
│          │                           ▲
│          │    Bearer JWT             │ JWKS (公钥)
│          │─────────────────────▶┌──────────┐
│          │                      │  Vault   │
└──────────┘                      │(本地验证) │
                                  └──────────┘
     ❌ Vault 不知道 session 是否有效
     ❌ 客户端硬编码 Vault 地址
```

## Goals / Non-Goals

**Goals:**
- JWT access token 携带 `sid`（session_id）和 `vault_url`（Vault 地址），使下游服务和客户端获得 session 上下文
- Router 提供 `POST /api/v1/auth/session/validate` 接口，Vault 可选地回调验证 session 有效性
- Router 提供 `GET /api/v1/auth/session/vault-endpoint` 接口，客户端可显式查询 Vault 地址
- 客户端从登录响应 / token claims 中动态获取 Vault 地址，消除硬编码
- 保持 Vault 默认的纯本地 JWT 验证路径不变（零延迟），session 回调仅在配置开启时用于写操作

**Non-Goals:**
- 不实现 token 黑名单机制（access token 15 分钟短生命周期已足够）
- 不实现多 Vault 实例的智能路由算法（本阶段仅支持配置级别的默认 Vault URL）
- 不改变 refresh token rotation 机制
- 不改变 Vault 的 JWKS 公钥获取和缓存逻辑

## Decisions

### Decision 1: JWT Claims 扩展方式

**选择**: 在 `generate_access_token()` 中直接添加 `sid` 和 `vault_url` claims

**理由**:
- `sid` 来自登录/刷新时已创建的 session_id，零成本添加
- `vault_url` 从 Router 配置读取（`Config` 新增 `default_vault_url` 字段）
- 不改变 JWT 签名算法和密钥，仅扩展 payload
- Vault 端 `verify_jwt_token` 无需修改——额外 claims 不影响现有验证逻辑

**替代方案**:
- 将 vault_url 放在登录响应 body 而非 JWT claims → 客户端需额外存储，token 刷新时无法自动更新
- 使用独立的 service discovery 端点 → 增加客户端复杂度，每次启动多一次网络请求

**Token payload 变更**:
```json
{
  "sub": "user_id",
  "iss": "hemory-router",
  "aud": "hemory",
  "iat": 1700000000,
  "exp": 1700000900,
  "jti": "uuid",
  "sid": "session-uuid",
  "vault_url": "https://hemory.net"
}
```

### Decision 2: Session Validate 接口设计

**选择**: `POST /api/v1/auth/session/validate`，接受 `session_id` 参数，返回 session 是否有效

**理由**:
- POST 而非 GET，因为这是一个验证动作，且避免 session_id 出现在 URL/日志中
- 仅需 `session_id` 一个参数，Vault 从 JWT 的 `sid` claim 中提取
- 返回简洁的 `{ "valid": true/false, "user_id": "..." }` 结构

**安全保护**:
- 使用 service-to-service 认证：Vault 请求时携带 `X-Service-Token` header
- Router 配置 `SERVICE_TOKEN` 环境变量，Vault 配置 `ROUTER_SERVICE_TOKEN`
- 比 IP 白名单更灵活（支持容器化部署动态 IP）

**替代方案**:
- 使用 mTLS 双向认证 → 过重，当前部署规模不需要
- 使用 IP 白名单 → 容器化环境 IP 不固定
- 使用 OAuth2 client credentials → 引入额外复杂度

```
Session Validate 流程:

┌──────────┐  Bearer JWT (含 sid)  ┌──────────┐
│  Client  │──────────────────────▶│  Vault   │
└──────────┘                       │          │
                                   │ 1. 本地验证 JWT ✓
                                   │ 2. 提取 sid claim
                                   │ 3. 回调 Router ↓
                                   │          │
                    X-Service-Token │          │
              POST /session/validate│          │
              { "session_id": sid } │          │
                                   ▼          │
                              ┌──────────┐    │
                              │  Router  │    │
                              │  Redis   │    │
                              └──────────┘    │
                                   │          │
                    { "valid": true }          │
                                   └──────────┘
```

### Decision 3: Vault 端 Session 验证策略

**选择**: 可选的、仅写操作触发的 session 回调验证

**理由**:
- 读操作（`GET /ingest/status`）保持纯本地验证，不增加延迟
- 写操作（`POST /ingest/audio`、`POST /ingest/transcription`）可选开启 session 回调
- 通过 Vault 配置 `session_validate_enabled`（默认 `false`）和 `router_session_validate_url` 控制
- 回调失败时（Router 不可达）降级为仅本地验证，记录 WARN 日志——不阻塞正常业务

**替代方案**:
- 所有请求都回调 → 延迟不可接受，Vault 读操作频繁
- 使用 Redis 共享 session 状态 → 引入 Vault 对 Redis 的依赖，违反当前架构原则

### Decision 4: Vault Endpoint Discovery 接口

**选择**: 双通道——JWT claims 内嵌 `vault_url` + 显式 `GET /api/v1/auth/session/vault-endpoint` 接口

**理由**:
- JWT 内嵌：客户端每次 token 刷新自动获得最新 Vault 地址，零额外请求
- 显式接口：作为 fallback，客户端启动时可主动查询（如 token 解析失败时）
- 两者返回相同的值，来源都是 Router 配置的 `default_vault_url`

**接口设计**:
```
GET /api/v1/auth/session/vault-endpoint
Authorization: Bearer <access_token>

Response 200:
{
  "vaultEndpoint": "https://hemory.net"
}
```

### Decision 5: 客户端 Vault 地址管理

**选择**: 登录响应中新增 `vault_endpoint` 字段，客户端缓存并优先使用

**理由**:
- `TokenResponse` 新增 `vault_endpoint` 字段（向后兼容，旧客户端忽略）
- Watch App `VaultUploader` 从 `WatchAuthManager` 获取缓存的 vault_endpoint，替代硬编码
- iOS App 同理，从 `AuthManager` 获取
- Fallback：如果 vault_endpoint 为空（旧 Router），客户端使用编译时默认值

**迁移策略**:
- 新客户端优先使用动态 vault_endpoint
- 旧客户端不受影响（忽略新字段，继续使用硬编码地址）
- Router 配置 `DEFAULT_VAULT_URL` 环境变量，默认值 `https://hemory.net`

### Decision 6: Router 配置扩展

**选择**: `Config` 类新增两个字段

```python
# Router Config 新增
default_vault_url: str = "https://hemory.net"
service_token: str = ""  # Vault 回调验证用的 service token
```

**Vault Config 新增**:
```python
# VaultConfig 新增
session_validate_enabled: bool = False
router_session_validate_url: str = "http://127.0.0.1:8033/api/v1/auth/session/validate"
router_service_token: str = ""
```

## Risks / Trade-offs

**[Risk] Session validate 回调增加写操作延迟** → Mitigation: 默认关闭，仅在安全要求高的部署中开启；回调超时设为 2 秒，超时降级为本地验证

**[Risk] vault_url 写入 JWT 后在 token 有效期内不可变** → Mitigation: access token 仅 15 分钟有效期，Vault 地址变更最多 15 分钟后生效；紧急情况可通过密钥轮换强制所有 token 失效

**[Risk] Service token 泄露导致任意 session validate 调用** → Mitigation: service token 仅用于验证 session 是否有效（只读操作），不能用于创建/修改 session；定期轮换 service token

**[Risk] 向后兼容性——旧客户端不识别新字段** → Mitigation: `TokenResponse` 新增字段为可选，旧客户端 JSON 解析时忽略未知字段；旧客户端继续使用硬编码 Vault 地址，功能不受影响

**[Trade-off] JWT payload 增大约 80 bytes** → 可接受，RS256 JWT 本身已较大（~800 bytes），增加 10% 对网络传输无实质影响
