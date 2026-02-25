## 1. VaultUploader 并发控制

- [x] 1.1 在 VaultUploader 中添加 `private var isSyncing = false`，在 `syncUploadStatus()` 入口检查并设置，函数退出时（含异常路径）重置为 false，并发调用直接 return 并记录 debug 日志
- [x] 1.2 在 VaultUploader 中添加 `private var processingKeys: Set<String> = []`，在 `doProcessItem()` 入口检查 deduplicationKey 是否已在 set 中，是则跳过并记录 warning 日志；开始处理时加入 set，完成/失败时移除
- [x] 1.3 确保 `doProcessItem()` 所有退出路径（成功、网络错误、文件错误、异常）都从 processingKeys 中移除对应 key，防止 key 泄漏

## 2. Sync 节流

- [x] 2.1 在 VaultUploader 中添加 `private var lastSyncTime: Date?`，`syncUploadStatus()` 入口检查距上次执行是否不足 5 秒，不足则跳过并记录 debug 日志 "syncUploadStatus throttled"
- [x] 2.2 在 `syncUploadStatus()` 成功完成后更新 `lastSyncTime = Date()`
- [x] 2.3 修改 `HemoryWatchApp.swift` 中 scenePhase == .active 的处理：syncUploadStatus() 和 forceRetryAll() 保持串行调用，节流由 VaultUploader 内部保证

## 3. 上传队列清理

- [x] 3.1 修改 `syncUploadStatus()` 中 re-enqueue 逻辑：在将文件重新入队前，先用 `FileManager.fileExists()` 检查本地文件是否存在，不存在则跳过并记录 info 日志
- [x] 3.2 确认 `doProcessItem()` 中文件不存在/为空时的 `removeFirst()` + `savePendingUploads()` 逻辑正确，确保永久移除（当前实现已有，验证不会被 re-enqueue 覆盖）
- [x] 3.3 确认 `forceRetryAll()` 中已有的 `fileExists` 清理逻辑正确工作（当前已有 purge missing file 逻辑，验证日志中 "purged 0" 的原因 — 可能是 forceRetryAll 在 sync re-enqueue 之前执行）

## 3.1 网络错误处理优化

- [x] 3.1.1 在 `getVaultURL()` 的 catch 块中，当 `fetchVaultEndpoints()` 失败时，立即返回 fallback URL 并缓存，避免继续执行 LAN 探测等无效操作
- [x] 3.1.2 在 `uploadToVault()` 中用 do-catch 包裹 `await getVaultURL()` 调用，捕获异常并转换为 `UploadError.networkError("Failed to get vault URL")`
- [x] 3.1.3 在 `handleUploadError()` 开头添加网络可用性检查：如果 `!isNetworkAvailable`，立即设置 `isProcessingQueue = false`、`status = .offline` 并 return，避免继续重试
- [x] 3.1.4 在 `handleHTTPStatus()` 中添加 HTTP 502/504 的处理：归类为 `networkError` 而非 `serverError`，触发网络恢复等待而非立即重试

## 3.2 僵尸文件处理优化

- [x] 3.2.1 在 `doProcessItem()` 中遇到 "file empty or unreadable" 时，调用 `RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .failed)` 标记录音状态为失败
- [x] 3.2.2 在 `syncUploadStatus()` 的两处 re-enqueue 逻辑中，除了检查 `fileExists`，还要检查文件大小 > 0，避免重新入队空文件
- [x] 3.2.3 更新日志消息从 "missing file" 改为 "missing/empty file"，更准确反映跳过原因

## 3.3 界面僵死修复

- [x] 3.3.1 将 `processNextItem()` 中的文件校验逻辑（去重、文件不存在、文件为空）改为批量处理：用 while 循环收集所有无效项，最后一次性保存和更新状态
- [x] 3.3.2 使用 `batchUpdateUploadStatus()` 批量标记空文件为 `.failed`，避免逐个触发 `objectWillChange`
- [x] 3.3.3 将文件校验从 `doProcessItem()` 移到 `processNextItem()`，`doProcessItem()` 只处理已验证的有效项
- [x] 3.3.4 添加批量清理日志："batch purged N invalid items (M marked failed)"

## 3.4 上传队列状态同步修复

- [x] 3.4.1 `forceRetryAll()` 添加 `guard !isProcessingQueue` 保护，上传进行中不强制重置队列状态，避免并发破坏
- [x] 3.4.2 成功回调中 `removeFirst()` 改为 `firstIndex(where: { $0.deduplicationKey == key })` + `remove(at:)`，确保移除正确的项
- [x] 3.4.3 `processNextItem()` 批量清理中 `processingKeys` 去重分支从 `removeFirst()` 改为 `break`，不误删 in-flight 项
- [x] 3.4.4 `handleUploadError()` 全部重写：所有 `pendingUploads[0]` 和 `removeFirst()` 替换为按 `deduplicationKey` 的 key-based 查找和操作
- [x] 3.4.5 chunk 上传中 `pendingUploads[0].uploadId` 和 `pendingUploads[0].uploadedChunks` 改为按 key 查找后更新

## 3.5 0-byte 文件源头堵截

- [x] 3.5.1 `finalizeOrphanedFile()` 在注册恢复的孤儿文件前检查 `fileSize > 0`，空文件直接删除不注册
- [x] 3.5.2 `RecordingManager.loadRecordings()` 过滤掉文件大小为 0 的记录，防止历史遗留空文件被 re-enqueue

## 3.6 性能优化

- [x] 3.6.1 chunk 上传进度持久化节流：每 3 个 chunk 或最后一个 chunk 时才调用 `savePendingUploads()`，减少磁盘 I/O 和 UI 刷新频率

## 4. Auto-record 延迟

- [x] 4.1 在 `RecordingViewModel` 中添加 `@Published private(set) var isInitialized = false`
- [x] 4.2 修改 `fixOrphanedRecordings()` 完成回调：在所有孤儿文件处理完成后（包括无孤儿文件的情况），在主线程设置 `isInitialized = true`
- [x] 4.3 修改 `WatchMainView.handleAutoRecord()`：检查 `viewModel.isInitialized`，未就绪时每 0.5 秒检查一次，最多等待 5 秒；超时后记录 warning 日志并强制开始录音

## 5. 录音列表懒加载

- [x] 5.1 在 MemoriesListView 中添加 `displayCount` 和 `pageSize` 状态，首次显示 10 条
- [x] 5.2 将 `ForEach(viewModel.recordingGroups)` 改为 `ForEach(visibleGroups)`，仅渲染前 displayCount 条
- [x] 5.3 添加 "Load More (N left)" 按钮，点击后增加 displayCount

## 6. 验证与测试

- [x] 6.1 在 Xcode 中编译验证所有修改无语法错误
- [ ] 6.2 手动测试：冷启动 + deep link auto-record，确认录音在 orphan recovery 完成后才开始
- [ ] 6.3 手动测试：快速切换前后台多次，确认 syncUploadStatus 不会并发执行（检查日志中无重复 "syncUploadStatus starting"）
- [ ] 6.4 手动测试：确认幽灵文件（file empty or unreadable）不再被反复 re-enqueue（检查日志中无重复 "re-enqueued" 对应已删除文件）
