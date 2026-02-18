# spec.domain.auth.vault-endpoint-discovery

> Router 提供 Vault 地址发现能力，客户端登录后动态获取对应的 Vault endpoint 列表

## Actors

| 端 | 职责 |
|----|------|
| **router** | 提供 Vault endpoint 查询接口，在 JWT 和登录响应中嵌入 vault_url |
| **iosapp** | 登录后从响应或 token 中获取 Vault 地址，查询 endpoint 列表择优选择 |
| **watchapp** | 登录后从响应或 token 中获取 Vault 地址，查询 endpoint 列表择优选择 |

## API Contract

| 接口 | 方法 | 认证 |
|------|------|------|
| `/api/v1/auth/session/vault-endpoint` | GET | Bearer JWT |

## Requirements

### Requirement: Vault Endpoint 查询接口
Router SHALL 提供 HTTP 接口供客户端查询当前用户对应的 Vault endpoint 列表。

#### Scenario: 查询成功 — 有注册 Vault
- **WHEN** 已认证客户端发送 GET `/api/v1/auth/session/vault-endpoint`
- **THEN** Router MUST 返回 200
- **THEN** 响应体 MUST 包含 `endpoints` 数组（来自 vault registry）
- **THEN** 每个 endpoint MUST 包含 `url`（string）、`type`（string）、`healthy`（bool|null）
- **THEN** 响应体 MUST 包含 `vaultId`（string）
- **THEN** 响应体 MUST 包含 `registeredAt`（ISO 8601 string）
- **THEN** 响应体 MUST 包含 `fallbackUrl`（string，来自 `default_vault_url` 配置）

#### Scenario: 查询成功 — 无注册 Vault
- **WHEN** 已认证客户端查询但无 Vault 注册
- **THEN** Router MUST 返回 200
- **THEN** `endpoints` MUST 为空数组
- **THEN** `vaultId` MUST 为 null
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
    "fallbackUrl": "https://hemory.net"
  }
  ```
- **THEN** 字段名 MUST 使用 camelCase（与现有 API 风格一致）

#### Scenario: 多 Vault 实例
- **WHEN** 有多个 Vault 注册
- **THEN** Router MUST 返回第一个注册的 Vault 的 endpoint 列表
- **THEN** 未来可扩展为用户级别的 Vault 绑定（当前阶段不实现）

### Requirement: 登录响应嵌入 vault_endpoint
Router SHALL 在登录成功响应中保留 vault_endpoint 字段以向后兼容。

#### Scenario: Apple Login 响应
- **WHEN** POST `/api/v1/auth/apple-login` 成功
- **THEN** 响应 MUST 包含 `vault_endpoint` 字段（string）
- **THEN** 值 MUST 为已注册 Vault 的第一个 tunnel 类型 endpoint URL
- **THEN** 如果无 tunnel 类型，MUST 使用第一个 endpoint URL
- **THEN** 如果无注册 Vault，MUST 使用 `default_vault_url` 配置值

#### Scenario: Token Refresh 响应
- **WHEN** POST `/api/v1/auth/refresh` 成功
- **THEN** 响应 MUST 包含 `vault_endpoint` 字段（string）
- **THEN** 值选择逻辑与 Apple Login 响应一致

#### Scenario: 向后兼容
- **WHEN** 旧版客户端收到响应
- **THEN** 旧客户端 MUST 能正常使用 `vault_endpoint` 字段（string 类型不变）
- **THEN** 旧客户端 MUST 忽略未知的新字段

### Requirement: JWT Claims 嵌入 vault_url
Router SHALL 在签发 access token 时将 Vault 地址写入 JWT claims。

#### Scenario: 登录时嵌入
- **WHEN** Router 签发 access token（登录或刷新）
- **THEN** JWT payload MUST 包含 `vault_url` claim
- **THEN** `vault_url` 值 MUST 为已注册 Vault 的首选 endpoint URL（优先 tunnel 类型）
- **THEN** 如果无注册 Vault，MUST 使用 `default_vault_url` 配置值

#### Scenario: Token 刷新时更新
- **WHEN** Router 通过 refresh 签发新 access token
- **THEN** 新 token 的 `vault_url` MUST 反映当前注册状态
- **THEN** 如果 Vault 注册信息已变更，新 token MUST 携带更新后的 vault_url

### Requirement: Router Vault URL 配置
Router SHALL 通过配置管理默认 Vault URL 作为 fallback。

#### Scenario: 环境变量配置
- **WHEN** Router 启动
- **THEN** MUST 从环境变量 `DEFAULT_VAULT_URL` 读取 Vault 地址
- **THEN** 未配置时 MUST 使用默认值 `https://hemory.net`

#### Scenario: Fallback 行为
- **WHEN** 无 Vault 注册或所有 endpoint 不可达
- **THEN** `default_vault_url` MUST 作为 fallback 返回给客户端
- **THEN** 客户端 MUST 能使用 fallback URL 正常工作
