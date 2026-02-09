# spec.local.watchapp.inf_token-storage

> Watch App Keychain 服务：安全存储 access_token 和 refresh_token

## Actors

| 端 | 职责 |
|----|------|
| **watchapp** | 使用 Keychain 安全存储和读取认证 token |

## ADDED Requirements

### Requirement: Keychain Token 存储
Watch App SHALL 使用 Keychain 安全存储 JWT access token 和 opaque refresh token。

#### Scenario: 保存 access token
- **WHEN** 登录成功或 token 刷新成功
- **THEN** App MUST 将 access_token 存储到 Keychain
- **THEN** Keychain item MUST 使用 service = `"app.hemory.watch"`、account = `"jwt_access_token"`
- **THEN** Keychain item MUST 设置 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`

#### Scenario: 保存 refresh token
- **WHEN** 登录成功或 token 刷新成功
- **THEN** App MUST 将 refresh_token 存储到 Keychain
- **THEN** Keychain item MUST 使用 service = `"app.hemory.watch"`、account = `"jwt_refresh_token"`
- **THEN** Keychain item MUST 设置 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`

#### Scenario: 保存用户数据
- **WHEN** 登录成功
- **THEN** App MUST 将 User 对象（JSON 编码）存储到 Keychain
- **THEN** Keychain item MUST 使用 service = `"app.hemory.watch"`、account = `"user_data"`

### Requirement: Keychain Token 读取
Watch App SHALL 能从 Keychain 读取已存储的 token。

#### Scenario: 读取 access token
- **WHEN** App 需要调用后端 API
- **THEN** App MUST 从 Keychain 读取 access_token
- **THEN** 如果 Keychain 中无 access_token MUST 返回 nil

#### Scenario: 读取 refresh token
- **WHEN** access token 过期需要刷新
- **THEN** App MUST 从 Keychain 读取 refresh_token
- **THEN** 如果 Keychain 中无 refresh_token MUST 返回 nil

#### Scenario: 读取用户数据
- **WHEN** App 需要显示用户信息
- **THEN** App MUST 从 Keychain 读取并解码 User 对象
- **THEN** 如果 Keychain 中无用户数据 MUST 返回 nil

### Requirement: Keychain Token 清空
Watch App SHALL 能清空所有认证数据。

#### Scenario: 清空所有认证数据
- **WHEN** 用户登出或 token 失效
- **THEN** App MUST 删除 Keychain 中的 access_token
- **THEN** App MUST 删除 Keychain 中的 refresh_token
- **THEN** App MUST 删除 Keychain 中的 user_data
- **THEN** 删除操作 MUST 为幂等（item 不存在时不报错）

### Requirement: Keychain 错误处理
Watch App SHALL 优雅处理 Keychain 操作失败。

#### Scenario: 保存失败
- **WHEN** Keychain 保存操作返回非 `errSecSuccess` 状态
- **THEN** App MUST 抛出 `KeychainError.saveFailed(OSStatus)`
- **THEN** 调用方 MUST 处理错误（不静默忽略）

#### Scenario: 读取失败
- **WHEN** Keychain 读取操作返回非 `errSecSuccess` 且非 `errSecItemNotFound` 状态
- **THEN** App MUST 抛出 `KeychainError.loadFailed(OSStatus)`
