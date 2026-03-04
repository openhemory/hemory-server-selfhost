# spec.local.router.inf_user-vault-binding (delta)

> Router 持久化存储用户与 Vault 的绑定关系，提供绑定和查询 API

## ADDED Requirements

### Requirement: 绑定数据持久化存储
Router SHALL 使用 Redis + SQLite 双写存储用户-Vault 绑定关系。

#### Scenario: Redis 存储结构
- **WHEN** 存储绑定关系
- **THEN** Key MUST 为 `user_vault_binding:{user_id}`
- **THEN** MUST 使用 Redis Hash 类型
- **THEN** Hash MUST 包含字段：`vault_id`（string）、`bound_at`（ISO 8601）、`source`（string: self_hosted | saas）、`vault_name`（string，可为空）
- **THEN** MUST 不设 TTL（永久保存）

#### Scenario: SQLite 持久化
- **WHEN** 存储绑定关系
- **THEN** MUST 同时写入 SQLite 数据库文件
- **THEN** SQLite 文件路径 MUST 为 `{router_data_dir}/bindings.db`（默认 `./data/bindings.db`）
- **THEN** 表结构 MUST 为：
  ```sql
  CREATE TABLE IF NOT EXISTS user_vault_binding (
      user_id    TEXT PRIMARY KEY,
      vault_id   TEXT NOT NULL,
      bound_at   TEXT NOT NULL,
      source     TEXT NOT NULL,
      vault_name TEXT
  );
  ```

#### Scenario: 启动时恢复
- **WHEN** Router 启动
- **THEN** MUST 从 SQLite 读取所有绑定记录并写入 Redis
- **THEN** 如果 Redis 中已存在某条记录，MUST 跳过（不覆盖）
- **THEN** MUST 记录 INFO 日志：恢复了多少条绑定记录

#### Scenario: 双写一致性
- **WHEN** 创建绑定关系
- **THEN** MUST 先写 SQLite，再写 Redis
- **THEN** SQLite 写入失败时 MUST 返回错误，不写 Redis
- **THEN** Redis 写入失败时 MUST 记录 ERROR 日志，但不回滚 SQLite（下次启动会恢复）

### Requirement: 绑定 API — 扫码绑定自部署 Vault
Router SHALL 提供 API 供 iOS App 扫码后绑定自部署 Vault。

#### Scenario: 绑定请求格式
- **WHEN** iOS App 调用 `POST /api/v1/vault/bind`
- **THEN** 请求 MUST 携带 Bearer JWT（已认证用户）
- **THEN** 请求体 MUST 为 JSON：
  ```json
  {
    "vault_id": "uuid-xxx",
    "claim_token": "yyy",
    "source": "self_hosted"
  }
  ```

#### Scenario: 绑定成功 — 自部署 Vault
- **WHEN** source 为 `self_hosted` 且 claim_token 有效
- **THEN** Router MUST 通过 vault registry 查找该 vault_id 的 endpoint
- **THEN** Router MUST 调用 Vault 的 `POST /claim/verify`（携带 `X-Service-Token`）验证 claim_token
- **THEN** Vault 返回 `{"valid": true}` 时，Router MUST 创建绑定关系
- **THEN** Router MUST 返回 201：
  ```json
  {
    "bound": true,
    "vault_id": "uuid-xxx",
    "vault_name": "Hemory Vault",
    "source": "self_hosted"
  }
  ```

#### Scenario: 绑定失败 — Vault 未注册（离线）
- **WHEN** vault_id 在 Redis vault registry 中不存在
- **THEN** Router MUST 返回 404：`{"error": "VAULT_NOT_FOUND", "message": "Vault is not online or not registered"}`

#### Scenario: 绑定失败 — claim token 无效
- **WHEN** Vault 的 `/claim/verify` 返回 `{"valid": false}`
- **THEN** Router MUST 返回 403：`{"error": "INVALID_CLAIM_TOKEN", "message": "Claim token is invalid or expired"}`

#### Scenario: 绑定失败 — Vault 回调超时
- **WHEN** Router 调用 Vault `/claim/verify` 超时（5 秒）
- **THEN** Router MUST 返回 502：`{"error": "VAULT_UNREACHABLE", "message": "Failed to verify claim with vault"}`

#### Scenario: 绑定失败 — 用户已绑定
- **WHEN** 用户已有绑定关系
- **THEN** Router MUST 返回 409：`{"error": "ALREADY_BOUND", "message": "User is already bound to a vault"}`

### Requirement: 绑定 API — SaaS 自动分配
Router SHALL 支持 SaaS 模式自动分配 Vault。

#### Scenario: SaaS 绑定请求
- **WHEN** iOS App 调用 `POST /api/v1/vault/bind`
- **THEN** 请求体 MUST 为 JSON：`{"source": "saas"}`

#### Scenario: SaaS 绑定成功
- **WHEN** source 为 `saas`
- **THEN** Router MUST 使用 `default_vault_url` 配置值作为 SaaS vault
- **THEN** Router MUST 从 vault registry 中查找匹配的 vault_id（如有注册）
- **THEN** 如果无匹配注册，MUST 使用固定 vault_id `saas-default`
- **THEN** Router MUST 创建绑定关系并返回 201

#### Scenario: SaaS 绑定失败 — 用户已绑定
- **WHEN** 用户已有绑定关系
- **THEN** Router MUST 返回 409：`{"error": "ALREADY_BOUND"}`

### Requirement: 绑定查询 API
Router SHALL 提供 API 查询当前用户的绑定状态。

#### Scenario: 查询请求
- **WHEN** 已认证用户调用 `GET /api/v1/vault/binding`
- **THEN** 请求 MUST 携带 Bearer JWT

#### Scenario: 已绑定
- **WHEN** 用户有绑定关系
- **THEN** Router MUST 返回 200：
  ```json
  {
    "bound": true,
    "vault_id": "uuid-xxx",
    "vault_name": "Hemory Vault",
    "source": "self_hosted",
    "bound_at": "2026-02-24T10:00:00Z"
  }
  ```

#### Scenario: 未绑定
- **WHEN** 用户无绑定关系
- **THEN** Router MUST 返回 200：`{"bound": false}`

### Requirement: 用户感知的 Vault 路由
Router SHALL 根据用户绑定关系路由到对应的 Vault。

#### Scenario: 查找用户绑定的 Vault URL
- **WHEN** 调用 `get_vault_url_for_user(user_id)`
- **THEN** MUST 先查 Redis `user_vault_binding:{user_id}` 获取 `vault_id`
- **THEN** MUST 再查 Redis `vault_registry:{vault_id}` 获取 endpoints
- **THEN** MUST 从 endpoints 中选择首选 URL（优先 tunnel 类型）
- **THEN** 返回 `(vault_url, fallback_url, is_bound)`

#### Scenario: 用户已绑定但 Vault 离线
- **WHEN** 用户有绑定关系但 vault_id 不在 vault registry 中
- **THEN** MUST 返回 `(None, fallback_url, True)`
- **THEN** 调用方 MUST 使用 fallback_url 并标记 vault 离线

#### Scenario: 用户未绑定
- **WHEN** 用户无绑定关系
- **THEN** MUST 返回 `(None, fallback_url, False)`

### Requirement: 绑定相关日志
Router SHALL 记录绑定操作的关键事件。

#### Scenario: 绑定成功日志
- **WHEN** 绑定创建成功
- **THEN** MUST 记录 INFO 日志：`Vault binding created: user_id={id}, vault_id={id}, source={source}`

#### Scenario: 绑定失败日志
- **WHEN** 绑定失败
- **THEN** MUST 记录 WARNING 日志，包含失败原因

#### Scenario: 启动恢复日志
- **WHEN** 启动时从 SQLite 恢复绑定
- **THEN** MUST 记录 INFO 日志：`Restored {count} vault bindings from SQLite`
