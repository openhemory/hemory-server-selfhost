## Context

Hemory Watch App 最初设计为通过 WatchConnectivity（`WCSession.transferFile`）将录音文件传输到 iPhone，由 iPhone 中转上传到云端。这条链路包含：

- **Watch 端**：`WatchSessionManager`（文件传输调度）、`SyncQueueManager`（持久化队列 + 指数退避重试）、`SyncLogger`（端到端传输日志）
- **iOS 端**：`WatchConnectivityService`（接收文件 + SHA-256 ACK）、`WatchSyncView`（同步管理 UI）、`BackgroundTaskManager`/`TaskQueue` 中的 watchFileSync 任务

后来 Watch App 实现了 `VaultUploader`，直接通过 HTTPS 将录音上传到 Vault 服务端，绕过 iPhone 中转。当前两条链路并存，旧链路已无实际用途。

同时，WatchConnectivity 还承载了 **Auth Token 同步**（iPhone 登录后推送 token 到 Watch），这部分必须保留。

## Goals / Non-Goals

**Goals:**
- 彻底移除 Watch → iPhone 录音文件传输链路的所有代码
- 移除 iOS 端接收 Watch 录音文件的所有代码和 UI
- 清理 Recording 模型中的 sync 相关字段
- 清理所有 UI 中的同步状态显示
- 保留 Auth Token 同步能力（iPhone → Watch），精简其载体代码

**Non-Goals:**
- 不删除 `VaultUploader` 及其上传逻辑
- 不修改 Watch 录音核心流程（录音、分段、存储）
- 不清理 Watch/iOS 本地已存在的 `sync_queue.json`、`sync_log.json`、`record/iWatch/` 等历史数据文件（留给后续版本处理）
- 不重构 Auth Token 同步的协议或行为，仅精简实现代码

## Decisions

### D1: WatchSessionManager 精简而非删除

**决定**：将 `WatchSessionManager.swift` 精简为仅保留 WCSession 激活 + Auth Token 接收 + `startRecording`/`stopRecording` intent 消息处理，删除所有文件传输相关代码。

**理由**：Auth Token 同步和 Intent 消息仍需要 WCSession，完全删除 WatchSessionManager 会导致这些功能也丢失。精简比重写更安全。

**替代方案**：新建一个 `WatchTokenReceiver` 类 → 增加不必要的文件，且 WCSession delegate 只能有一个实例。

### D2: WatchConnectivityService 精简而非删除

**决定**：将 iOS 端 `WatchConnectivityService.swift` 精简为仅保留 WCSession 激活 + `syncTokensToWatch()` + 重试逻辑，删除所有文件接收、ACK、iWatch 目录管理代码。

**理由**：同 D1，WCSession delegate 单实例约束。

### D3: Recording 模型移除 sync 字段

**决定**：从 `Recording` struct 中移除 `syncStatus`、`lastSyncAttempt`、`syncRetryCount`、`syncError` 字段，同时删除 `SyncStatus` enum、`SyncAckResponse` struct、`transferMetadata()` 方法。

**影响**：`RecordingListStore` 的 JSON schema 变更。已存储的 JSON 中这些字段会被 Codable 自动忽略（因为移除后不再 decode），不会导致崩溃。

### D4: RecordingViewModel 移除 sync 交互

**决定**：移除 `syncManager` 引用、`syncingRecordingID`/`syncProgress` 状态、`syncRecording()`/`retrySync()`/`isSyncing()` 方法、`setupSyncObservers()`。`finalizeRecording()` 和 `enqueueCompletedSegment()` 中的 `syncManager.autoSyncNewRecording()` 调用也一并移除。

### D5: UI 清理策略

**决定**：
- `MemoriesListView` — 移除同步状态图标（checkmark / arrow）
- `AuraPlaybackDetailView` — 移除 `onSync` 回调、`isSyncing`/`syncProgress` 参数、同步按钮和进度环
- 播放详情页的中心按钮恢复为纯播放功能

### D6: LogManager 移除日志同步到 iPhone

**决定**：移除 `LogManager.swift` 中调用 `WatchSessionManager.shared.sendLogsToPhone()` 的代码。Watch 日志不再同步到 iPhone/iCloud。

**理由**：日志同步依赖被删除的 WCSession 文件传输通道。后续如需远程日志，可通过 Vault 上传。

## Risks / Trade-offs

**[Risk] 已存储的 Recording JSON 包含 sync 字段** → Codable 解码时自动忽略未知字段，不会崩溃。但如果用户降级到旧版本，新录音（无 sync 字段）会导致旧版本解码失败。→ 可接受，不支持降级。

**[Risk] WatchSyncView 删除后 iOS 设置页入口失效** → 同步删除 SettingsView/SidebarView 中的入口按钮和 sheet 绑定。

**[Risk] BackgroundTaskManager 中 watchFileSync 任务类型残留** → 清理任务类型枚举和相关处理逻辑，已排队的旧任务会被忽略。

**[Trade-off] 不清理历史数据文件** → 用户设备上会残留 `sync_queue.json` 等文件占用少量空间（通常 <100KB），但避免了迁移代码的复杂性。
