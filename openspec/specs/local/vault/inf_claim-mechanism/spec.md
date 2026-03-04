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

### Requirement: 管理页 Worker 状态面板
管理页面 SHALL 显示 Worker 实时状态和任务统计。

#### Scenario: Worker 状态展示
- **WHEN** 用户通过认证访问管理页面
- **THEN** 页面 MUST 展示 Worker 状态面板，列出所有已知 Worker
- **THEN** 每个 Worker 卡片 MUST 显示：worker_id、在线状态（busy/idle/offline）、活跃任务数、已完成任务数、最后心跳时间
- **THEN** Worker 列表 MUST 每 15 秒自动刷新

#### Scenario: Worker 在线状态判定
- **WHEN** 判定 Worker 在线状态
- **THEN** 2 分钟内有心跳且有活跃任务 → busy
- **THEN** 2 分钟内有心跳且无活跃任务 → idle
- **THEN** 超过 2 分钟无心跳 → offline

#### Scenario: Worker 心跳数据来源
- **WHEN** Worker 通过 claim/heartbeat/complete/fail/list_tasks 端点与 Vault 交互
- **THEN** Vault MUST 在内存中记录该 worker_id 的最后活跃时间（`_worker_heartbeats` dict）
- **THEN** Admin workers 端点 MUST 优先使用内存心跳数据判定在线状态，结合 audio metadata 统计任务数

### Requirement: 管理页任务统计面板
管理页面 SHALL 显示任务状态分布统计。

#### Scenario: 任务统计展示
- **WHEN** 用户通过认证访问管理页面
- **THEN** 页面 MUST 展示任务统计面板，显示各状态（pending/processing/completed/failed）的任务数量
- **THEN** 任务统计 MUST 每 30 秒自动刷新

### Requirement: Admin 运维 API
Vault SHALL 提供 Admin 运维 API，需管理页密码认证。

#### Scenario: Worker 状态查询
- **WHEN** 请求 `GET /admin/workers`
- **THEN** MUST 返回 JSON `{"workers": [...]}`, 每个 worker 包含 worker_id、status、active_tasks、completed_tasks、last_heartbeat

#### Scenario: 任务统计查询
- **WHEN** 请求 `GET /admin/task-stats`
- **THEN** MUST 返回 JSON `{"stats": {"pending": N, "processing": N, "completed": N, "failed": N, "total": N}}`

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
