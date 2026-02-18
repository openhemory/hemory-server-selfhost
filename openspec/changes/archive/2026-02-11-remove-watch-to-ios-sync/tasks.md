## 1. Watch App — 删除同步队列和日志模块

- [ ] 1.1 删除 `SyncQueue.swift`（`SyncQueueItem`、`SyncQueueItemStatus`、`SyncQueueStore`、`SyncQueueManager`）
- [ ] 1.2 删除 `SyncLogger.swift`（`SyncLogEntry`、`SyncLogEvent`、`SyncLogStore`、`SyncLogger`）
- [ ] 1.3 从 `StorageManager.swift` 中移除 `syncQueueURL` 和 `syncLogURL` 属性

## 2. Watch App — 精简 WatchSessionManager

- [ ] 2.1 删除 `WatchSessionManager` 中所有文件传输相关代码：`syncQueue` 属性、`activeTransfer`、`activeRecordingID`、`progressTimer`、`retryTimer`、`pendingCount`、`currentTransferID`、`transferProgress`、`onSyncComplete`
- [ ] 2.2 删除 `enqueueRecording()`、`autoSyncNewRecording()`、`retrySync()`、`isTransferring()`、`processNextInQueue()`、`startTransfer()`、`startProgressMonitoring()`、`stopProgressMonitoring()`、`handleTransferSuccess()`、`handleTransferFailure()`、`handleAck()`、`shouldPauseSync()`、`shouldPrioritizeSync()`
- [ ] 2.3 删除 `sendLogsToPhone()`、`syncTodayLogs()`
- [ ] 2.4 删除 `handleRequestFileList()`、`handleRequestFile()`、`pushAllUnsyncedFiles()`
- [ ] 2.5 删除 `setupObservers()` 中对 `syncQueue.$items` 的订阅和 `retryTimer` 逻辑、`scheduleRetryTimerIfNeeded()`、`stopRetryTimer()`
- [ ] 2.6 删除 WCSessionDelegate 中 `didFinish fileTransfer` 处理
- [ ] 2.7 删除 `handleIncomingMessage` 中 `syncAck`、`syncComplete`、`requestFileList`、`requestFile`、`wakeUp` case
- [ ] 2.8 保留：WCSession 激活、`syncAuthTokens` 消息接收、`startRecording`/`stopRecording` intent 消息、`sessionReachabilityDidChange`
- [ ] 2.9 删除 `import WatchKit`（如果仅用于电量检查）、清理不再需要的 `import`

## 3. Watch App — 清理 Recording 模型

- [ ] 3.1 从 `Recording` struct 中移除 `syncStatus`、`lastSyncAttempt`、`syncRetryCount`、`syncError` 字段
- [ ] 3.2 删除 `SyncStatus` enum
- [ ] 3.3 删除 `SyncAckResponse` struct
- [ ] 3.4 删除 `transferMetadata()` 方法
- [ ] 3.5 删除 `canRetrySync` 计算属性
- [ ] 3.6 从 `RecordingManager` 中移除 `updateSyncStatus()`、`markSynced()`、`pendingRecordings()` 方法

## 4. Watch App — 清理 RecordingViewModel

- [ ] 4.1 移除 `syncManager` 属性（`WatchSessionManager.shared`）
- [ ] 4.2 移除 `syncingRecordingID`、`syncProgress` Published 属性
- [ ] 4.3 移除 `setupSyncObservers()` 方法及其在 `init()` 中的调用
- [ ] 4.4 移除 `syncRecording()`、`retrySync()`、`isSyncing()` 方法
- [ ] 4.5 移除 `syncRecordingGroup()`、`isGroupSyncing()` 方法
- [ ] 4.6 从 `finalizeRecording()` 中移除 `syncManager.autoSyncNewRecording(recording)` 调用
- [ ] 4.7 从 `enqueueCompletedSegment()` 中移除 `syncManager.autoSyncNewRecording(recording)` 调用

## 5. Watch App — 清理 UI

- [ ] 5.1 `MemoriesListView.swift` — 从 `MemoryGroupRow` 中移除同步状态图标（checkmark / arrow.triangle.2.circlepath）
- [ ] 5.2 `AuraPlaybackDetailView.swift` — 移除 `onSync` 回调参数、`isSyncing`/`syncProgress` 参数
- [ ] 5.3 `AuraPlaybackDetailView.swift` — 移除同步按钮、同步进度环、同步百分比文字，中心按钮改为纯播放
- [ ] 5.4 更新 `MemoriesListView.swift` 中调用 `AuraPlaybackDetailView` 的地方，移除 `onSync`/`isSyncing`/`syncProgress` 参数

## 6. Watch App — 清理 LogManager 和 HemoryWatchApp

- [ ] 6.1 从 `LogManager.swift` 中移除 `WatchSessionManager.shared.sendLogsToPhone()` 调用
- [ ] 6.2 从 `HemoryWatchApp.swift` 中移除 `_ = WatchSessionManager.shared` 初始化（如果 auth token 接收不需要提前初始化；否则保留）
- [ ] 6.3 从 `HemoryWatchApp.swift` `onChange(of: scenePhase)` 中移除 `WatchSessionManager.shared.ensureSessionActive()` 调用（如果 auth token 接收不需要；否则保留）

## 7. iOS App — 精简 WatchConnectivityService

- [ ] 7.1 删除 `handleReceivedFile()`、`handleLegacyFile()`、`sendAck()`、`sendLegacyAck()` 方法
- [ ] 7.2 删除 `iWatchDirectory`、`recordingsIndexURL`、`createDirectoryIfNeeded()`、`loadRecordingsIndex()`、`saveRecordingsIndex()` 
- [ ] 7.3 删除 `receivedRecordings`、`watchFiles`、`mergedFiles`、`currentSyncingFile`、`currentSyncProgress`、`pendingSyncCount`、`isSyncing`、`syncError` Published 属性
- [ ] 7.4 删除 `requestFileListFromWatch()`、`deleteRecording()`、`getRecordingURL()`、`refreshReceivedFiles()`、`deleteReceivedFile()`、`requestFileFromWatch()` 方法
- [ ] 7.5 删除 `WatchRecording` struct、`SyncAckResponseiOS` struct、`WatchFileStatus` enum、`WatchFile` struct
- [ ] 7.6 删除 `startBackgroundTask()`、`endBackgroundTask()`、`backgroundTaskId` 属性
- [ ] 7.7 删除 `registerBackgroundTasks()`、`scheduleBackgroundProcessing()`、`handleBackgroundProcessing()` 方法
- [ ] 7.8 删除 WCSessionDelegate 中 `didReceive file` 处理
- [ ] 7.9 删除 `handleSyncLogs()`、`saveWatchLogsToICloud()`、`saveWatchLogsLocally()`、`mergeLogContent()` 方法
- [ ] 7.10 删除 `handleMessage` 中 `syncLogs` case
- [ ] 7.11 删除 `Notification.Name.watchFileReceived`（保留 `watchRecordingStarted`/`watchRecordingStopped` 如果仍有使用）
- [ ] 7.12 保留：WCSession 激活、`syncTokensToWatch()`、`retryPendingTokenSync()`、`pendingTokenSync`、`sessionWatchStateDidChange` 中的重试逻辑

## 8. iOS App — 删除 WatchSyncView 和清理入口

- [ ] 8.1 删除 `WatchSyncView.swift` 文件
- [ ] 8.2 从 `SettingsView.swift` 中移除 WatchSyncView 相关的 `showWatchSync` 状态和 sheet
- [ ] 8.3 从 `SidebarView.swift` 中移除 WatchSyncView 相关的 `showWatchSync` 状态和 sheet
- [ ] 8.4 从 `HemoryApp.swift` 中移除 `WatchConnectivityService.shared` 初始化（如果 token 推送不需要提前初始化；否则保留）

## 9. iOS App — 清理 TaskQueue 和 BackgroundTaskManager

- [ ] 9.1 从 `BackgroundTaskManager.swift` 中移除 `watchFileSync` 相关逻辑
- [ ] 9.2 从 `TaskQueue.swift` 中移除 `WatchConnectivityService.shared` 引用和 watchFileSync 任务处理

## 10. Xcode 工程和验证

- [ ] 10.1 从 `project.pbxproj` 中移除被删除文件的引用（`SyncQueue.swift`、`SyncLogger.swift`、`WatchSyncView.swift`）
- [ ] 10.2 确认 Xcode 工程可以成功编译（Watch App target）
- [ ] 10.3 确认 Xcode 工程可以成功编译（iOS App target）
