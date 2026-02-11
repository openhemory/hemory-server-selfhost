## 1. Router 配置扩展

- [x] 1.1 在 `router/app/shared/config.py` 的 `Config` 类中新增 `default_vault_url: str = "https://hemory.net"` 字段
- [x] 1.2 在 `Config` 类中新增 `service_token: str = ""` 字段
- [x] 1.3 在 `_yaml_to_config_kwargs()` 中添加从 YAML 读取 `default_vault_url` 和 `service_token` 的逻辑
- [x] 1.4 在 `load_config()` 中添加从环境变量 `DEFAULT_VAULT_URL` 和 `SERVICE_TOKEN` 读取的逻辑

## 2. Router JWT Claims 扩展

- [x] 2.1 修改 `router/app/shared/jwt_utils.py` 的 `generate_access_token()` 函数签名，新增 `session_id: str` 参数
- [x] 2.2 在 `generate_access_token()` 的 payload 中添加 `sid: session_id` claim
- [x] 2.3 在 `generate_access_token()` 的 payload 中添加 `vault_url: config.default_vault_url` claim
- [x] 2.4 更新所有调用 `generate_access_token()` 的地方，传入 `session_id` 参数

## 3. Router 登录响应扩展

- [x] 3.1 修改 `router/app/auth/models.py` 的 `TokenResponse` 模型，新增 `vault_endpoint: str` 字段
- [x] 3.2 修改 `router/app/auth/api.py` 的 `apple_login()` 函数，在返回 `TokenResponse` 时包含 `vault_endpoint=config.default_vault_url`
- [x] 3.3 修改 `router/app/auth/api.py` 的 `refresh_token()` 函数，在返回 `TokenResponse` 时包含 `vault_endpoint=config.default_vault_url`
- [x] 3.4 修改 `router/app/auth/api.py` 的 `dev_login()` 函数，在返回 `TokenResponse` 时包含 `vault_endpoint=config.default_vault_url`

## 4. Router Session 管理扩展

- [x] 4.1 修改 `router/app/shared/redis.py` 的 `create_auth_session()` 函数，新增 `vault_endpoint: str` 参数
- [x] 4.2 在 `create_auth_session()` 中将 `vault_endpoint` 写入 Redis session 记录
- [x] 4.3 更新所有调用 `create_auth_session()` 的地方，传入 `vault_endpoint=config.default_vault_url`

## 5. Router Vault Endpoint Discovery 接口

- [x] 5.1 在 `router/app/auth/api.py` 中新增 `GET /auth/session/vault-endpoint` 端点
- [x] 5.2 端点使用 `Depends(verify_token)` 进行认证
- [x] 5.3 端点返回 `{ "vaultEndpoint": config.default_vault_url }`

## 6. Router Session Validate 接口

- [x] 6.1 在 `router/app/auth/models.py` 中新增 `SessionValidateRequest` 模型（包含 `session_id: str`）
- [x] 6.2 在 `router/app/auth/models.py` 中新增 `SessionValidateResponse` 模型（包含 `valid: bool`, `user_id: str | None`）
- [x] 6.3 在 `router/app/auth/api.py` 中新增 `POST /auth/session/validate` 端点
- [x] 6.4 实现 service token 认证中间件：检查 `X-Service-Token` header 是否与 `config.service_token` 匹配
- [x] 6.5 端点逻辑：查询 Redis `auth_session:{session_id}`，存在返回 `{ "valid": true, "userId": "..." }`，不存在返回 `{ "valid": false }`

## 7. Vault 配置扩展

- [x] 7.1 在 `vault/src/hemory_vault/config.py` 的 `VaultConfig` 类中新增 `session_validate_enabled: bool = False` 字段
- [x] 7.2 新增 `router_session_validate_url: str = "http://127.0.0.1:8033/api/v1/auth/session/validate"` 字段
- [x] 7.3 新增 `router_service_token: str = ""` 字段

## 8. Vault 认证中间件扩展

- [x] 8.1 修改 `vault/src/hemory_vault/shared/auth_middleware.py` 的 `verify_jwt_token()` 函数
- [x] 8.2 在 JWT payload 解析后，提取 `sid` claim（可选，旧 token 无此字段）
- [x] 8.3 创建返回结构（NamedTuple 或 dataclass）包含 `user_id: str` 和 `session_id: str | None`
- [x] 8.4 更新函数返回类型和返回值

## 9. Vault Session 回调验证实现

- [x] 9.1 在 `vault/src/hemory_vault/shared/` 中新建 `session_validator.py` 模块
- [x] 9.2 实现 `validate_session(session_id: str, config: VaultConfig) -> bool` 函数
- [x] 9.3 函数逻辑：如果 `session_validate_enabled=false` 直接返回 `True`
- [x] 9.4 如果 `session_id` 为 `None`（旧 token）直接返回 `True`
- [x] 9.5 发送 POST 请求到 `router_session_validate_url`，携带 `X-Service-Token` header 和 `{ "session_id": "..." }` body
- [x] 9.6 超时设为 2 秒，超时或失败时记录 WARN 日志并返回 `True`（降级）
- [x] 9.7 成功时解析响应，返回 `response["valid"]`

## 10. Vault 摄入接口集成 Session 验证

- [x] 10.1 修改 `vault/src/hemory_vault/ingest/api.py` 的 `ingest_audio()` 端点
- [x] 10.2 从 `verify_jwt_token` 依赖获取 `user_id` 和 `session_id`
- [x] 10.3 调用 `validate_session(session_id, config)`，返回 `False` 时抛出 HTTPException 401，错误码 `SESSION_REVOKED`
- [x] 10.4 对 `ingest_transcription()` 端点执行相同修改
- [x] 10.5 对 `ingest_agent_result()` 端点执行相同修改
- [x] 10.6 确保 `get_ingest_status()` 和 `health_check()` 端点不执行 session 验证

## 11. iOS App AuthManager 扩展

- [x] 11.1 修改 `app/Hemory/Data/Services/AuthManager.swift`，在 Keychain 存储中新增 `vaultEndpoint` 字段
- [x] 11.2 在 `signInWithApple()` 成功后，从 `TokenResponse` 中读取 `vaultEndpoint` 并存储到 Keychain
- [x] 11.3 在 `refreshToken()` 成功后，从 `TokenResponse` 中读取 `vaultEndpoint` 并更新 Keychain
- [x] 11.4 在 `signOut()` 时清空 Keychain 中的 `vaultEndpoint`
- [x] 11.5 新增 `getVaultEndpoint() -> String` 方法，从 Keychain 读取，为空时返回默认值 `https://hemory.net`

## 12. iOS App NetworkUploadService 使用动态 Vault 地址

- [x] 12.1 修改 `app/Hemory/Data/Services/NetworkUploadService.swift`，移除硬编码的 Vault URL
- [x] 12.2 在需要调用 Vault API 时，从 `AuthManager.shared.getVaultEndpoint()` 获取地址
- [x] 12.3 更新所有 Vault API 调用点使用动态地址

## 13. Watch App WatchAuthManager 扩展

- [x] 13.1 修改 `app/Hemory Watch App/Services/WatchAuthManager.swift`，在 WatchKeychainService 中新增 `vaultEndpoint` 存储
- [x] 13.2 在 `signInWithApple()` 成功后，从响应中读取 `vault_endpoint` 并存储
- [x] 13.3 在 `ensureValidToken()` 刷新成功后，从响应中读取 `vault_endpoint` 并更新
- [x] 13.4 在 `signOut()` 时清空 `vaultEndpoint`
- [x] 13.5 新增 `getVaultEndpoint() -> String` 方法，从 Keychain 读取，为空时返回默认值 `https://hemory.net`

## 14. Watch App VaultUploader 使用动态 Vault 地址

- [x] 14.1 修改 `app/Hemory Watch App/Services/VaultUploader.swift`，移除 `vaultBaseURL` 计算属性中的硬编码
- [x] 14.2 改为从 `WatchAuthManager.shared.getVaultEndpoint()` 获取地址
- [x] 14.3 确保所有 Vault API 调用使用动态地址

## 15. 测试与验证

- [x] 15.1 测试 Router 登录接口返回 `vault_endpoint` 字段
- [x] 15.2 测试 Router 刷新接口返回 `vault_endpoint` 字段
- [x] 15.3 测试 JWT access token 包含 `sid` 和 `vault_url` claims
- [x] 15.4 测试 Router `GET /auth/session/vault-endpoint` 接口
- [x] 15.5 测试 Router `POST /auth/session/validate` 接口（有效 session 和无效 session）
- [x] 15.6 测试 Vault session 回调验证（开启和关闭两种配置）
- [x] 15.7 测试 Vault session 回调超时降级逻辑
- [x] 15.8 测试 iOS App 登录后缓存 vault_endpoint
- [x] 15.9 测试 Watch App 登录后缓存 vault_endpoint
- [x] 15.10 测试客户端使用动态 Vault 地址调用 API
- [x] 15.11 测试向后兼容：旧客户端忽略新字段，旧 Router 签发的 token 仍可用
- [x] 15.12 测试用户登出后 session 失效，access token 在 15 分钟内仍可本地验证通过，但 session 回调验证失败
