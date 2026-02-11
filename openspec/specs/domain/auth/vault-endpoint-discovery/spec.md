# spec.domain.auth.vault-endpoint-discovery (delta)

> Router 提供 Vault 地址发现能力，客户端登录后动态获取对应的 Vault API 地址

## Actors

| 端 | 职责 |
|----|------|
| **router** | 提供 Vault 地址查询接口，在 JWT 和登录响应中嵌入 vault_url |
| **iosapp** | 登录后从响应或 token 中获取 Vault 地址 |
| **watchapp** | 登录后从响应或 token 中获取 Vault 地址 |

## API Contract

| 接口 | 方法 | 认证 |
|------|------|------|
| `/api/v1/auth/session/vault-endpoint` | GET | Bearer JWT |

## ADDED Requirements

### Requirement: Vault Endpoint 查询接口
Router SHALL 提供 HTTP 接口供客户端查询当前用户对应的 Vault API 地址。

#### Scenario: 查询成功
- **WHEN** 已认证客户端发送 GET `/api/v1/auth/session/vault-endpoint`
- **THEN** router MUST 返回 200，响应体包含 `vault_endpoint`（string）
- **THEN** `vault_endpoint` 值 MUST 来自 Router 配置的 `default_vault_url`

#### Scenario: 未认证请求
- **WHEN** 请求未携带有效的 Bearer JWT
- **THEN** router MUST 返回 401

#### Scenario: 响应格式
- **WHEN** 查询成功
- **THEN** 响应 MUST 为 JSON 格式：`{ "vaultEndpoint": "https://..." }`
- **THEN** 字段名 MUST 使用 camelCase（与现有 API 风格一致）

### Requirement: JWT Claims 嵌入 vault_url
Router SHALL 在签发 access token 时将 Vault 地址写入 JWT claims。

#### Scenario: 登录时嵌入
- **WHEN** Router 签发 access token（登录或刷新）
- **THEN** JWT payload MUST 包含 `vault_url` claim
- **THEN** `vault_url` 值 MUST 来自 Router 配置的 `default_vault_url`

#### Scenario: Token 刷新时更新
- **WHEN** Router 通过 refresh 签发新 access token
- **THEN** 新 token 的 `vault_url` MUST 反映当前 Router 配置值
- **THEN** 如果配置已变更，新 token MUST 携带更新后的 vault_url

### Requirement: 登录响应嵌入 vault_endpoint
Router SHALL 在登录成功响应中包含 vault_endpoint 字段。

#### Scenario: Apple Login 响应
- **WHEN** POST `/api/v1/auth/apple-login` 成功
- **THEN** 响应 MUST 包含 `vault_endpoint` 字段（string）
- **THEN** 值 MUST 与 JWT claims 中的 `vault_url` 一致

#### Scenario: Token Refresh 响应
- **WHEN** POST `/api/v1/auth/refresh` 成功
- **THEN** 响应 MUST 包含 `vault_endpoint` 字段（string）

#### Scenario: 向后兼容
- **WHEN** 旧版客户端收到包含 `vault_endpoint` 的响应
- **THEN** 旧客户端 MUST 能正常解析（忽略未知字段）
- **THEN** 旧客户端功能 MUST NOT 受影响

### Requirement: Router Vault URL 配置
Router SHALL 通过配置管理默认 Vault URL。

#### Scenario: 环境变量配置
- **WHEN** Router 启动
- **THEN** MUST 从环境变量 `DEFAULT_VAULT_URL` 读取 Vault 地址
- **THEN** 未配置时 MUST 使用默认值 `https://hemory.net`

#### Scenario: 配置验证
- **WHEN** `DEFAULT_VAULT_URL` 已配置
- **THEN** 值 MUST 为合法的 HTTPS URL（生产环境）
- **THEN** 值 MUST NOT 以 `/` 结尾（避免路径拼接问题）
