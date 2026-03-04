# spec.domain.auth.vault-endpoint-discovery

> Router 提供 Vault 地址发现能力，客户端登录后根据用户绑定关系动态获取对应的 Vault endpoint 列表

## Actors

| 端 | 职责 |
|----|------|
| **router** | 提供 Vault endpoint 查询接口，根据用户绑定关系路由，在 JWT 和登录响应中嵌入 vault_url |
| **iosapp** | 登录后从响应或 token 中获取 Vault 地址，查询 endpoint 列表择优选择 |
| **watchapp** | 登录后从响应或 token 中获取 Vault 地址，查询 endpoint 列表择优选择 |

## API Contract

| 接口 | 方法 | 认证 |
|------|------|------|
| `/api/v1/auth/session/vault-endpoint` | GET | Bearer JWT |

## Requirements

### Requirement: Vault Endpoint 查询接口
Router SHALL 提供 HTTP 接口供客户端查询当前用户对应的 Vault endpoint 列表。

#### Scenario: 查询成功 — 用户已绑定且 Vault 在线
- **WHEN** 已认证客户端发送 GET `/api/v1/auth/session/vault-endpoint`
- **THEN** Router MUST 先查询 `user_vault_binding:{user_id}` 获取绑定的 `vault_id`
- **THEN** Router MUST 使用绑定的 `vault_id` 查询 vault registry 获取 endpoints
- **THEN** 响应体 MUST 包含 `endpoints` 数组（来自绑定的 vault 的 registry）
- **THEN** 每个 endpoint MUST 包含 `url`（string）、`type`（string）、`healthy`（bool|null）
- **THEN** 响应体 MUST 包含 `vaultId`（string）
- **THEN** 响应体 MUST 包含 `registeredAt`（ISO 8601 string）
- **THEN** 响应体 MUST 包含 `fallbackUrl`（string，来自 `default_vault_url` 配置）
- **THEN** 响应体 MUST 包含 `bound`（bool，值为 `true`）

#### Scenario: 查询成功 — 用户已绑定但 Vault 离线
- **WHEN** 已认证客户端查询且用户有绑定但 vault_id 不在 registry 中
- **THEN** Router MUST 返回 200
- **THEN** `endpoints` MUST 为空数组
- **THEN** `vaultId` MUST 为绑定的 vault_id
- **THEN** `bound` MUST 为 `true`
- **THEN** `fallbackUrl` MUST 包含 `default_vault_url` 配置值

#### Scenario: 查询成功 — 用户未绑定
- **WHEN** 已认证客户端查询但用户无绑定关系
- **THEN** Router MUST 返回 200
- **THEN** `endpoints` MUST 为空数组
- **THEN** `vaultId` MUST 为 null
- **THEN** `bound` MUST 为 `false`
- **THEN** `fallbackUrl` MUST 包含 `default_vault_url` 配置值

#### Scenario: 未认证请求
- **WHEN** 请求未携带有效的 Bearer JWT
- **THEN** Router MUST 返回 401

#### Scenario: 响应格式
- **WHEN** 查询成功
- **THEN** 响应 MUST 为 JSON 格式：
  ```json
  {
    "vaultId": "a1b2c3d4-...",
    "endpoints": [
      {"url": "https://vault.example.com:8443", "type": "tunnel", "healthy": true},
      {"url": "http://192.168.1.100:8300", "type": "lan", "healthy": null}
    ],
    "registeredAt": "2026-02-17T10:00:00Z",
    "fallbackUrl": "https://hemory.net",
    "bound": true
  }
  ```
- **THEN** 字段名 MUST 使用 camelCase（与现有 API 风格一致）

### Requirement: 登录响应嵌入 vault_endpoint
Router SHALL 在登录成功响应中根据用户绑定关系返回对应的 vault_endpoint。

#### Scenario: Apple Login 响应 — 用户已绑定
- **WHEN** POST `/api/v1/auth/apple-login` 成功且用户有绑定关系
- **THEN** 响应 MUST 包含 `vault_endpoint` 字段（string），值为绑定 Vault 的首选 endpoint URL
- **THEN** 响应 MUST 包含 `bound` 字段（bool），值为 `true`
- **THEN** 首选 URL 选择逻辑：优先 tunnel 类型，其次 lan，最后 loopback
- **THEN** 如果绑定的 Vault 离线（不在 registry），MUST 使用 `default_vault_url` 作为 vault_endpoint

#### Scenario: Apple Login 响应 — 用户未绑定
- **WHEN** POST `/api/v1/auth/apple-login` 成功且用户无绑定关系
- **THEN** 响应 MUST 包含 `vault_endpoint` 字段（string），值为 `default_vault_url`
- **THEN** 响应 MUST 包含 `bound` 字段（bool），值为 `false`

#### Scenario: Token Refresh 响应
- **WHEN** POST `/api/v1/auth/refresh` 成功
- **THEN** 响应 MUST 包含 `vault_endpoint` 和 `bound` 字段
- **THEN** 值选择逻辑与 Apple Login 响应一致

#### Scenario: 向后兼容
- **WHEN** 旧版客户端收到响应
- **THEN** 旧客户端 MUST 能正常使用 `vault_endpoint` 字段（string 类型不变）
- **THEN** 旧客户端 MUST 忽略未知的 `bound` 字段

### Requirement: JWT Claims 嵌入 vault_url
Router SHALL 在签发 access token 时将用户绑定的 Vault 地址写入 JWT claims。

#### Scenario: 已绑定用户签发 token
- **WHEN** Router 为已绑定用户签发 access token
- **THEN** JWT payload MUST 包含 `vault_url` claim，值为绑定 Vault 的首选 endpoint URL
- **THEN** 如果绑定的 Vault 离线，MUST 使用 `default_vault_url`

#### Scenario: 未绑定用户签发 token
- **WHEN** Router 为未绑定用户签发 access token
- **THEN** JWT payload MUST 包含 `vault_url` claim，值为 `default_vault_url`

#### Scenario: Token 刷新时更新
- **WHEN** Router 通过 refresh 签发新 access token
- **THEN** 新 token 的 `vault_url` MUST 反映当前绑定状态和 Vault 注册状态

### Requirement: Router Vault URL 配置
Router SHALL 通过配置管理默认 Vault URL 作为 fallback。

#### Scenario: 环境变量配置
- **WHEN** Router 启动
- **THEN** MUST 从环境变量 `DEFAULT_VAULT_URL` 读取 Vault 地址
- **THEN** 未配置时 MUST 使用默认值 `https://hemory.net`

#### Scenario: Fallback 行为
- **WHEN** 用户未绑定或绑定的 Vault 离线
- **THEN** `default_vault_url` MUST 作为 fallback 返回给客户端
- **THEN** 客户端 MUST 能使用 fallback URL 正常工作
