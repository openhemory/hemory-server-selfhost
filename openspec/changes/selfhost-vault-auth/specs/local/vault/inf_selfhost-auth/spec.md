# spec.local.vault.inf_selfhost-auth

> Vault selfhost 认证模块：RSA 密钥对管理、admin 用户 Web 引导设置、本地 JWT 签发与 refresh token 管理、login/refresh/jwks 端点

## ADDED Requirements

### Requirement: RSA 密钥对自动生成与持久化
Vault 在 selfhost 模式首次启动时 SHALL 自动生成 RSA-2048 密钥对，并持久化到 `{vault_data_path}/.keys/` 目录。

#### Scenario: 首次启动生成密钥对
- **WHEN** Vault 以 `auth_mode=selfhost` 启动
- **WHEN** `{vault_data_path}/.keys/private.pem` 不存在
- **THEN** Vault MUST 生成 RSA-2048 密钥对
- **THEN** Vault MUST 将私钥写入 `{vault_data_path}/.keys/private.pem`
- **THEN** Vault MUST 将公钥写入 `{vault_data_path}/.keys/public.pem`
- **THEN** 密钥文件权限 MUST 设为 `0600`
- **THEN** Vault MUST 生成唯一的 `kid`（key ID），格式为 `vault-{UUID前8位}`
- **THEN** `kid` MUST 持久化到 `{vault_data_path}/.keys/kid.txt`

#### Scenario: 后续启动加载已有密钥
- **WHEN** Vault 以 `auth_mode=selfhost` 启动
- **WHEN** `{vault_data_path}/.keys/private.pem` 已存在
- **THEN** Vault MUST 从文件加载已有密钥对
- **THEN** Vault MUST NOT 重新生成密钥

#### Scenario: 密钥文件权限校验
- **WHEN** Vault 加载密钥文件时
- **WHEN** `private.pem` 文件权限不是 `0600`
- **THEN** Vault MUST 记录 WARNING 日志
- **THEN** Vault MUST 尝试修正权限为 `0600`

### Requirement: Admin 用户首次设置（Web 引导）
Vault 在 selfhost 模式下 SHALL 提供首次访问 Web 引导，让管理员通过浏览器设置密码。

#### Scenario: 未初始化状态检测
- **WHEN** Vault 以 `auth_mode=selfhost` 启动
- **WHEN** `{vault_data_path}/.admin.json` 不存在
- **THEN** Vault MUST 进入"未初始化"状态
- **THEN** 所有业务 API（ingest、timeline 等）MUST 返回 HTTP 503，body 为 `{"error": "SETUP_REQUIRED", "message": "Vault 尚未初始化，请访问 /admin 完成设置"}`

#### Scenario: 初始化设置页面展示
- **WHEN** 用户访问 `/admin` 且 `.admin.json` 不存在
- **THEN** Vault MUST NOT 要求 HTTP Basic Auth
- **THEN** Vault MUST 显示初始化设置页面，包含：密码输入框、确认密码输入框、提交按钮
- **THEN** 页面 MUST 要求密码长度 ≥ 8 位

#### Scenario: 提交初始化设置
- **WHEN** 用户在初始化页面提交密码
- **THEN** App MUST 调用 `POST /auth/setup`，body 为 `{"password": "..."}`
- **THEN** Vault MUST 使用 bcrypt（cost=12）hash 密码
- **THEN** Vault MUST 创建 `.admin.json`，内容包含 `user_id`（SHA-256("admin") 前 16 位 hex）、`username`（固定 "admin"）、`password_hash`、`created_at`
- **THEN** Vault MUST 退出"未初始化"状态，业务 API 恢复正常
- **THEN** 返回 HTTP 200 `{"ok": true, "user_id": "..."}`

#### Scenario: 设置完成后 admin 页面恢复 Basic Auth
- **WHEN** `.admin.json` 已存在
- **WHEN** 用户访问 `/admin`
- **THEN** Vault MUST 要求 HTTP Basic Auth（用户名 `admin`，密码为初始化时设置的密码）

#### Scenario: 防止重复初始化
- **WHEN** `.admin.json` 已存在
- **WHEN** 调用 `POST /auth/setup`
- **THEN** Vault MUST 返回 HTTP 409 `{"error": "ALREADY_INITIALIZED"}`

### Requirement: 密码登录端点
Vault 在 selfhost 模式下 SHALL 提供 `/auth/login` 端点，验证 admin 密码并签发 JWT。

#### Scenario: 登录成功
- **WHEN** 调用 `POST /auth/login`，body 为 `{"username": "admin", "password": "correct-password"}`
- **THEN** Vault MUST 使用 bcrypt 验证密码
- **THEN** Vault MUST 签发 JWT access_token（RS256，15 分钟有效）
- **THEN** JWT claims MUST 包含：`sub`=user_id、`iss`="hemory-vault"、`aud`="hemory"、`exp`、`iat`、`kid`
- **THEN** Vault MUST 生成 refresh_token（`hvt_` 前缀 + 64 位 URL-safe 随机字符）
- **THEN** Vault MUST 将 refresh_token 的 SHA-256 hash 存入 `.refresh_tokens.json`，附带过期时间（90 天后）
- **THEN** 返回 HTTP 200：`{"access_token": "...", "refresh_token": "hvt_...", "token_type": "bearer", "expires_in": 900, "user_id": "..."}`

#### Scenario: 密码错误
- **WHEN** 调用 `POST /auth/login` 且密码不匹配
- **THEN** Vault MUST 返回 HTTP 401 `{"error": "INVALID_CREDENTIALS", "message": "用户名或密码错误"}`

#### Scenario: Vault 未初始化时登录
- **WHEN** 调用 `POST /auth/login` 且 `.admin.json` 不存在
- **THEN** Vault MUST 返回 HTTP 503 `{"error": "SETUP_REQUIRED"}`

#### Scenario: 登录限速
- **WHEN** 同一 IP 在 1 分钟内登录失败超过 5 次
- **THEN** Vault MUST 返回 HTTP 429 `{"error": "RATE_LIMITED", "message": "请求过于频繁，请稍后重试"}`

### Requirement: Refresh Token 续期端点
Vault 在 selfhost 模式下 SHALL 提供 `/auth/refresh` 端点，实现 refresh token rotation。

#### Scenario: 续期成功
- **WHEN** 调用 `POST /auth/refresh`，body 为 `{"refresh_token": "hvt_..."}`
- **WHEN** token 的 SHA-256 hash 在 `.refresh_tokens.json` 中存在且未过期
- **THEN** Vault MUST 将旧 refresh_token 标记为已使用（从存储中删除）
- **THEN** Vault MUST 签发新的 access_token 和 refresh_token
- **THEN** Vault MUST 将新 refresh_token 的 hash 存入存储
- **THEN** 返回格式与 `/auth/login` 响应一致

#### Scenario: 无效 refresh token
- **WHEN** 调用 `POST /auth/refresh` 且 token hash 不在存储中
- **THEN** Vault MUST 返回 HTTP 401 `{"error": "INVALID_REFRESH_TOKEN"}`

#### Scenario: 过期 refresh token
- **WHEN** 调用 `POST /auth/refresh` 且 token 已过期（超过 90 天）
- **THEN** Vault MUST 返回 HTTP 401 `{"error": "REFRESH_TOKEN_EXPIRED"}`
- **THEN** Vault MUST 清理该过期记录

### Requirement: 本地 JWKS 端点
Vault 在 selfhost 模式下 SHALL 提供 `/auth/.well-known/jwks.json` 端点，返回公钥供 Worker 验证 JWT。

#### Scenario: 返回 JWKS
- **WHEN** 调用 `GET /auth/.well-known/jwks.json`
- **THEN** Vault MUST 返回标准 JWKS 格式：`{"keys": [{"kty": "RSA", "kid": "...", "use": "sig", "alg": "RS256", "n": "...", "e": "..."}]}`
- **THEN** 该端点 MUST NOT 要求认证

### Requirement: auth_mode 配置与自动联动
Vault SHALL 支持 `HEMORY_VAULT_AUTH_MODE` 配置项，selfhost 模式下自动调整关联配置。

#### Scenario: selfhost 模式自动配置
- **WHEN** `HEMORY_VAULT_AUTH_MODE=selfhost`
- **THEN** `registration_enabled` MUST 自动设为 `false`
- **THEN** `session_validate_enabled` MUST 自动设为 `false`
- **THEN** `jwt_auth_enabled` MUST 自动设为 `true`
- **THEN** JWTVerifier MUST 从本地 `.keys/public.pem` 加载公钥，issuer 设为 `hemory-vault`
- **THEN** Vault MUST 挂载 `/auth/` 路由组

#### Scenario: cloud 模式行为不变
- **WHEN** `HEMORY_VAULT_AUTH_MODE=cloud`（默认）
- **THEN** 所有行为与当前完全一致
- **THEN** Vault MUST NOT 挂载 `/auth/` 路由组
- **THEN** JWTVerifier MUST 从 Router JWKS 端点获取公钥

#### Scenario: 无效 auth_mode
- **WHEN** `HEMORY_VAULT_AUTH_MODE` 不是 `cloud` 或 `selfhost`
- **THEN** Vault MUST 在启动时报错并退出

### Requirement: Refresh Token 存储管理
Vault SHALL 使用 JSON 文件管理 refresh token，支持过期清理。

#### Scenario: 启动时清理过期 token
- **WHEN** Vault 启动时加载 `.refresh_tokens.json`
- **THEN** Vault MUST 删除所有过期的 token 记录

#### Scenario: 存储格式
- **WHEN** 存储 refresh token
- **THEN** `.refresh_tokens.json` 格式 MUST 为：`{"<sha256_hash>": {"user_id": "...", "expires_at": "<ISO8601>", "created_at": "<ISO8601>"}}`
