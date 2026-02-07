## 1. Router — RSA 密钥与基础设施

- [x] 1.1 生成 RSA 密钥对，配置环境变量 `JWT_PRIVATE_KEY`、`JWT_PUBLIC_KEY`
- [x] 1.2 在 `router/app/shared/config.py` 中新增 JWT 相关配置项（private_key、public_key、access_token_ttl、refresh_token_ttl、apple_bundle_id、whitelist_enabled、apple_pass_through）
- [x] 1.3 新增 `router/app/shared/jwt_utils.py`：实现 JWT 签发（RS256）和验证函数
- [x] 1.4 新增 JWKS 端点 `GET /api/v1/auth/.well-known/jwks.json`，返回 RSA 公钥

## 2. Router — Apple ID 登录

- [x] 2.1 新增 `router/app/auth/apple_verifier.py`：实现 Apple JWKS 公钥获取、缓存（Redis 24h）、identity token 验证；支持 `apple_pass_through=true` 时跳过签名验证直接解码
- [x] 2.2 新增用户身份映射逻辑：SHA-256(apple_user_id) 前 16 位 hex 作为 user_id，首次登录自动创建用户记录
- [x] 2.3 重写 `router/app/auth/models.py`：新增 AppleLoginRequest（identity_token, display_name?, email?）、TokenResponse（access_token, refresh_token, token_type, expires_in, user_id）
- [x] 2.4 重写 `router/app/auth/api.py` 的 `POST /api/v1/auth/apple-login`：验证 Apple identity token → 用户映射 → 签发 JWT + refresh token → 创建 auth session
- [x] 2.5 实现白名单准入控制：配置开关 `AUTH_WHITELIST_ENABLED`，Redis Set `auth:whitelist` 存储允许的 Apple User ID

## 3. Router — Session 管理与 Token 刷新

- [x] 3.1 在 `router/app/shared/redis.py` 中新增 auth session 管理方法：create_auth_session、get_auth_session、delete_auth_session、update_session_activity
- [x] 3.2 在 `router/app/shared/redis.py` 中新增 refresh token 管理方法：store_refresh_token、get_refresh_token、delete_refresh_token、mark_token_used、detect_token_reuse、revoke_all_user_tokens
- [x] 3.3 新增 `POST /api/v1/auth/refresh` 端点：验证 refresh token → rotation（旧 token 失效）→ 签发新 token 对 → 更新 session
- [x] 3.4 新增 `DELETE /api/v1/auth/logout` 端点：删除 auth session + refresh token，返回 204
- [x] 3.5 新增 `GET /api/v1/auth/session` 端点：返回当前用户的 auth session 信息

## 4. Router — 认证中间件升级

- [x] 4.1 重写 `router/app/shared/auth_middleware.py`：从 Redis 查询改为 JWT 本地验证（RS256 公钥），返回 user_id
- [x] 4.2 确保所有现有端点（transcription、agent 等）使用新的 `verify_token` 中间件
- [x] 4.3 清理旧的 HMAC token 生成逻辑（`router/app/auth/services.py` 中的 `generate_token`）
- [x] 4.4 清理 `router/app/shared/redis.py` 中旧的 token 管理方法（store_token、store_user_token、get_user_id_by_token、get_user_token）

## 5. Vault — JWT 认证集成

- [x] 5.1 新增 `vault/src/hemory_vault/shared/jwt_verifier.py`：从 router JWKS 端点获取公钥、缓存（内存 + 每小时刷新）、JWT 验证函数
- [x] 5.2 新增 `vault/src/hemory_vault/shared/auth_middleware.py`：FastAPI 依赖 `verify_jwt_token`，验证 Bearer token 并返回 user_id
- [x] 5.3 修改 `vault/src/hemory_vault/ingest/api.py`：所有摄入端点添加 `Depends(verify_jwt_token)`，使用 user_id 隔离数据
- [x] 5.4 移除 `X-Ingest-Secret` 共享密钥认证逻辑
- [x] 5.5 在 `vault/src/hemory_vault/config.py` 中新增 `router_jwks_url` 配置项

## 6. Worker — user_id 传递

- [x] 6.1 确保 worker 任务元数据中包含 user_id（由 router 在创建任务时注入）
- [x] 6.2 worker 调用 vault 摄入接口时传递 access token（或 service token）

## 7. iOS App — 登录 UI 与 Token 管理

- [x] 7.1 新增 `Hemory/Data/Services/AuthService.swift`：封装登录、刷新、登出 API 调用
- [x] 7.2 新增 `Hemory/Data/Services/KeychainManager.swift`：封装 Keychain 读写（access_token、refresh_token）
- [x] 7.3 新增 `Hemory/Data/Services/TokenManager.swift`：实现 token 自动刷新（过期前 1 分钟主动刷新 + 401 被动刷新）
- [x] 7.4 新增 `Hemory/Presentation/Views/LoginView.swift`：Sign in with Apple 按钮 UI
- [x] 7.5 新增 `Hemory/Presentation/ViewModels/LoginViewModel.swift`：处理 ASAuthorizationController 回调，调用 AuthService
- [x] 7.6 修改 App 启动流程：检查 Keychain 中的 token 状态，决定进入主界面或登录页
- [x] 7.7 在所有 API 请求中注入 `Authorization: Bearer <access_token>` header

## 8. 测试

- [x] 8.1 Router 单元测试：Apple identity token 验证（mock Apple JWKS）
- [x] 8.2 Router 单元测试：JWT 签发与验证
- [x] 8.3 Router 单元测试：refresh token rotation 和重用检测
- [x] 8.4 Router 单元测试：登录、刷新、登出端点
- [x] 8.5 Vault 单元测试：JWT 认证中间件
- [x] 8.6 集成测试：完整登录 → API 调用 → 刷新 → 登出流程

## 9. 清理与迁移

- [x] 9.1 移除旧的 HMAC token 相关代码
- [x] 9.2 更新 `router/requirements.txt`：添加 PyJWT、cryptography 依赖
- [x] 9.3 更新 `vault/pyproject.toml`：添加 PyJWT、cryptography 依赖
- [x] 9.4 更新环境变量文档（`.env.example`）：添加 JWT_PRIVATE_KEY、JWT_PUBLIC_KEY、APPLE_BUNDLE_ID、APPLE_PASS_THROUGH（默认 false）等
- [x] 9.5 更新 API 文档，标注旧端点废弃和新端点说明
