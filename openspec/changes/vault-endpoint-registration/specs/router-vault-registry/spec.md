# spec.local.router.app_vault-registry

> Router 接收并管理 Vault 注册信息，提供 endpoint 查询和健康探测能力

## Purpose

Router 作为中心化的服务发现节点，接收来自多个 Vault 实例的 endpoint 注册请求，存储在 Redis 中（带 TTL），并提供查询接口供客户端获取 endpoint 列表。Router 可主动探测 endpoint 健康状态，帮助客户端择优选择。

## ADDED Requirements

### Requirement: Vault 注册 API
Router SHALL 提供 HTTP 接口接收 Vault 注册请求。

#### Scenario: 注册请求格式
- **WHEN** Vault 发送 POST `/api/v1/vault/register`
- **THEN** 请求头 MUST 包含 `X-Service-Token`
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
- **THEN** `vaultId` MUST 为非空字符串
- **THEN** `endpoints` MUST 为非空数组
- **THEN** 每个 endpoint MUST 包含 `url`（string）和 `type`（enum: tunnel/lan/loopback）

#### Scenario: 注册成功
- **WHEN** 请求格式合法且认证通过
- **THEN** Router MUST 返回 201
- **THEN** 响应体 MUST 为 JSON：`{"message": "Vault registered", "vaultId": "..."}`
- **THEN** MUST 将注册信息存储到 Redis

#### Scenario: 认证失败 — 缺少 Service Token
- **WHEN** 请求头缺少 `X-Service-Token`
- **THEN** Router MUST 返回 401
- **THEN** 响应体 MUST 包含 `{"error": "MISSING_SERVICE_TOKEN"}`

#### Scenario: 认证失败 — Service Token 错误
- **WHEN** `X-Service-Token` 与 Router 配置的 `service_token` 不匹配
- **THEN** Router MUST 返回 403
- **THEN** 响应体 MUST 包含 `{"error": "INVALID_SERVICE_TOKEN"}`

#### Scenario: 请求格式错误
- **WHEN** 请求体缺少必填字段或格式非法
- **THEN** Router MUST 返回 422
- **THEN** 响应体 MUST 包含详细的验证错误信息

#### Scenario: Service Token 未配置
- **WHEN** Router 配置的 `service_token` 为空
- **THEN** Router MUST 跳过认证检查，接受所有注册请求

### Requirement: Redis 存储结构
Router SHALL 使用 Redis Hash 存储 Vault 注册信息。

#### Scenario: Redis Key 格式
- **WHEN** 存储 Vault 注册信息
- **THEN** Key MUST 为 `vault_registry:{vaultId}`
- **THEN** MUST 使用 Redis Hash 类型

#### Scenario: Hash 字段
- **WHEN** 存储注册信息
- **THEN** Hash MUST 包含以下字段：
  - `vault_id`: string
  - `endpoints`: JSON 字符串（数组）
  - `registered_at`: ISO 8601 时间戳
  - `last_heartbeat_at`: ISO 8601 时间戳

#### Scenario: TTL 设置
- **WHEN** 存储或更新注册信息
- **THEN** MUST 设置 TTL 为 5 分钟（300 秒）
- **THEN** 每次心跳 MUST 刷新 TTL

#### Scenario: 全量覆盖
- **WHEN** 收到同一 vaultId 的注册请求
- **THEN** MUST 全量覆盖 endpoints 列表
- **THEN** MUST 更新 `last_heartbeat_at` 时间戳

### Requirement: Vault 注册信息查询
Router SHALL 提供内部接口查询已注册的 Vault 信息。

#### Scenario: 查询单个 Vault
- **WHEN** 调用 `RedisService.get_vault_registry(vault_id)`
- **THEN** MUST 返回 Vault 注册信息（dict）或 None（不存在）
- **THEN** 返回的 dict MUST 包含 `vault_id`, `endpoints`, `registered_at`, `last_heartbeat_at`

#### Scenario: 查询所有 Vault
- **WHEN** 调用 `RedisService.list_vault_registries()`
- **THEN** MUST 返回所有已注册 Vault 的列表
- **THEN** MUST 扫描 `vault_registry:*` 模式的 Key

#### Scenario: 过期自动清理
- **WHEN** Vault 停止心跳超过 5 分钟
- **THEN** Redis MUST 自动删除对应的 Key（TTL 过期）
- **THEN** 后续查询 MUST 返回 None

### Requirement: Endpoint 健康探测
Router SHALL 主动探测 Vault endpoint 的健康状态。

#### Scenario: 探测触发时机
- **WHEN** 客户端查询 vault endpoint 列表
- **THEN** Router MUST 对每个 endpoint 异步发起健康探测
- **THEN** MUST NOT 阻塞查询响应（探测结果可能为 null）

#### Scenario: 探测请求
- **WHEN** 探测 endpoint 健康状态
- **THEN** MUST 发送 GET `{endpoint_url}/health`
- **THEN** 连接超时 MUST 为 2 秒
- **THEN** 读取超时 MUST 为 2 秒

#### Scenario: 探测成功
- **WHEN** 健康探测返回 200 且响应体包含 `{"status": "healthy"}`
- **THEN** MUST 标记 endpoint 为 `healthy: true`
- **THEN** MUST 缓存结果 30 秒

#### Scenario: 探测失败
- **WHEN** 健康探测超时或返回非 200
- **THEN** MUST 标记 endpoint 为 `healthy: false`
- **THEN** MUST 缓存结果 30 秒

#### Scenario: 探测未完成
- **WHEN** 查询时探测尚未完成
- **THEN** MUST 返回 `healthy: null`

#### Scenario: 缓存 Key 格式
- **WHEN** 缓存健康探测结果
- **THEN** Redis Key MUST 为 `vault_health:{vault_id}:{endpoint_url_hash}`
- **THEN** Value MUST 为 `true` 或 `false`（string）
- **THEN** TTL MUST 为 30 秒

### Requirement: Service Token 配置
Router SHALL 通过配置管理 Vault 注册的 service token。

#### Scenario: 环境变量配置
- **WHEN** Router 启动
- **THEN** MUST 从环境变量 `SERVICE_TOKEN` 读取 service token
- **THEN** 未配置时 MUST 使用空字符串（禁用认证）

#### Scenario: 配置验证
- **WHEN** `SERVICE_TOKEN` 已配置
- **THEN** 值 MUST 为非空字符串
- **THEN** 长度 SHOULD 至少 32 字符（安全建议）

### Requirement: 日志记录
Router SHALL 记录 Vault 注册相关的关键事件。

#### Scenario: 注册成功日志
- **WHEN** Vault 注册成功
- **THEN** MUST 记录 INFO 日志：`Vault registered: vault_id={id}, endpoints={count}`

#### Scenario: 认证失败日志
- **WHEN** Service Token 认证失败
- **THEN** MUST 记录 WARNING 日志：`Vault registration auth failed: vault_id={id}`

#### Scenario: 心跳日志
- **WHEN** 收到心跳请求
- **THEN** MUST 记录 DEBUG 日志：`Vault heartbeat: vault_id={id}`

#### Scenario: 健康探测日志
- **WHEN** 健康探测完成
- **THEN** MUST 记录 DEBUG 日志：`Vault health check: endpoint={url}, healthy={result}`

### Requirement: 错误处理
Router SHALL 优雅处理注册过程中的各种错误。

#### Scenario: Redis 不可用
- **WHEN** Redis 连接失败
- **THEN** Router MUST 返回 503
- **THEN** 响应体 MUST 包含 `{"error": "SERVICE_UNAVAILABLE"}`

#### Scenario: 重复 vaultId
- **WHEN** 收到相同 vaultId 的注册请求
- **THEN** MUST 全量覆盖旧数据（不视为错误）
- **THEN** MUST 返回 201

#### Scenario: 非法 endpoint URL
- **WHEN** endpoint URL 格式非法（非 HTTP/HTTPS）
- **THEN** Router MUST 返回 422
- **THEN** 响应体 MUST 包含详细的验证错误

### Requirement: API 路由注册
Router SHALL 将 Vault 注册 API 注册到 FastAPI 路由。

#### Scenario: 路由路径
- **WHEN** Router 启动
- **THEN** MUST 注册路由 `POST /api/v1/vault/register`
- **THEN** MUST 归属 `vault` 或 `auth` 子域（根据 DDD 划分）

#### Scenario: 路由标签
- **WHEN** 定义路由
- **THEN** MUST 使用 tag `["Vault Registry"]`
- **THEN** MUST 提供 OpenAPI 文档描述

### Requirement: 并发安全
Router SHALL 确保并发注册请求的数据一致性。

#### Scenario: 并发注册同一 Vault
- **WHEN** 同一 vaultId 的多个注册请求并发到达
- **THEN** Redis HSET 操作 MUST 保证原子性
- **THEN** 最后完成的请求 MUST 覆盖之前的数据

#### Scenario: 并发健康探测
- **WHEN** 多个客户端同时查询触发健康探测
- **THEN** MUST 使用缓存避免重复探测
- **THEN** 同一 endpoint 在 30 秒内 MUST 只探测一次
