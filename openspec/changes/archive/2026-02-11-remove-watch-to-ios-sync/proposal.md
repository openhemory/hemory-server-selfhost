## Why

Watch App 已经实现了直接上传录音到 Vault 的能力（`VaultUploader`），不再需要通过 WatchConnectivity 将录音文件传输到 iPhone 再中转上传。当前代码中仍保留了完整的 Watch → iPhone 文件同步链路（`WatchSessionManager`、`SyncQueue`、`SyncLogger`、iOS 端 `WatchConnectivityService` 接收逻辑、`WatchSyncView` 等），这些代码增加了维护负担、Watch App 体积和运行时资源消耗，且与新的 Vault 直传架构冲突。现在需要彻底清理。

## What Changes

### 删除（Watch App 端）
- **BREAKING** 删除 `WatchSessionManager.swift` 中所有录音文件传输相关逻辑（`transferFile`、`SyncQueue` 调度、ACK 处理、retry timer、进度监控、日志同步到 iPhone）
- **BREAKING** 删除 `SyncQueue.swift`（`SyncQueueItem`、`SyncQueueManager`）
- **BREAKING** 删除 `SyncLogger.swift`（`SyncLogEntry`、`SyncLogStore`、`SyncLogger`）
- 删除 `Recording.swift` 中的 `SyncStatus`、`SyncAckResponse`、`transferMetadata()`、以及 Recording 模型上的 `syncStatus`/`syncRetryCount`/`syncError`/`lastSyncAttempt` 字段
- 删除 `RecordingViewModel.swift` 中所有 sync 相关状态（`syncingRecordingID`、`syncProgress`）、`syncManager` 引用、`syncRecording()`/`retrySync()` 方法
- 删除 `MemoriesListView.swift` 中的同步状态图标（checkmark、arrow）
- 删除 `HemoryWatchApp.swift` 中 `WatchSessionManager.shared` 初始化

### 删除（iOS App 端）
- **BREAKING** 删除 `WatchConnectivityService.swift` 中所有录音文件接收逻辑（`handleReceivedFile`、`iWatchDirectory`、`receivedRecordings`、ACK 发送）
- **BREAKING** 删除 `WatchSyncView.swift`
- 删除 `HemoryApp.swift` 中 `WatchConnectivityService.shared` 初始化
- 删除 `SettingsView.swift`、`SidebarView.swift` 中 WatchSyncView 入口
- 删除 `BackgroundTaskManager.swift`、`TaskQueue.swift` 中 watchFileSync 相关逻辑

### 保留
- **Auth Token 同步**（iPhone → Watch）：`WatchConnectivityService` 中 `syncTokensToWatch()` 和 Watch 端接收 `syncAuthTokens` 消息的逻辑必须保留。需要将其从被删除的文件中提取出来，放到精简后的 WCSession 管理类中。
- `VaultUploader.swift`：Watch 直传 Vault 的上传通道不受影响。
- `LogManager.swift` 中 `sendLogsToPhone` 调用需要移除（日志不再同步到 iPhone）。

## Capabilities

### New Capabilities
_无新增能力_

### Modified Capabilities
- `spec.domain.sync.watch-phone-transfer`：**删除**整个 spec — Watch → iPhone 录音文件传输能力被移除
- `spec.domain.sync.watch-token-sync`：不变 — Auth token 同步保留，但实现载体从 `WatchSessionManager`/`WatchConnectivityService` 精简为更轻量的 WCSession wrapper
- `spec.local.watchapp.ui_recording-display-logic`：移除同步状态显示（checkmark/arrow 图标、sync 按钮）
- `spec.local.watchapp.inf_file-management`：移除 `syncQueueURL`、`syncLogURL` 等同步相关存储路径
- `spec.local.iosapp.app_task-queue`：移除 `watchFileSync` 任务类型

## Impact

### 代码文件
| 端 | 操作 | 文件 |
|----|------|------|
| Watch | 整文件删除 | `SyncQueue.swift`, `SyncLogger.swift` |
| Watch | 大幅精简 | `WatchSessionManager.swift`（仅保留 auth token 接收） |
| Watch | 修改 | `Recording.swift`, `RecordingViewModel.swift`, `MemoriesListView.swift`, `HemoryWatchApp.swift`, `LogManager.swift`, `StorageManager.swift` |
| iOS | 大幅精简 | `WatchConnectivityService.swift`（仅保留 token 推送） |
| iOS | 整文件删除 | `WatchSyncView.swift` |
| iOS | 修改 | `HemoryApp.swift`, `AuthManager.swift`, `SettingsView.swift`, `SidebarView.swift`, `BackgroundTaskManager.swift`, `TaskQueue.swift` |

### Xcode 工程
- `project.pbxproj` 需要移除被删除文件的引用

### 数据迁移
- Watch 本地 `sync_queue.json`、`sync_log.json` 文件将不再被读取，可在后续版本清理
- iOS 端 `record/iWatch/` 目录及 `recordings_index.json` 将不再被使用

### 无影响
- Vault 直传上传链路（`VaultUploader`）
- Watch 录音核心流程（录音、存储、分段）
- Auth token 同步（iPhone → Watch）
