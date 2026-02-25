## ADDED Requirements

### Requirement: Wi-Fi Only 上传设置
系统 MUST 支持用户通过 Settings 开关控制是否仅在 Wi-Fi 下自动上传。

#### Scenario: 设置项持久化
- **WHEN** 用户在 AuraSettingsView 中切换 "Wi-Fi Only" 开关
- **THEN** MUST 通过 `@AppStorage("wifiOnlyUpload")` 持久化到 UserDefaults
- **THEN** 默认值 MUST 为 `false`（关闭，即允许蜂窝上传）

#### Scenario: VaultUploader 读取设置
- **WHEN** VaultUploader 需要判断是否允许上传
- **THEN** MUST 通过 `UserDefaults.standard.bool(forKey: "wifiOnlyUpload")` 读取当前设置
- **THEN** MUST 在每次 `processQueue()` 调用时实时读取，不缓存

### Requirement: 网络接口类型检测
VaultUploader MUST 在网络监控中区分计费网络（蜂窝/热点）与非计费网络（Wi-Fi），正确覆盖 watchOS 所有网络路径。

#### Scenario: pathUpdateHandler 更新网络费用类型
- **WHEN** `NWPathMonitor` 的 `pathUpdateHandler` 触发
- **THEN** MUST 通过 `path.isExpensive` 判断当前是否为计费网络（蜂窝或个人热点）
- **THEN** MUST 更新 `@Published isWiFi: Bool`（`!path.isExpensive`）属性供 UI 层使用
- **THEN** MUST 正确覆盖以下场景：Watch 直连 Wi-Fi、蓝牙代理 iPhone Wi-Fi（均为 `isExpensive == false`）、蓝牙代理 iPhone 蜂窝、Watch 直连蜂窝、个人热点（均为 `isExpensive == true`）

#### Scenario: Wi-Fi Only 开启时计费网络视为不可上传
- **WHEN** `wifiOnlyUpload == true` 且当前为计费网络（`isWiFi == false`，即 `path.isExpensive == true`）
- **THEN** `processQueue()` MUST 跳过自动上传
- **THEN** MUST 记录日志 "processQueue skipped — cellular network (Wi-Fi only mode)"

#### Scenario: Wi-Fi Only 关闭时保持现有行为
- **WHEN** `wifiOnlyUpload == false`
- **THEN** 所有网络类型下均允许自动上传
- **THEN** 行为与本次改动前完全一致

### Requirement: 手动上传蜂窝确认
用户手动点击 Upload 按钮时，系统 MUST 在计费网络（蜂窝/热点） + Wi-Fi Only 开启的条件下弹出确认弹窗。

#### Scenario: 非计费网络下手动上传无需确认
- **WHEN** 用户点击 Upload 按钮且 `isWiFi == true`（`path.isExpensive == false`）
- **THEN** MUST 直接执行上传，不弹出确认

#### Scenario: 计费网络 + Wi-Fi Only 关闭时手动上传无需确认
- **WHEN** 用户点击 Upload 按钮且 `wifiOnlyUpload == false`
- **THEN** MUST 直接执行上传，不弹出确认

#### Scenario: 计费网络 + Wi-Fi Only 开启时弹出确认
- **WHEN** 用户点击 Upload 按钮且 `wifiOnlyUpload == true` 且 `isWiFi == false`（`path.isExpensive == true`）
- **THEN** MUST 弹出 `.alert` 确认弹窗
- **THEN** 弹窗文案 MUST 为 "You're on cellular data. Continue uploading?"
- **THEN** 弹窗 MUST 包含 "Continue" 和 "Cancel" 两个按钮

#### Scenario: 用户确认蜂窝上传
- **WHEN** 用户在确认弹窗中点击 "Continue"
- **THEN** MUST 设置 VaultUploader 的 `allowCellularOnce = true`
- **THEN** MUST 立即触发上传队列处理

#### Scenario: 用户取消蜂窝上传
- **WHEN** 用户在确认弹窗中点击 "Cancel"
- **THEN** MUST NOT 触发上传
- **THEN** MUST NOT 修改任何设置

### Requirement: 一次性蜂窝放行标志
VaultUploader MUST 支持临时允许蜂窝上传的一次性标志，不改变持久化设置。

#### Scenario: allowCellularOnce 绕过 Wi-Fi Only 检查
- **WHEN** `allowCellularOnce == true` 且 `wifiOnlyUpload == true` 且当前为计费网络（`path.isExpensive == true`）
- **THEN** `processQueue()` MUST 允许上传（不跳过）

#### Scenario: 队列清空后重置标志
- **WHEN** `processNextItem()` 发现队列为空
- **THEN** MUST 将 `allowCellularOnce` 重置为 `false`

#### Scenario: 网络切换到非计费网络后重置标志
- **WHEN** `pathUpdateHandler` 检测到网络从计费切换为非计费（`isWiFi` 从 `false` 变为 `true`，即 `path.isExpensive` 从 `true` 变为 `false`）
- **THEN** MUST 将 `allowCellularOnce` 重置为 `false`

#### Scenario: App 重启后标志自动失效
- **WHEN** App 重启
- **THEN** `allowCellularOnce` MUST 为 `false`（内存属性，非持久化）

## MODIFIED Requirements

### Requirement: 网络状态监控
系统 MUST 监控网络状态和网络费用类型，网络恢复时根据 Wi-Fi Only 设置决定是否自动处理离线队列。支持 watchOS 所有网络路径：Watch 直连 Wi-Fi、蓝牙代理 iPhone Wi-Fi/蜂窝、Watch 直连蜂窝。

#### Scenario: 监听网络状态变化
- **WHEN** App 运行中
- **THEN** MUST 使用 NWPathMonitor 监听网络状态
- **THEN** MUST 在网络状态变化时更新内部状态
- **THEN** MUST 通过 `path.isExpensive` 更新 `isWiFi` 属性（`isWiFi = !path.isExpensive`）

#### Scenario: 网络恢复时触发队列处理
- **WHEN** 网络从不可用变为可用
- **THEN** MUST 检查 `wifiOnlyUpload` 设置和当前网络费用类型
- **THEN** 若 `wifiOnlyUpload == false` 或 `isWiFi == true`（非计费网络）或 `allowCellularOnce == true`，MUST 延迟 2 秒后开始处理离线队列
- **THEN** 若 `wifiOnlyUpload == true` 且 `isWiFi == false`（计费网络）且 `allowCellularOnce == false`，MUST NOT 触发队列处理
- **THEN** MUST 避免同时处理多个上传任务（串行上传）
