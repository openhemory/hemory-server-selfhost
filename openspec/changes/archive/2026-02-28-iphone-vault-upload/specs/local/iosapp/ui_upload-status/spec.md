## ADDED Requirements

### Requirement: 全局上传状态条
当有待上传任务时，iPhoneRecordingsView 列表顶部 SHALL 显示固定的上传状态条，展示队列整体状态。

#### Scenario: 正在上传
- **WHEN** iPhoneVaultUploader 正在上传文件且网络可用
- **THEN** 状态条显示：蓝色上传图标、当前文件名（lineLimit 1）、"N 待上传"计数、实时上传速度（通过 iPhoneVaultUploader.formatSpeed）、进度条（GeometryReader 宽度按 uploadProgress 比例）

#### Scenario: 离线等待
- **WHEN** isNetworkAvailable 为 false 且队列非空
- **THEN** 状态条显示 wifi.slash 图标 + "离线，等待网络..." + "N 待上传"计数

#### Scenario: Wi-Fi Only 蜂窝等待
- **WHEN** UserDefaults("wifiOnlyUpload") 为 true、isWiFi 为 false、allowCellularOnce 为 false、队列非空
- **THEN** 状态条显示 wifi.exclamationmark 图标 + "等待 Wi-Fi..." + "使用蜂窝上传"按钮（点击设置 allowCellularOnce=true 并调用 forceRetryAll）

#### Scenario: 全部上传完成
- **WHEN** pendingCount 为 0
- **THEN** 状态条自动隐藏（条件判断 `if uploader.pendingCount > 0`）

### Requirement: session 行上传状态图标
每个 session 行右侧 SHALL 显示该会话所有 segment 的聚合上传状态图标，通过 sessionUploadStatus() 聚合判定。

#### Scenario: 全部已上传
- **WHEN** session 所有 segment 的 uploadStatus 均为 .uploaded
- **THEN** 显示绿色 `checkmark.circle.fill` 图标（opacity 0.7）

#### Scenario: 正在上传
- **WHEN** session 任一 segment 的 uploadStatus 为 .uploading
- **THEN** 显示蓝色 `arrow.up.circle.fill` 图标，带 rotationEffect 360 度持续旋转动画（linear 2s repeatForever）

#### Scenario: 等待上传
- **WHEN** session 任一 segment 的 uploadStatus 为 .pending（无 failed 和 uploading）
- **THEN** 显示灰色 `arrow.up.circle` 图标

#### Scenario: 上传失败
- **WHEN** session 任一 segment 的 uploadStatus 为 .failed
- **THEN** 显示红色 `exclamationmark.circle.fill` 图标，点击遍历 session.segments 调用 uploader.retryUpload(fileName:)

#### Scenario: 聚合优先级
- **聚合逻辑**: failed > uploading > pending > uploaded（sessionUploadStatus 遍历所有 segment，按优先级返回最高状态）

### Requirement: 上传状态数据流
iPhoneRecordingsView SHALL 通过 `@ObservedObject private var uploader = iPhoneVaultUploader.shared` 订阅状态变化，实时更新 UI。

#### Scenario: 上传完成后刷新列表
- **WHEN** 某个文件上传完成，从 pendingUploads 中移除
- **THEN** 该 session 行的状态图标自动从"上传中"或"等待中"变为"已上传"

#### Scenario: 队列变化触发 UI 更新
- **WHEN** pendingCount、currentUploadFileName、uploadProgress、uploadSpeed 发生变化
- **THEN** 全局状态条和 session 行图标同步更新（SwiftUI @Published 自动驱动）

### Requirement: 录音列表懒加载
iPhoneRecordingsView SHALL 使用分页懒加载策略，初始显示前 20 条 session，滚动到底部时自动加载更多。

#### Scenario: 初始加载
- **WHEN** 录音列表首次加载完成
- **THEN** allSessions 存储全部 session（按 startTime 降序排列），displayedCount 初始化为 pageSize（20），列表仅显示前 20 条

#### Scenario: 滚动加载更多
- **WHEN** 列表滚动到最后一个 session 行可见（onAppear 触发）且 displayedCount < allSessions.count
- **THEN** displayedCount 增加 pageSize（20），列表自动显示更多 session

#### Scenario: 加载中指示器
- **WHEN** displayedCount < allSessions.count（仍有未显示的 session）
- **THEN** 列表底部显示 ProgressView 加载指示器

#### Scenario: 全部加载完毕
- **WHEN** displayedCount >= allSessions.count
- **THEN** 不再显示加载指示器，不再触发加载更多

#### Scenario: 刷新重置分页
- **WHEN** 用户点击刷新按钮触发 loadSessions()
- **THEN** displayedCount 重置为 pageSize（20），重新从头分页显示

### Requirement: 刷新按钮强制重试
录音列表刷新按钮 SHALL 在重新加载列表前，先触发所有失败上传项的强制重试。

#### Scenario: 点击刷新按钮
- **WHEN** 用户点击右上角刷新按钮（arrow.clockwise）
- **THEN** 先调用 uploader.forceRetryAll()（重置所有失败项的 retryCount、清除 uploadId/uploadedChunks、触发 processQueue），再调用 loadSessions() 重新加载列表

### Requirement: 列表头部统计
列表头部 SHALL 显示全部 session 的统计信息，而非仅已显示的 session。

#### Scenario: 统计数量显示
- **WHEN** 录音列表显示时
- **THEN** 头部显示 "N 录制 · M 导入"，其中 N 和 M 基于 allSessions（全部 session）统计，而非 sessions（已显示的分页子集）

### Requirement: 上传速度格式化显示
上传速度通过 iPhoneVaultUploader.formatSpeed() 静态方法格式化。

#### Scenario: 低速显示
- **WHEN** uploadSpeed < 1048576 bytes/sec
- **THEN** 显示为 "xxx KB/s"（保留整数）

#### Scenario: 高速显示
- **WHEN** uploadSpeed >= 1048576 bytes/sec
- **THEN** 显示为 "x.x MB/s"（保留一位小数）

#### Scenario: 速度为零
- **WHEN** uploadSpeed 为 0
- **THEN** 不显示速度文本（条件判断 `if uploader.uploadSpeed > 0`）

### Requirement: 失败重试交互
用户点击失败状态图标 SHALL 触发该 session 所有 segment 的手动重试。

#### Scenario: 点击重试
- **WHEN** 用户点击红色失败图标
- **THEN** 遍历 session.segments，对每个 segment 调用 uploader.retryUpload(fileName:)，重置 retryCount 为 0 并触发 processQueue

#### Scenario: 重试后状态变化
- **WHEN** 重试触发后
- **THEN** 该 session 行图标立即变为灰色"等待上传"或蓝色"上传中"

### Requirement: 进度条显示
上传进行中 SHALL 在状态条底部显示进度条。

#### Scenario: 有进度时显示
- **WHEN** uploadProgress > 0
- **THEN** 显示 4px 高度的进度条，背景色 hemoryGray700，前景色 hemoryBlue，宽度按 uploadProgress 比例

#### Scenario: 无进度时隐藏
- **WHEN** uploadProgress 为 0
- **THEN** 不显示进度条
