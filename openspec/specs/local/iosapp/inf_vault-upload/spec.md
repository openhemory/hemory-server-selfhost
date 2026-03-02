## ADDED Requirements

### Requirement: 分块上传（Chunked Upload）
iPhoneVaultUploader SHALL 根据当前 Vault 连接类型动态选择 chunk 大小，通过 Vault chunked upload API（init → chunk → complete）逐块上传，每块附带 CRC32 校验值。

#### Scenario: LAN 连接使用 2MB chunk
- **WHEN** AuthManager.isResolvedLAN 为 true（当前 Vault URL 为局域网地址）
- **THEN** chunkSize MUST 为 2 * 1024 * 1024（2MB）
- **THEN** 日志 MUST 输出 chunkSize 和连接类型（LAN）

#### Scenario: WAN 连接使用 512KB chunk
- **WHEN** AuthManager.isResolvedLAN 为 false（当前 Vault URL 为 tunnel 或 fallback）
- **THEN** chunkSize MUST 为 512 * 1024（512KB）
- **THEN** 日志 MUST 输出 chunkSize 和连接类型（WAN）

#### Scenario: chunk 大小在上传开始时确定
- **WHEN** uploadToVault() 开始执行
- **THEN** MUST 在计算 totalChunks 前查询 isResolvedLAN 确定 chunkSize
- **THEN** 同一文件的所有 chunk MUST 使用相同的 chunkSize（上传过程中不切换）

#### Scenario: 正常分块上传
- **WHEN** 音频文件大小超过 chunkSize
- **THEN** 系统将文件分割为对应大小的 chunk，依次调用 `/ingest/audio/init` 获取 upload_id，`/ingest/audio/chunk` 上传每个 chunk（附带 chunk_crc32），最后调用 `/ingest/audio/complete` 完成上传（附带 file_crc32）

#### Scenario: 小文件上传
- **WHEN** 音频文件小于等于 chunkSize
- **THEN** 系统仍使用 chunked upload 流程（init → 1 chunk → complete），保持上传路径统一

### Requirement: 断点续传（Resume Upload）
iPhoneVaultUploader SHALL 在每个 chunk 上传成功后在内存中更新 uploadedChunks，每 5 个 chunk 或最后一个 chunk 时将 uploadId 和 uploadedChunks 集合持久化到队列文件并切换到 MainActor 更新 UI，App 重启后从断点继续上传。

#### Scenario: App 被系统杀死后恢复
- **WHEN** App 在上传过程中被系统终止，重新启动后加载队列
- **THEN** 系统检测到 uploadId 不为空且 uploadedChunks 未满，跳过已上传的 chunk，从下一个未上传的 chunk 继续

#### Scenario: 上传 session 过期（404）
- **WHEN** 服务端因重启导致 upload session 丢失，chunk 上传返回 404
- **THEN** 系统清除 uploadId 和 uploadedChunks，重新从 init 开始上传，retryCount 加 1

### Requirement: CRC32 完整性校验
每个上传的 chunk 和最终文件 SHALL 附带 CRC32 校验值，由服务端验证数据完整性。复用 CRC32.swift 的流式计算，避免整文件加载到内存。

#### Scenario: Chunk CRC32 不匹配
- **WHEN** 服务端检测到 chunk 的 CRC32 与客户端声明不一致
- **THEN** 服务端返回错误，客户端重试该 chunk

#### Scenario: 文件 CRC32 不匹配
- **WHEN** complete 请求中的 file_crc32 与服务端重组后的文件校验不一致
- **THEN** 服务端返回错误，客户端清除 uploadId 重新上传

### Requirement: 离线队列持久化
所有待上传的录音 SHALL 以 JSON 格式持久化到 `iphone_upload_queue.json`，确保 App 重启后队列不丢失。写入使用 `.atomic` 选项防止文件损坏。

#### Scenario: 录音完成后入队
- **WHEN** iPhone 录音完成或导入完成
- **THEN** 系统创建 PendingiPhoneUpload 项（含 userId、convId、segmentIndex、fileName、source、uploadId、uploadedChunks、isLastSegment），追加到队列并持久化

#### Scenario: 幂等去重
- **WHEN** 同一 convId + segmentIndex 的上传项已存在于队列中
- **THEN** 系统替换已有项而非重复添加

#### Scenario: 旧版队列 JSON 兼容
- **WHEN** App 升级后加载旧版 JSON，缺少 userId / uploadId / uploadedChunks 字段
- **THEN** 系统使用默认值（userId=""、uploadId=nil、uploadedChunks=[]），loadPendingUploads 中补齐当前用户 ID

### Requirement: 指数退避重试
上传失败后 SHALL 使用指数退避策略重试，最大重试 10 次，退避上限 300 秒。

#### Scenario: 网络错误重试
- **WHEN** 上传因网络错误失败，retryCount < 10
- **THEN** 系统等待 min(2^retryCount, 300) 秒后重试

#### Scenario: 达到最大重试次数
- **WHEN** retryCount 达到 10
- **THEN** 系统暂停该上传项（不移除队列），App 重启或网络恢复时自动重置 retryCount

### Requirement: 错误分类处理
handleUploadError SHALL 按错误类型采取不同策略：

#### Scenario: 401 认证错误
- **WHEN** 上传返回 401
- **THEN** 尝试 ensureValidToken 刷新 token 后重试；刷新失败则暂停队列

#### Scenario: 404 upload session 丢失
- **WHEN** chunk 上传返回 404 且 uploadId 不为空
- **THEN** 清除 uploadId 和 uploadedChunks，retryCount+1，2 秒后重试（服务端重启场景）

#### Scenario: 其他 4xx 客户端错误
- **WHEN** 上传返回 400/403/422
- **THEN** 不可恢复，将 retryCount 设为 maxRetries 标记为 failed（保留在队列中，不移除），继续处理下一项

#### Scenario: 503 SESSION_VALIDATION_UNAVAILABLE
- **WHEN** 服务端返回 503 且响应包含 SESSION_VALIDATION_UNAVAILABLE
- **THEN** 指数退避重试（永不丢弃）

#### Scenario: 502/504 网关错误
- **WHEN** 上传返回 502 或 504
- **THEN** 视为网络错误，指数退避重试

### Requirement: Finalize 会话
最后一个 segment 上传完成后 SHALL 调用 `/ingest/audio/{user_id}/{base_name}/finalize` 通知服务端会话完成。

#### Scenario: 最后一个 segment 上传成功
- **WHEN** isLastSegment 为 true 的上传项 complete 成功
- **THEN** 系统调用 finalize API，返回 UploadResult.confirmed

#### Scenario: 中间 segment 上传成功
- **WHEN** isLastSegment 为 false 的上传项 complete 成功
- **THEN** 系统跳过 finalize 调用，返回 UploadResult.chunkOnly

#### Scenario: 手动 finalize
- **WHEN** 调用 finalizeConversation(convId:baseName:) 且队列中无该 convId 的 pending 项
- **THEN** 直接调用 finalize API

### Requirement: 网络状态监控
系统 SHALL 使用 NWPathMonitor 按需启停监控网络状态。

#### Scenario: 网络断开后恢复
- **WHEN** 网络从不可用变为可用
- **THEN** 系统重置所有 retryCount >= maxRetries 的项为 0，延迟 2 秒触发 processQueue

#### Scenario: 队列为空时停止监控
- **WHEN** 所有上传项处理完毕，队列为空
- **THEN** 系统调用 stopNetworkMonitoring() 停止 NWPathMonitor

#### Scenario: 有新入队项时启动监控
- **WHEN** enqueueUpload 被调用
- **THEN** 系统调用 startNetworkMonitoring()（幂等，已启动时不重复），延迟 1 秒后调用 processQueue()（等待 NWPathMonitor 报告网络状态，避免 isNetworkAvailable 默认 false 导致跳过）

### Requirement: Wi-Fi Only 模式
当用户开启 Wi-Fi Only 设置时，系统 SHALL 在蜂窝网络下暂停自动上传。

#### Scenario: 蜂窝网络下自动上传
- **WHEN** UserDefaults("wifiOnlyUpload") 为 true 且 isExpensive=true（蜂窝）
- **THEN** processQueue 检查跳过，不自动上传

#### Scenario: 蜂窝手动放行
- **WHEN** 用户点击"使用蜂窝上传"按钮（设置 allowCellularOnce = true）
- **THEN** 调用 forceRetryAll() 立即处理队列

#### Scenario: 切回 Wi-Fi 重置放行
- **WHEN** 网络从蜂窝切回 Wi-Fi（isExpensive 从 true 变为 false）
- **THEN** allowCellularOnce 重置为 false

### Requirement: userId 绑定校验
每个上传项 SHALL 绑定创建时的用户 ID，上传时校验与当前登录用户一致。

#### Scenario: enqueueUpload 绑定用户
- **WHEN** 调用 enqueueUpload
- **THEN** 异步获取 AuthManager.shared.getCurrentUser()，将 user.id 写入 upload 项的 userId

#### Scenario: processNextItem 校验用户
- **WHEN** 处理上传项时发现 upload.userId 与当前用户 ID 不一致
- **THEN** 移除该上传项，继续处理下一项

#### Scenario: 未登录时拒绝入队
- **WHEN** enqueueUpload 时无法获取当前用户
- **THEN** 日志警告，不入队

#### Scenario: loadPendingUploads 迁移
- **WHEN** App 启动加载队列时发现 userId 为空的旧版项
- **THEN** 补齐当前用户 ID；过滤掉不属于当前用户的项

### Requirement: Vault 地址智能解析
系统 SHALL 通过 AuthManager.fetchVaultEndpoints() 从 Router API（`/api/v1/auth/session/vault-endpoint`）获取 endpoint 列表，按 LAN → tunnel → loopback 优先级解析最优 Vault 地址。resolved URL 缓存 2 分钟，endpoint 列表缓存 5 分钟。

#### Scenario: LAN 可达
- **WHEN** endpoint 列表中存在 type=lan 的地址，且 GET /health 在 2 秒内返回 200
- **THEN** 系统使用该 LAN 地址上传，缓存 2 分钟

#### Scenario: LAN 不可达，使用 tunnel
- **WHEN** LAN 探测超时或失败，endpoint 列表中存在 type=tunnel 的地址
- **THEN** 系统使用 tunnel 地址上传，缓存 2 分钟

#### Scenario: 已绑定用户无可用 endpoint
- **WHEN** AuthManager.isVaultBound 为 true，且无 LAN/tunnel 可用
- **THEN** getVaultURL() 返回 nil，暂停上传（不 fallback 到默认地址）

#### Scenario: 未绑定用户 fallback
- **WHEN** AuthManager.isVaultBound 为 false，且 LAN/tunnel 均不可用
- **THEN** 系统 fallback 到 AuthManager.getVaultEndpoint()（Keychain 缓存或默认值）

#### Scenario: endpoint 列表获取失败
- **WHEN** fetchVaultEndpoints() 抛出异常
- **THEN** 已绑定用户返回 nil 暂停上传；未绑定用户 fallback 到 Keychain 缓存

#### Scenario: 上传失败后清除缓存
- **WHEN** 上传错误触发 handleUploadError
- **THEN** 调用 invalidateResolvedURL() 清除 resolved URL 缓存，下次重新探测

#### Scenario: 网络变化清除缓存
- **WHEN** 网络恢复（unavailable → available）或 Wi-Fi 切换（cellular → Wi-Fi）
- **THEN** 清除 resolvedVaultURL、cachedEndpoints、endpointsFetchedAt，触发新一轮 LAN 探测

### Requirement: AuthManager Vault Endpoint 支持
AuthManager SHALL 提供 VaultEndpointType 枚举（lan/tunnel/loopback，含 priority 排序）、VaultEndpoint 结构体（url/type/isHealthy）和 fetchVaultEndpoints() 方法。

#### Scenario: 获取 endpoint 列表
- **WHEN** 调用 fetchVaultEndpoints()
- **THEN** 请求 Router API `/api/v1/auth/session/vault-endpoint`，解析返回的 endpoint 列表为 [VaultEndpoint]

#### Scenario: endpoint 类型优先级
- **WHEN** 对 endpoint 列表排序
- **THEN** 按 VaultEndpointType.priority 排序：lan(0) > tunnel(1) > loopback(2)

### Requirement: 服务端状态同步
系统 SHALL 提供 syncUploadStatus 方法，对比服务端已上传列表与本地队列，修复不一致。

#### Scenario: 服务端已有但本地队列仍有
- **WHEN** GET /ingest/audio/segments 返回的文件名在本地 pendingUploads 中仍存在
- **THEN** 从队列中移除该项（已上传成功）

#### Scenario: 互斥与节流
- **WHEN** syncUploadStatus 正在执行或距上次执行不足 5 秒
- **THEN** 跳过本次调用，返回 (0, 0)

### Requirement: 上传进度跟踪
系统 SHALL 通过 @Published 属性实时暴露上传状态。

#### Scenario: 上传进行中
- **WHEN** 正在上传某个文件的 chunks
- **THEN** currentUploadFileName 为当前文件名，uploadProgress 按 uploadedChunks.count / totalChunks 计算，uploadSpeed 通过已上传 chunk 数 * chunkSize / 耗时 计算，每 5 个 chunk 或最后一个 chunk 时更新

#### Scenario: 上传空闲
- **WHEN** 队列处理完毕或无网络
- **THEN** currentUploadFileName 为 nil，uploadProgress 和 uploadSpeed 为 0

### Requirement: 队列处理增强
processQueue SHALL 通过 isProcessingQueue 互斥锁和 processingKeys 去重防止并发问题。

#### Scenario: processNextItem 批量清理
- **WHEN** 遍历队列发现文件不存在或大小为 0
- **THEN** 批量移除无效项，一次性保存

#### Scenario: forceRetryAll
- **WHEN** 用户触发强制重试
- **THEN** 清理无效项、按 deduplicationKey 去重（保留最新）、重置所有 retryCount/uploadId/uploadedChunks

### Requirement: 上传状态查询（供 UI 使用）
系统 SHALL 提供 uploadStatus(for:) 方法和 UploadStatusForUI 枚举，供录音列表 UI 查询每个文件的上传状态。系统维护 confirmedFileNames 持久化集合，仅在上传真正成功后标记文件为已确认。

#### Scenario: 文件在队列中且达到最大重试次数
- **WHEN** 对应 upload 的 retryCount >= maxRetries
- **THEN** 返回 .failed

#### Scenario: 文件正在上传
- **WHEN** currentUploadFileName == fileName
- **THEN** 返回 .uploading

#### Scenario: 文件在队列中等待上传
- **WHEN** 文件在 pendingUploads 中但非当前上传文件且 retryCount < maxRetries
- **THEN** 返回 .pending

#### Scenario: 文件不在队列中且已确认上传
- **WHEN** fileName 不在 pendingUploads 中且在 confirmedFileNames 集合中
- **THEN** 返回 .uploaded

#### Scenario: 文件不在队列中且未确认
- **WHEN** fileName 不在 pendingUploads 中且不在 confirmedFileNames 集合中
- **THEN** 返回 .pending（避免误显示为已上传）

### Requirement: 已确认上传持久化
系统 SHALL 维护 confirmedFileNames（Set<String>）集合，持久化到 `iphone_confirmed_uploads.json`，记录真正上传成功的文件名。

#### Scenario: 上传成功后标记确认
- **WHEN** uploadToVault 成功完成，从 pendingUploads 中移除上传项
- **THEN** 调用 markFileConfirmed(fileName) 将文件名加入 confirmedFileNames 并持久化

#### Scenario: App 启动加载确认集合
- **WHEN** iPhoneVaultUploader 初始化
- **THEN** 从 `iphone_confirmed_uploads.json` 加载 confirmedFileNames 集合

#### Scenario: 4xx 错误不移除队列
- **WHEN** 上传返回 400/403/422 等不可恢复的客户端错误
- **THEN** 将 retryCount 设为 maxRetries（标记为 failed），保留在队列中而非移除，避免 UI 误显示为已上传

### Requirement: 后台上传支持（三层策略）
系统 SHALL 通过三层策略最大化后台上传能力。

#### Scenario: 第一层 — UIBackgroundTask 过渡延长
- **WHEN** App 进入后台（applicationDidEnterBackground）且 pendingCount > 0
- **THEN** MUST 申请 UIBackgroundTask（约 30 秒执行时间）
- **THEN** MUST 立即调用 forceRetryAll() 触发上传队列
- **THEN** MUST 同时调用 scheduleAudioUploadTask() 提交 BGProcessingTaskRequest
- **THEN** 25 秒后自动结束 UIBackgroundTask

#### Scenario: 第二层 — BGProcessingTask 持续上传
- **WHEN** 系统在后台唤醒 App 执行 BGProcessingTask（com.hemory.audioUpload）
- **THEN** MUST 先调用 syncUploadStatus() 同步服务端状态
- **THEN** MUST 调用 forceRetryAll() 触发上传队列
- **THEN** MUST 持续等待（每 5 秒轮询 pendingCount 和 isUploading）直到队列清空或 task 过期
- **THEN** 无待上传项时直接完成，不重新调度

#### Scenario: BGProcessingTask 过期自动重新调度
- **WHEN** BGProcessingTask expirationHandler 被系统调用
- **THEN** MUST 标记 task 完成（success: false）
- **THEN** 若 pendingCount > 0，MUST 调用 scheduleAudioUploadTask() 重新调度下一次后台任务

#### Scenario: 第三层 — finishProcessing 自动调度
- **WHEN** 上传队列处理结束但仍有待上传项（pendingUploads 非空）
- **THEN** MUST 调用 BackgroundTaskManager.scheduleAudioUploadTask() 确保后台继续上传

#### Scenario: 上传速度格式化
- **WHEN** 需要显示上传速度
- **THEN** iPhoneVaultUploader.formatSpeed() 将 bytes/sec 格式化为 "xxx KB/s"（<1MB/s）或 "x.x MB/s"（>=1MB/s）
