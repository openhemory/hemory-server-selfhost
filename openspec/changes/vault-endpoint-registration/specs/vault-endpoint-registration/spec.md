# spec.local.vault.inf_vault-endpoint-registration

> Vault 启动时主动向 Router 注册自己的 endpoint 列表，支持心跳保活和失效重连

## Purpose

Vault 需要像内网穿透工具一样，主动向 Router 注册自己的可达地址（公网穿透地址、局域网地址、本机地址），让客户端根据网络环境择优选择。注册模块作为独立的基础设施层组件，支持启动注册、心跳保活、失效重连、手动触发重新注册。

## ADDED Requirements

### Requirement: Vault ID 生成与持久化
Vault SHALL 生成并持久化唯一的 vault_id 作为身份标识。

#### Scenario: 首次启动生成 vault_id
- **WHEN** Vault 首次启动且 `{vault_data_path}/.vault_id` 不存在
- **THEN** MUST 生成 UUID v4 作为 vault_id
- **THEN** MUST 将 vault_id 写入 `{vault_data_path}/.vault_id` 文件

#### Scenario: 后续启动复用 vault_id
- **WHEN** Vault 启动且 `{vault_data_path}/.vault_id` 已存在
- **THEN** MUST 读取文件内容作为 vault_id
- **THEN** MUST NOT 重新生成

#### Scenario: 环境变量覆盖
- **WHEN** 环境变量 `HEMORY_VAULT_VAULT_ID` 已设置
- **THEN** MUST 使用环境变量值作为 vault_id
- **THEN** MUST NOT 读取或写入 `.vault_id` 文件

#### Scenario: vault_id 格式验证
- **WHEN** 从文件或环境变量读取 vault_id
- **THEN** MUST 验证格式为合法的 UUID
- **THEN** 格式非法时 MUST 抛出启动错误

### Requirement: Endpoint 列表配置
Vault SHALL 通过配置声明自己的 endpoint 列表。

#### Scenario: 配置 endpoint 列表
- **WHEN** Vault 配置中设置 `registration_endpoints`
- **THEN** 每个 endpoint MUST 包含 `url`（string）和 `type`（enum: tunnel/lan/loopback）
- **THEN** `url` MUST 为合法的 HTTP/HTTPS URL

#### Scenario: 自动添加监听地址
- **WHEN** Vault 启动时监听 `host:port`
- **THEN** MUST 自动添加 `http://{host}:{port}` 到 endpoint 列表
- **THEN** 如果 host 为 `127.0.0.1` 或 `localhost`，type MUST 为 `loopback`
- **THEN** 如果 host 为 `0.0.0.0`，MUST 检测本机局域网 IP 并添加为 `lan` 类型
- **THEN** 如果 host 为其他 IP，type MUST 为 `lan`

#### Scenario: 空 endpoint 列表
- **WHEN** 配置中未声明 `registration_endpoints` 且监听地址为 `127.0.0.1`
- **THEN** endpoint 列表 MUST 仅包含 `http://127.0.0.1:{port}` (type: loopback)

### Requirement: Router 注册 API 配置
Vault SHALL 通过配置指定 Router 注册 API 地址和认证凭证。

#### Scenario: Router URL 配置
- **WHEN** Vault 启动
- **THEN** MUST 从环境变量 `HEMORY_VAULT_ROUTER_URL` 读取 Router 地址
- **THEN** 未配置时 MUST 使用默认值 `http://127.0.0.1:8033`

#### Scenario: Service Token 配置
- **WHEN** Vault 启动
- **THEN** MUST 从环境变量 `HEMORY_VAULT_ROUTER_SERVICE_TOKEN` 读取 service token
- **THEN** 未配置时 MUST 使用空字符串（Router 可能禁用认证）

#### Scenario: 注册功能开关
- **WHEN** 环境变量 `HEMORY_VAULT_REGISTRATION_ENABLED` 设置为 `false`
- **THEN** MUST 跳过注册逻辑，不启动 VaultRegistrar
- **THEN** 默认值 MUST 为 `true`（启用注册）

### Requirement: 启动时注册
Vault SHALL 在启动时向 Router 注册 endpoint 列表。

#### Scenario: 注册请求格式
- **WHEN** Vault 向 Router 发送注册请求
- **THEN** MUST 使用 POST `/api/v1/vault/register`
- **THEN** 请求头 MUST 包含 `X-Service-Token: {service_token}`
- **THEN** 请求体 MUST 为 JSON 格式：
  ```json
  {
    "vaultId": "uuid",
    "endpoints": [
      {"url": "https://...", "type": "tunnel"},
      {"url": "http://192.168.1.100:8300", "type": "lan"}
    ]
  }
  ```

#### Scenario: 注册成功
- **WHEN** Router 返回 200/201
- **THEN** MUST 记录日志 "Vault registered successfully"
- **THEN** MUST 启动心跳循环

#### Scenario: 注册失败 — 认证错误
- **WHEN** Router 返回 401/403
- **THEN** MUST 记录错误日志 "Registration failed: authentication error"
- **THEN** MUST 在 30 秒后重试

#### Scenario: 注册失败 — 网络错误
- **WHEN** 请求超时或连接失败
- **THEN** MUST 记录错误日志 "Registration failed: network error"
- **THEN** MUST 在 30 秒后重试

#### Scenario: 注册失败 — 其他错误
- **WHEN** Router 返回 4xx/5xx（非 401/403）
- **THEN** MUST 记录错误日志 "Registration failed: HTTP {status}"
- **THEN** MUST 在 30 秒后重试

### Requirement: 心跳保活
Vault SHALL 定期向 Router 发送心跳以保持注册状态。

#### Scenario: 心跳间隔
- **WHEN** 注册成功后
- **THEN** MUST 每 2 分钟发送一次心跳
- **THEN** 心跳 = 重新发送完整注册请求（全量覆盖）

#### Scenario: 心跳成功
- **WHEN** 心跳请求返回 200/201
- **THEN** MUST 记录 debug 日志 "Heartbeat sent"
- **THEN** MUST 继续心跳循环

#### Scenario: 心跳失败
- **WHEN** 心跳请求失败（任何原因）
- **THEN** MUST 记录警告日志 "Heartbeat failed"
- **THEN** MUST 在 30 秒后重试注册

### Requirement: VaultRegistrar 生命周期管理
Vault SHALL 使用 VaultRegistrar 类管理注册逻辑。

#### Scenario: 启动 VaultRegistrar
- **WHEN** Vault FastAPI lifespan 启动阶段
- **THEN** MUST 创建 VaultRegistrar 实例
- **THEN** MUST 调用 `start()` 方法启动后台 asyncio Task

#### Scenario: 停止 VaultRegistrar
- **WHEN** Vault FastAPI lifespan 关闭阶段
- **THEN** MUST 调用 VaultRegistrar 的 `stop()` 方法
- **THEN** MUST 等待后台 Task 优雅退出（最多 5 秒）

#### Scenario: 手动触发重新注册
- **WHEN** 外部调用 VaultRegistrar 的 `register()` 方法
- **THEN** MUST 立即发送注册请求
- **THEN** MUST 重置心跳计时器

### Requirement: 启动日志醒目显示
Vault SHALL 在启动日志中醒目显示注册信息。

#### Scenario: 注册成功时的日志格式
- **WHEN** 注册成功
- **THEN** MUST 输出框线格式的日志：
  ```
  ╔══════════════════════════════════════════════════════╗
  ║  Hemory Vault v{version} — Endpoint Registration    ║
  ╠══════════════════════════════════════════════════════╣
  ║  Vault ID:  {vault_id}                              ║
  ║  Router:    {router_url}                            ║
  ║                                                      ║
  ║  Endpoints:                                          ║
  ║    🌐 tunnel  {url}                                  ║
  ║    🏠 lan     {url}                                  ║
  ║    💻 loopback {url}                                 ║
  ║                                                      ║
  ║  Status: ✅ Registered                               ║
  ╚══════════════════════════════════════════════════════╝
  ```
- **THEN** emoji 映射 MUST 为：tunnel=🌐, lan=🏠, loopback=💻

#### Scenario: 注册失败时的日志格式
- **WHEN** 注册失败
- **THEN** MUST 输出框线格式的日志，Status 行显示 `❌ Registration Failed: {reason}`

#### Scenario: 注册禁用时的日志
- **WHEN** `REGISTRATION_ENABLED=false`
- **THEN** MUST 输出简单日志 "Vault endpoint registration disabled"
- **THEN** MUST NOT 输出框线格式

### Requirement: 超时和重试配置
Vault SHALL 为注册请求配置合理的超时和重试策略。

#### Scenario: 请求超时
- **WHEN** 发送注册或心跳请求
- **THEN** 连接超时 MUST 为 5 秒
- **THEN** 读取超时 MUST 为 10 秒

#### Scenario: 重试间隔
- **WHEN** 注册或心跳失败
- **THEN** 首次重试间隔 MUST 为 30 秒
- **THEN** 后续重试 MUST 使用指数退避，最大间隔 5 分钟

#### Scenario: 最大重试次数
- **WHEN** 注册持续失败
- **THEN** MUST NOT 设置最大重试次数（无限重试）
- **THEN** MUST 持续尝试直到成功或 Vault 关闭

### Requirement: 错误处理
Vault SHALL 优雅处理注册过程中的各种错误。

#### Scenario: Router 不可达
- **WHEN** Router URL 无法连接
- **THEN** MUST 记录错误日志但 MUST NOT 阻止 Vault 启动
- **THEN** MUST 继续提供 ingest API 服务

#### Scenario: Service Token 错误
- **WHEN** Router 返回 401/403
- **THEN** MUST 记录错误日志 "Authentication failed, check ROUTER_SERVICE_TOKEN"
- **THEN** MUST 继续重试（可能是 Router 重启导致的临时问题）

#### Scenario: Endpoint URL 格式错误
- **WHEN** 配置的 endpoint URL 格式非法
- **THEN** MUST 在启动时抛出 ValidationError
- **THEN** MUST NOT 启动 Vault（fail-fast）
