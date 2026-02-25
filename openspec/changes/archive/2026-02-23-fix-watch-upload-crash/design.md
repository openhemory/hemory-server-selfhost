## Context

Watch App 是一个 watchOS 录音应用，核心流程：录音 → 保存 .aac 文件 → 上传到 Vault 服务器。当前架构中 `VaultUploader` 是单例，负责离线队列管理、网络监控、分块上传。上传触发源有多个：

1. `scenePhase == .active` 时调用 `syncUploadStatus()` + `forceRetryAll()`
2. `WatchSessionManager` reachability 变化时触发
3. `fixOrphanedRecordings()` 恢复孤儿文件后 enqueue 触发
4. deep link / App Intent 触发 auto-record，间接触发上传

当前 `syncUploadStatus()` 是 async 函数但没有互斥保护，`processQueue()` 仅通过 `isProcessingQueue` bool 做 queue 级别防重入，但多个 sync 流程可以各自走到 `doProcessItem()` 导致同一文件被并行上传。

此外，`doProcessItem()` 中对 `file empty or unreadable` 的处理是 `removeFirst()` + 继续下一个，但 `syncUploadStatus()` 会把这些项重新 re-enqueue，形成无限循环。

## Goals / Non-Goals

**Goals:**
- 消除并发上传风暴，确保同一文件同一时刻只有一个上传流程在处理
- 自动清理已删除文件的"幽灵"上传项，避免无限重试
- 节流 `syncUploadStatus()` 调用，短时间内多次触发只执行一次
- 确保 deep link auto-record 不在 orphan recovery 期间启动，避免资源竞争
- 降低 Watch App 内存峰值，避免 watchOS OOM kill

**Non-Goals:**
- 不改变上传协议（chunked upload 流程不变）
- 不改变 LAN/tunnel endpoint 选择逻辑
- 不改变录音格式或文件管理方式
- 不引入新的外部依赖

## Decisions

### Decision 1: syncUploadStatus 使用 Actor 隔离替代手动锁

**选择**: 将 `syncUploadStatus()` 的并发控制通过 `isSyncing` flag + early return 实现。

**理由**: VaultUploader 是 ObservableObject（class），不能直接改为 actor。使用一个 `private var isSyncing = false` 在函数入口检查并设置，退出时重置。比 NSLock 更简单，且 `syncUploadStatus()` 本身是 async 函数，在 Swift concurrency 中 flag 检查足够（单一 MainActor 调度）。

**替代方案**: 将 VaultUploader 改为 actor — 改动太大，影响所有 @Published 属性和 UI 绑定。

### Decision 1.1: 网络错误时立即停止队列处理

**选择**: 在 `handleUploadError()` 中添加网络可用性检查，如果网络不可用则立即暂停队列处理，避免继续重试。

**理由**: 日志显示网络不可用时（HTTP 502/504），队列仍在快速重试，导致大量无效请求和资源浪费。检查 `isNetworkAvailable` 并提前退出可以避免这种情况。

**实现**: 在 `handleUploadError()` 开头添加：
```swift
if !isNetworkAvailable {
    LogManager.shared.warning(.network, "VaultUploader: Network unavailable, pausing queue")
    isProcessingQueue = false
    status = .offline
    return
}
```

### Decision 2: syncUploadStatus 节流 — 最小间隔 5 秒

**选择**: 记录 `lastSyncTime`，如果距上次 sync 不足 5 秒则跳过（打印 debug 日志）。

**理由**: 日志显示 scene active、reachability change、force retry 在同一秒内连续触发 3 次 sync。5 秒间隔足以合并这些触发，同时不影响正常使用体验。

### Decision 3: 文件不存在的上传项 — 立即永久移除，不再 re-enqueue

**选择**: 在 `doProcessItem()` 中遇到 `file empty or unreadable` 时，将该项标记为 permanently failed 并从队列移除。同时修改 `syncUploadStatus()` 的 re-enqueue 逻辑：re-enqueue 前先检查文件是否存在且大小大于 0。

**理由**: 当前 10 个幽灵文件每次启动都被 re-enqueue → 失败 → 移除 → 下次 sync 又 re-enqueue，形成死循环。这些文件已经被上传成功后删除（或从未正确写入），不可能恢复。关键问题是这些文件**确实存在但大小为 0**，所以 `fileExists` 检查通过了。

**实现**:
1. `doProcessItem()` 移除空文件时标记录音状态为 `.failed`：
```swift
RecordingManager.shared.updateUploadStatus(fileName: upload.fileName, status: .failed)
```

2. `syncUploadStatus()` re-enqueue 前检查文件大小：
```swift
let fileAttrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
let fileSize = fileAttrs?[.size] as? Int64 ?? 0
guard FileManager.default.fileExists(atPath: fileURL.path), fileSize > 0 else {
    LogManager.shared.info(.network, "VaultUploader: skipping re-enqueue for missing/empty file: \(recording.fileName)")
    continue
}
```

**替代方案**: 设置最大连续失败次数（如 3 次）后移除 — 增加了复杂度，且对于文件不存在的情况没有必要等待多次。

### Decision 3.1: getVaultURL 失败时立即返回 fallback

**选择**: 在 `getVaultURL()` 中，如果 `fetchVaultEndpoints()` 失败，立即返回 fallback URL 而不是继续使用空的 endpoints 缓存。

**理由**: 日志显示 `fetchVaultEndpoints()` 返回 HTTP 502 后，代码继续执行 LAN 探测和 tunnel 查找，但 `cachedEndpoints` 为空，最终仍然 fallback。这个过程浪费时间且可能触发更多网络请求。提前返回 fallback 可以减少无效操作。

**实现**: 在 `getVaultURL()` 的 catch 块中直接返回 fallback：
```swift
} catch {
    LogManager.shared.warning(.network, "VaultUploader: failed to fetch endpoints: \(error.localizedDescription)")
    let fallback = await WatchAuthManager.shared.getVaultEndpoint()
    resolvedVaultURL = fallback
    resolvedURLExpiry = Date().addingTimeInterval(resolvedURLTTL)
    LogManager.shared.info(.network, "VaultUploader: using fallback endpoint after fetch failure: \(fallback)")
    return fallback
}
```

### Decision 3.2: uploadToVault 中捕获 getVaultURL 错误

**选择**: 在 `uploadToVault()` 中用 do-catch 包裹 `getVaultURL()` 调用，捕获异常并转换为 `UploadError.networkError`。

**理由**: 当前 `getVaultURL()` 可能抛出异常（虽然实际上已经改为总是返回 fallback），但调用方没有处理，可能导致未捕获异常。显式捕获可以提高代码健壮性。

### Decision 3.3: HTTP 502/504 视为网络错误而非服务器错误

**选择**: 在 `handleHTTPStatus()` 中，将 HTTP 502 和 504 归类为 `networkError` 而非 `serverError`。

**理由**: 502 Bad Gateway 和 504 Gateway Timeout 通常表示网络不可达或代理层问题，而非后端服务逻辑错误。将其视为网络错误可以触发更合适的重试策略（等待网络恢复）而非立即重试。

**实现**: 在 `handleHTTPStatus()` 中添加：
```swift
case 502, 504:
    LogManager.shared.error(.network, "VaultUploader: HTTP \(statusCode) Gateway Error, body: \(responseBody.prefix(200))")
    throw UploadError.networkError("Gateway error \(statusCode)")
```

### Decision 4: processQueue item 级别去重 — 使用 processingKeys Set

**选择**: 添加 `private var processingKeys: Set<String>` 跟踪正在上传的 deduplicationKey。`doProcessItem()` 入口检查 key 是否在 set 中，是则跳过；开始处理时加入，完成/失败时移除。

**理由**: 日志显示同一文件（085100.aac）被 3 个并行流程同时创建 upload session 并上传。queue 级别的 `isProcessingQueue` 无法防止这种情况，因为多个 `syncUploadStatus()` 各自触发了独立的 `forceRetryAll()` → `processQueue()`。

### Decision 4.1: forceRetryAll 不中断正在进行的上传

**选择**: 在 `forceRetryAll()` 入口添加 `guard !isProcessingQueue`，如果队列正在处理则直接 return，不执行任何操作。

**理由**: 日志时间线证据显示 `09:51:09` 开始上传 chunk，`09:51:10` 却出现 `queue empty`，`09:51:11` 仍在继续 chunk 上传。根因是 `forceRetryAll()` 在上传进行中被调用（来自 HemoryWatchApp scenePhase、MemoriesListView onAppear 等多个入口），直接重置 `isProcessingQueue = false` 并调用 `processQueue()`，导致队列状态和实际上传任务脱节。

**实现**:
```swift
func forceRetryAll() {
    guard !isProcessingQueue else {
        LogManager.shared.info(.network, "VaultUploader: forceRetryAll skipped — queue already processing")
        return
    }
    // ... rest of implementation
}
```

### Decision 4.2: 所有队列操作使用 key-based 查找替代 index-based 访问

**选择**: 将所有 `pendingUploads[0]`、`removeFirst()` 替换为 `firstIndex(where: { $0.deduplicationKey == key })` + `remove(at:)` 或 `pendingUploads[index] = updated`。

**理由**: 在并发场景下，`pendingUploads[0]` 可能已经不是当初开始上传的那个项。例如：
1. 开始上传 item A（队首）
2. `forceRetryAll()` 被调用，重新排列队列
3. 上传完成，`removeFirst()` 移除的是 item B（新的队首），而非 item A

受影响的位置：
- 成功回调中的 `removeFirst()` → `firstIndex(where:)` + `remove(at:)`
- `handleUploadError()` 中所有 `pendingUploads[0] = updated` → `pendingUploads[index] = updated`
- `handleUploadError()` 中所有 `removeFirst()` → `remove(at: index)`
- chunk 上传中 `pendingUploads[0].uploadId = uploadId` → `pendingUploads[index].uploadId = uploadId`
- chunk 上传中 `pendingUploads[0].uploadedChunks = uploadedChunks` → `pendingUploads[index].uploadedChunks = uploadedChunks`

### Decision 4.3: processingKeys 去重检查使用 break 而非 removeFirst

**选择**: 当 `processNextItem()` 批量清理循环发现队首项的 key 在 `processingKeys` 中时，使用 `break` 停止扫描，而非 `removeFirst()` 删除该项。

**理由**: 如果队首项正在被另一个流程上传（key 在 processingKeys 中），`removeFirst()` 会把这个 in-flight 项从队列中删除，导致上传完成后的回调找不到对应项。正确做法是停止扫描，等待正在上传的任务完成后自然推进队列。

### Decision 5: 0-byte 文件源头堵截

**选择**: 在 `finalizeOrphanedFile()` 和 `RecordingManager.loadRecordings()` 中过滤掉文件大小为 0 的文件，防止它们进入录音列表和上传队列。

**理由**: 用户日志显示 10 个 0-byte 文件反复被 `syncUploadStatus` re-enqueue，虽然 `processNextItem` 会清理它们，但每次 app 启动都会重复这个过程。从源头堵住可以彻底解决问题。

**实现**:
1. `finalizeOrphanedFile()`: 检查 `fileSize > 0`，否则删除文件并 return
2. `loadRecordings()`: 过滤时同时检查 `fileExists` 和 `fileSize > 0`

### Decision 6: chunk 上传进度持久化节流

**选择**: 每 3 个 chunk 或最后一个 chunk 时才调用 `savePendingUploads()`，而非每个 chunk 都保存。

**理由**: 
- 当前每个 chunk 完成都触发磁盘写入 + `objectWillChange`，8 个 chunk 的文件会触发 8 次
- 节流到每 3 个 chunk 可以减少到 3 次（chunk 3/6/8），降低 I/O 和 UI 压力
- 断点续传能力仍然保留，最多丢失 2 个 chunk 的进度（可接受）

**替代方案**: 使用时间节流（如每 5 秒）— 实现更复杂，且 chunk 数量节流更直观

### Decision 5: auto-record 延迟到 orphan recovery 完成后

**选择**: 在 `RecordingViewModel` 中添加 `isInitialized` flag，`fixOrphanedRecordings()` 完成后设为 true。`WatchMainView.handleAutoRecord()` 检查此 flag，未就绪时延迟重试（最多等待 5 秒）。

**理由**: 日志显示 deep link 在 app 启动后立即触发录音，此时 orphan recovery 和 upload sync 正在进行，资源竞争最激烈。延迟录音启动可以错开资源使用高峰。

**替代方案**: 使用 Combine publisher 等待初始化完成 — 过于复杂，简单的 flag + 延迟重试足够。

## Risks / Trade-offs

- **[节流可能延迟状态同步]** → 5 秒间隔足够短，用户无感知。且 forceRetryAll 仍会在 sync 完成后触发队列处理。
- **[永久移除文件不存在的项可能误删]** → 只在文件确实不存在时移除，且这些文件已经在服务端确认存在（88-90 segments），不会丢数据。
- **[auto-record 延迟可能影响用户体验]** → 最多延迟 5 秒，且只在 app 冷启动时发生。正常从前台触发不受影响。
- **[processingKeys 内存开销]** → Set<String> 存储 deduplicationKey，最多几十个条目，可忽略。

## Open Questions

- 是否需要在 UI 上展示"幽灵文件已清理"的提示？当前方案仅记录日志。
- `syncUploadStatus` 的 5 秒节流间隔是否需要可配置？暂定硬编码。
