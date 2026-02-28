## 1. 数据模型升级

- [x] 1.1 升级 PendingiPhoneUpload：增加 userId、uploadId（String?）、uploadedChunks（Set<Int>）字段，实现 Codable 向后兼容（旧 JSON 缺失字段用默认值）
- [x] 1.2 增加 iPhoneVaultUploader 的 @Published 属性：uploadProgress（Double）、uploadSpeed（Double）、currentUploadFileName（String?）、isNetworkAvailable、isWiFi
- [x] 1.3 增加 allowCellularOnce 标志，支持蜂窝手动放行

## 2. Vault 地址解析

- [x] 2.1 实现 getVaultURL() — 从 AuthManager 获取 endpoint 列表，按 LAN → tunnel → fallback 优先级排序
- [x] 2.2 实现 probeLAN() — GET /health，2 秒超时探测 LAN 可达性
- [x] 2.3 实现 resolved URL 缓存（2 分钟 TTL）和 invalidateResolvedURL()

## 3. 分块断点上传

- [x] 3.1 实现 uploadToVault() 主流程：init → chunk → complete → finalize，参考 Watch VaultUploader 结构
- [x] 3.2 init 阶段：POST /ingest/audio/init，传入 user_id、base_name、segment_index、recorded_at、duration_ms、source、total_size、file_crc32，获取 upload_id
- [x] 3.3 chunk 阶段：PUT /ingest/audio/chunk，512KB 分块，multipart 上传，每块带 chunk_crc32，跳过 uploadedChunks 中已有的 chunk
- [x] 3.4 complete 阶段：POST /ingest/audio/complete，带 upload_id 和 file_crc32
- [x] 3.5 finalize 阶段：POST /ingest/audio/{user_id}/{base_name}/finalize，仅 isLastSegment=true 时调用
- [x] 3.6 每个 chunk 上传成功后持久化 uploadedChunks 到队列 JSON（每 3 个 chunk 或最后一个 chunk 时写入）
- [x] 3.7 实现 CRC32 流式计算（复用 CRC32.swift），避免整文件加载到内存
- [x] 3.8 实现 UploadProgressDelegate 跟踪上传进度和速度

## 4. 队列处理增强

- [x] 4.1 重构 processQueue()：增加 isProcessingQueue 互斥锁、processingKeys 去重
- [x] 4.2 实现 processNextItem()：批量清理无效项（文件不存在/为空），验证 userId 一致性
- [x] 4.3 实现 handleUploadError()：区分 authError、networkError、clientError、serverError、sessionValidationUnavailable，按类型处理
- [x] 4.4 404 特殊处理：清除 uploadId/uploadedChunks 重试（服务端 session 丢失场景）
- [x] 4.5 401 处理：token 刷新后重试，刷新失败暂停队列
- [x] 4.6 实现 forceRetryAll()：清理无效项、去重、重置所有 retryCount

## 5. 网络监控与 Wi-Fi Only

- [x] 5.1 重构网络监控：按需启停 NWPathMonitor（队列非空时启动，空时停止）
- [x] 5.2 Wi-Fi Only 逻辑：读取 UserDefaults("wifiOnlyUpload")，蜂窝下跳过 processQueue
- [x] 5.3 蜂窝手动放行：allowCellularOnce 标志，切回 Wi-Fi 后重置
- [x] 5.4 网络恢复时重置已暂停项的 retryCount，延迟 2 秒触发 processQueue

## 6. userId 绑定与账号切换

- [x] 6.1 enqueueUpload 时从 AuthManager 获取当前用户 ID，写入 upload 项的 userId
- [x] 6.2 processNextItem 时校验 upload.userId 与当前用户一致，不一致则移除
- [x] 6.3 监听 auth token 刷新通知，检测账号切换，批量清除旧用户上传项
- [x] 6.4 loadPendingUploads 时迁移旧版无 userId 的项（补齐当前用户 ID）

## 7. 服务端状态同步

- [x] 7.1 实现 syncUploadStatus()：GET /ingest/audio/segments 获取服务端已上传列表
- [x] 7.2 对比逻辑：服务端有但本地未标记 → 从队列移除；本地标记已上传但服务端无 → 重新入队
- [x] 7.3 互斥 + 节流：isSyncing 标志 + 5 秒最小间隔

## 8. source 来源标记

- [x] 8.1 iPhoneRecordingViewModel 中 enqueueUpload 调用改为 source: "iphone_recorded"
- [x] 8.2 AudioImportProcessor 中 enqueueUpload 调用改为 source: "iphone_imported"
- [x] 8.3 验证 init 请求 body 中 source 字段正确传递

## 9. 上传状态 UI

- [x] 9.1 iPhoneRecordingsView 增加 @ObservedObject iPhoneVaultUploader.shared 订阅
- [x] 9.2 实现全局上传状态条组件：进度条、当前文件名、已上传数/总数、实时速度
- [x] 9.3 状态条三态显示：上传中 / 离线等待 / Wi-Fi 等待（含蜂窝放行按钮）
- [x] 9.4 实现 session 行上传状态图标：pending(灰)、uploading(蓝+旋转)、uploaded(绿)、failed(红)
- [x] 9.5 状态判定逻辑：查询 uploader 队列匹配 fileName，不在队列中视为 uploaded
- [x] 9.6 失败图标点击触发 retryUpload(fileName:)
- [x] 9.7 上传速度格式化：<1MB/s 显示 KB/s，>=1MB/s 显示 MB/s

## 10. 后台上传

- [x] 10.1 创建 URLSession background configuration 用于 chunk 上传
- [x] 10.2 在 AppDelegate / HemoryApp 中注册 BGProcessingTask 标识符
- [x] 10.3 App 进入后台时提交 BGProcessingTask 请求
- [x] 10.4 BGTask handler 中检查队列并调用 processQueue()

## 11. 上传状态准确性

- [x] 11.1 增加 confirmedFileNames（Set<String>）持久化集合，记录真正上传成功的文件名
- [x] 11.2 uploadStatus(for:) 改为：不在队列且在 confirmedFileNames 中返回 .uploaded，不在队列且不在 confirmedFileNames 中返回 .pending
- [x] 11.3 4xx 错误处理改为 retryCount = maxRetries（标记 failed），不移除队列
- [x] 11.4 持久化 confirmedFileNames 到 iphone_confirmed_uploads.json

## 12. Vault 地址智能解析

- [x] 12.1 AuthManager 增加 VaultEndpointType 枚举（lan/tunnel/loopback + priority）和 VaultEndpoint 结构体
- [x] 12.2 AuthManager 增加 fetchVaultEndpoints() 方法，调用 Router API /api/v1/auth/session/vault-endpoint
- [x] 12.3 getVaultURL() 重构：从 AuthManager 获取 endpoint 列表，按 LAN → tunnel → fallback 优先级解析
- [x] 12.4 endpoint 列表缓存 5 分钟（endpointsCacheTTL），resolved URL 缓存 2 分钟（resolvedURLTTL）
- [x] 12.5 网络变化（恢复或 Wi-Fi 切换）时清除 endpoint 和 resolved URL 缓存

## 13. 录音列表懒加载与刷新重试

- [x] 13.1 增加 allSessions 状态存储全部 session，displayedCount 控制分页显示（pageSize=20）
- [x] 13.2 滚动到最后一条 session 时自动加载更多（onAppear + displayedCount += pageSize）
- [x] 13.3 刷新按钮先调用 forceRetryAll() 再 loadSessions()，强制重试失败上传
- [x] 13.4 头部统计基于 allSessions 而非分页子集

## 14. 网络可用性检测时序

- [x] 14.1 enqueueUpload 中延迟 1 秒后调用 processQueue()，等待 NWPathMonitor 报告网络状态
