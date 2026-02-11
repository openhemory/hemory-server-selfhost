## Why

当前架构中，Vault 的地址硬编码在客户端配置中，各端（iOS App、Watch App）直接持有 Vault URL。随着多 Vault 实例部署（不同区域、不同用户分片），客户端需要动态获知自己应该连接哪个 Vault。同时，现有认证体系中 Vault 通过 JWKS 独立验证 JWT，但缺少统一的 session 感知——Vault 无法判断一个 token 对应的 session 是否仍然有效（例如用户已登出但 access token 尚未过期）。需要以 Auth（Router）为唯一权限中心，提供 Vault 地址发现、统一 session 验证，使所有服务间事务在同一 session 上下文中执行。

## What Changes

- **新增 Vault 地址发现接口**：Router 新增 `GET /api/v1/auth/session/vault-endpoint` 接口，登录后客户端通过此接口查询当前用户对应的 Vault API 地址，不再硬编码
- **新增 Session 验证接口**：Router 新增 `POST /api/v1/auth/session/validate` 接口，供 Vault 在关键操作时回调 Router 验证 session 是否仍然有效（补充 JWT 本地验证的不足）
- **Access Token 增加 session_id claim**：JWT access token 中新增 `sid`（session_id）claim，使 Vault 可以在需要时向 Router 验证 session 状态
- **Access Token 增加 vault_endpoint claim**：JWT access token 中新增 `vault_url` claim，客户端可直接从 token 中读取 Vault 地址（减少额外 API 调用）
- **Vault 认证增强**：Vault 在摄入等写操作时，可选地回调 Router 验证 session 有效性（防止已登出用户的未过期 token 继续写入）
- **客户端统一 session 感知**：iOS App 和 Watch App 从登录响应或 token 中获取 Vault 地址，所有后续 API 调用携带同一 session 上下文

## Capabilities

### New Capabilities
- `vault-endpoint-discovery`: Router 提供 Vault 地址发现能力，客户端登录后动态获取对应的 Vault API 地址，支持多 Vault 实例路由
- `session-validation`: Router 提供 session 有效性验证接口，供 Vault 等下游服务在关键操作时回调确认 session 未被撤销

### Modified Capabilities
- `apple-id-login`: 登录响应中新增 `vault_endpoint` 字段，JWT access token 新增 `sid` 和 `vault_url` claims
- `token-refresh`: 刷新后的新 access token 保持相同的 `sid`，更新 `vault_url`（如有变更）
- `auth-middleware`: Vault 端认证中间件增强，解析 `sid` claim，可选地回调 Router 验证 session
- `session-management`: Session 记录中新增 `vault_endpoint` 字段，支持按用户路由到不同 Vault 实例
- `inf_token-management`: JWT claims 扩展，新增 `sid` 和 `vault_url`
- `app_auth-lifecycle`: iOS App 登录成功后从响应中获取并缓存 Vault 地址
- `app_auth-manager`: Watch App 登录/刷新后从响应中获取并缓存 Vault 地址
- `app_ingest`: Vault 摄入接口认证增强，可选的 session 回调验证

## Impact

**Router 代码影响**:
- `router/src/app/auth/api.py` — 新增 vault-endpoint 查询接口和 session validate 接口
- `router/src/app/auth/models.py` — 登录响应模型新增 `vault_endpoint` 字段
- `router/src/app/auth/services.py` — Token 签发逻辑新增 `sid`、`vault_url` claims；新增 session validate 服务
- `router/src/app/shared/config.py` — 新增 Vault 路由配置（默认 Vault URL 或路由规则）

**Vault 代码影响**:
- `vault/src/hemory_vault/shared/auth.py` — 认证中间件增强，解析 `sid`，可选 session 回调
- `vault/src/hemory_vault/config.py` — 新增 Router session validate URL 配置

**iOS App 代码影响**:
- `app/Hemory/Data/Services/AuthManager.swift` — 登录成功后解析并缓存 `vault_endpoint`
- `app/Hemory/Data/Services/NetworkUploadService.swift` — 使用动态 Vault 地址替代硬编码

**Watch App 代码影响**:
- `app/Hemory Watch App/Services/WatchAuthManager.swift` — 登录/刷新后解析并缓存 `vault_endpoint`
- `app/Hemory Watch App/Services/VaultUploader.swift` — 使用动态 Vault 地址替代硬编码

**API 依赖**:
- `GET /api/v1/auth/session/vault-endpoint` — 新增，需认证
- `POST /api/v1/auth/session/validate` — 新增，Vault 内部调用（service-to-service）
- `POST /api/v1/auth/apple-login` 响应扩展 — 向后兼容
- `POST /api/v1/auth/refresh` 响应扩展 — 向后兼容

**安全考量**:
- Session validate 接口仅供 Vault 内部调用，需通过 service token 或 IP 白名单保护
- `vault_url` 写入 JWT 后在 token 有效期内不可变，Vault 路由变更需等 token 刷新生效
- 已登出 session 的 access token 在 15 分钟内仍可通过 JWT 本地验证，session validate 回调可缩短此窗口
