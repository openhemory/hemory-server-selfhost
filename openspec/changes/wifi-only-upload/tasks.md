## 1. VaultUploader 网络类型检测

- [x] 1.1 新增 `@Published isWiFi: Bool = false` 属性
- [x] 1.2 新增 `allowCellularOnce: Bool = false` 内存属性（非 @Published）
- [x] 1.3 在 `startNetworkMonitoring()` 的 `pathUpdateHandler` 中，通过 `path.usesInterfaceType(.wifi)` 更新 `isWiFi`
- [x] 1.4 在 `pathUpdateHandler` 中，当 `isWiFi` 从 `false` 变为 `true` 时重置 `allowCellularOnce = false`

## 2. VaultUploader 上传队列 Wi-Fi Only 控制

- [x] 2.1 在 `processQueue()` 中读取 `UserDefaults.standard.bool(forKey: "wifiOnlyUpload")`，若为 `true` 且 `isWiFi == false` 且 `allowCellularOnce == false`，跳过并记录日志
- [x] 2.2 在 `pathUpdateHandler` 网络恢复分支中，增加 Wi-Fi Only + 网络类型判断，仅满足条件时触发 `processQueue()`
- [x] 2.3 在 `processNextItem()` 队列清空时重置 `allowCellularOnce = false`

## 3. AuraSettingsView 新增 Wi-Fi Only 开关

- [x] 3.1 在 AuraSettingsView 中新增 `@AppStorage("wifiOnlyUpload") private var wifiOnlyUpload = false`
- [x] 3.2 在 Auto Resume Toggle 下方添加 `AuraSettingsToggle(label: "Wi-Fi Only", sublabel: "Only auto-upload over Wi-Fi", isOn: $wifiOnlyUpload)`

## 4. MemoriesListView 蜂窝确认弹窗

- [x] 4.1 新增 `@AppStorage("wifiOnlyUpload") private var wifiOnlyUpload = false` 和 `@State private var showCellularAlert = false`
- [x] 4.2 修改 `triggerRefreshUpload()` 逻辑：当 `wifiOnlyUpload && !uploader.isWiFi` 时设置 `showCellularAlert = true`，否则直接上传
- [x] 4.3 添加 `.alert("Cellular Upload", isPresented: $showCellularAlert)` modifier，包含 "Continue" 和 "Cancel" 按钮
- [x] 4.4 "Continue" 按钮回调中设置 `VaultUploader.shared.allowCellularOnce = true` 并触发上传
