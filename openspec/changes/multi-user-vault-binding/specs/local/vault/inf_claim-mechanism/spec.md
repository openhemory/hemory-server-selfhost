# spec.local.vault.inf_claim-mechanism (delta)

> Vault 提供密码保护的管理页面和一次性 QR 码 claim 机制，供用户扫码绑定自部署 Vault

## ADDED Requirements

### Requirement: 管理页密码认证
Vault SHALL 提供密码保护的管理页面，密码从环境变量读取。

#### Scenario: 密码配置
- **WHEN** Vault 启动
- **THEN** MUST 从环境变量 `HEMORY_VAULT_ADMIN_PASSWORD` 读取管理页密码
- **THEN** 密码未配置时 MUST 禁用管理页（返回 403，提示需配置密码）

#### Scenario: 认证方式
- **WHEN** 用户访问管理页面 `GET /`
- **THEN** Vault MUST 使用 HTTP Basic Auth 进行认证
- **THEN** 用户名固定为 `admin`
- **THEN** 密码 MUST 与 `HEMORY_VAULT_ADMIN_PASSWORD` 匹配

#### Scenario: 认证成功
- **WHEN** 用户提供正确的密码
- **THEN** Vault MUST 返回 200 和管理页面 HTML

#### Scenario: 认证失败
- **WHEN** 用户提供错误的密码或未提供凭据
- **THEN** Vault MUST 返回 401
- **THEN** 响应头 MUST 包含 `WWW-Authenticate: Basic realm="Hemory Vault Admin"`

### Requirement: 管理页面内容
Vault SHALL 提供一个简洁的管理页面用于生成连接二维码。

#### Scenario: 页面展示
- **WHEN** 用户通过认证访问 `GET /`
- **THEN** 页面 MUST 显示 Vault 实例名称（vault_id 的后 12 位）
- **THEN** 页面 MUST 包含"生成连接码"按钮
- **THEN** 页面 MUST 为单文件 HTML（内联 CSS + JS），不依赖外部模板引擎

#### Scenario: QR 码生成与展示
- **WHEN** 用户点击"生成连接码"按钮
- **THEN** 页面 MUST 调用 `POST /claim/generate` 获取 claim token
- **THEN** 页面 MUST 使用 claim token 在浏览器端生成 QR 码
- **THEN** QR 码 MUST 显示在页面上，附带剩余有效时间倒计时
- **THEN** QR 码内容格式 MUST 为 `hemory://claim?v={vault_id}&t={claim_token}`

#### Scenario: QR 码过期提示
- **WHEN** QR 码倒计时归零
- **THEN** 页面 MUST 隐藏已过期的 QR 码
- **THEN** 页面 MUST 提示用户重新生成

### Requirement: Claim Token 生成 API
Vault SHALL 提供 API 生成一次性 claim token。

#### Scenario: 生成请求
- **WHEN** 管理页调用 `POST /claim/generate`
- **THEN** 请求 MUST 通过 HTTP Basic Auth 认证（与管理页相同密码）
- **THEN** Vault MUST 生成一个随机 claim token（至少 32 字节，URL-safe base64 编码）

#### Scenario: 生成成功
- **WHEN** 认证通过
- **THEN** Vault MUST 返回 201
- **THEN** 响应体 MUST 为 JSON：
  ```json
  {
    "claim_token": "xxx",
    "vault_id": "yyy",
    "expires_in": 300
  }
  ```
- **THEN** claim token MUST 存入内存（dict），TTL 为 5 分钟
- **THEN** 同一时间最多存在 10 个未使用的 claim token（超出时拒绝生成，返回 429）

#### Scenario: 认证失败
- **WHEN** 请求未通过 HTTP Basic Auth
- **THEN** Vault MUST 返回 401

### Requirement: Claim Token 验证 API
Vault SHALL 提供 API 供 Router 回调验证 claim token。

#### Scenario: 验证请求
- **WHEN** Router 调用 `POST /claim/verify`
- **THEN** 请求头 MUST 包含 `X-Service-Token`（与 vault 注册使用相同的 service token）
- **THEN** 请求体 MUST 为 JSON：`{"claim_token": "xxx"}`

#### Scenario: 验证成功
- **WHEN** claim token 存在且未过期
- **THEN** Vault MUST 返回 200
- **THEN** 响应体 MUST 为 JSON：
  ```json
  {
    "valid": true,
    "vault_id": "yyy",
    "vault_name": "Hemory Vault"
  }
  ```
- **THEN** Vault MUST 立即销毁该 claim token（一次性使用）

#### Scenario: 验证失败 — token 无效或已过期
- **WHEN** claim token 不存在或已过期
- **THEN** Vault MUST 返回 200
- **THEN** 响应体 MUST 为 JSON：`{"valid": false}`

#### Scenario: 验证失败 — 认证错误
- **WHEN** `X-Service-Token` 缺失或不匹配
- **THEN** Vault MUST 返回 401 或 403

### Requirement: Claim Token 生命周期管理
Vault SHALL 管理 claim token 的生命周期。

#### Scenario: Token 存储
- **WHEN** 生成 claim token
- **THEN** MUST 存储在 Vault 进程内存中（Python dict）
- **THEN** 存储结构 MUST 包含 token 值和过期时间戳

#### Scenario: Token 过期清理
- **WHEN** 验证或生成 token 时
- **THEN** MUST 先清理所有已过期的 token
- **THEN** 过期判定：当前时间 > 创建时间 + 300 秒

#### Scenario: Vault 重启
- **WHEN** Vault 进程重启
- **THEN** 所有未使用的 claim token MUST 失效（内存存储，不持久化）
- **THEN** 用户需重新访问管理页生成新的 QR 码
