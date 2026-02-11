# spec.local.iosapp.app_auth-lifecycle (delta)

> iOS App 登录成功后从响应中获取并缓存 Vault 地址

## ADDED Requirements

### Requirement: Vault Endpoint 缓存
iOS App SHALL 在登录成功后从响应中获取并缓存 Vault 地址。

#### Scenario: 登录时缓存 vault_endpoint
- **WHEN** 登录成功获得 TokenResponse
- **THEN** App MUST 从响应中读取 `vault_endpoint` 字段
- **THEN** App MUST 将 vault_endpoint 存储到 Keychain（与 access_token 一起）
- **THEN** 如果响应中无 `vault_endpoint` 字段（旧版 Router），App MUST 使用编译时默认值 `https://hemory.net`

#### Scenario: Token 刷新时更新 vault_endpoint
- **WHEN** Token 刷新成功获得新 TokenResponse
- **THEN** App MUST 从响应中读取 `vault_endpoint` 字段
- **THEN** App MUST 更新 Keychain 中的 vault_endpoint

#### Scenario: 登出时清空 vault_endpoint
- **WHEN** 触发登出（手动或 401）
- **THEN** App MUST 清空 Keychain 中的 vault_endpoint

### Requirement: Vault API 调用使用动态地址
iOS App SHALL 使用缓存的 vault_endpoint 替代硬编码地址。

#### Scenario: 获取 Vault 地址
- **WHEN** App 需要调用 Vault API
- **THEN** App MUST 从 Keychain 读取 vault_endpoint
- **THEN** 如果 vault_endpoint 为空，App MUST 使用编译时默认值 `https://hemory.net`

#### Scenario: Fallback 机制
- **WHEN** Keychain 中无 vault_endpoint（如旧版本升级）
- **THEN** App MUST 使用编译时默认值
- **THEN** App MUST 在下次登录/刷新后更新为动态值
