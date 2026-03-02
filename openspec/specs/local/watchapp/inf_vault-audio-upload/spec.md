# Vault Audio Upload

> spec.local.watchapp.inf.vault-audio-upload

## Purpose

定义 Watch App 上传录音文件到 Vault 服务器的规范，确保每个子录音文件完整可靠上传，支持离线缓存、失败重试、幂等性。

## Requirements

### Requirement: 音频文件上传到 Vault
Watch App SHALL 将录音文件通过 HTTP multipart/form-data 上传到 Vault 的 `/ingest/audio` 端点。

#### Scenario: 成功上传录音文件
- **WHEN** Watch App 完成一个子录音（30 分钟或用户停止）
- **THEN** MUST 将文件通过 POST `/ingest/audio` 上传到 Vault
- **THEN** MUST 在请求中包含 file（.aac 文件，ADTS 格式）、user_id、conv_id、segment_index、recorded_at、duration_ms、source
- **THEN** MUST 设置 Content-Type 为 `audio/aac` 或 `audio/aacp`
- **THEN** Vault 返回 201 时标记上传成功

#### Scenario: 向后兼容历史 M4A 文件
- **WHEN** 上传队列中存在历史 `.m4a` 文件
- **THEN** MUST 支持上传 M4A 文件，Content-Type 为 `audio/mp4`
- **THEN** Vault 端 MUST 同时接受 `.aac` 和 `.m4a` 文件

#### Scenario: 上传失败进入重试队列
- **WHEN** 上传请求失败（网络错误、5xx 响应、超时）
- **THEN** MUST 将任务加入离线队列并持久化到本地存储
- **THEN** MUST 记录失败原因和重试次数

### Requirement: JWT 认证
上传请求 MUST 使用 JWT access token 进行认证。

#### Scenario: 携带有效 JWT token
- **WHEN** 发起上传请求
- **THEN** MUST 在 Authorization header 中携带 `Bearer <access_token>`
- **THEN** MUST 从 AuthManager 获取当前有效的 access token

#### Scenario: Token 过期时自动刷新
- **WHEN** 上传前检测到 access token 已过期或即将过期（剩余时间 < 5 分钟）
- **THEN** MUST 先调用 AuthManager 刷新 token
- **THEN** 刷新成功后使用新 token 发起上传
- **THEN** 刷新失败时将任务加入离线队列，等待用户重新登录

#### Scenario: 401 响应时刷新 token 并重试
- **WHEN** 上传请求返回 401
- **THEN** MUST 调用 AuthManager 刷新 token
- **THEN** 使用新 token 重试上传一次
- **THEN** 仍然失败则加入离线队列

### Requirement: 离线缓存队列
上传失败或离线时，系统 MUST 将任务加入可重试队列并持久化。

#### Scenario: 离线时加入队列
- **WHEN** 网络不可用时触发上传
- **THEN** MUST 将任务加入离线队列
- **THEN** MUST 持久化队列到本地 JSON 文件（`pending_uploads.json`）

#### Scenario: 网络恢复时自动处理队列
- **WHEN** 网络从不可用变为可用
- **THEN** MUST 自动开始处理离线队列中的任务
- **THEN** MUST 按 FIFO 顺序逐个上传

#### Scenario: App 重启后恢复队列
- **WHEN** App 启动
- **THEN** MUST 从本地存储加载离线队列
- **THEN** MUST 在网络可用时自动处理队列

### Requirement: 失败重试机制
上传失败时 MUST 支持自动重试，使用指数退避策略。

#### Scenario: 指数退避重试
- **WHEN** 上传失败
- **THEN** MUST 使用指数退避策略重试：1s, 2s, 4s, 8s, 16s, 32s, 64s, 128s, 256s, 512s
- **THEN** 最多重试 10 次
- **THEN** 超过最大重试次数后标记为永久失败

#### Scenario: 可恢复错误立即重试
- **WHEN** 遇到可恢复错误（网络超时、5xx 响应）
- **THEN** MUST 立即加入重试队列

#### Scenario: 不可恢复错误不重试
- **WHEN** 遇到不可恢复错误（400、403、404、422）
- **THEN** MUST 标记为永久失败，不加入重试队列
- **THEN** MUST 记录错误日志供调试

#### Scenario: 网络不可用时暂停队列处理
- **WHEN** 上传失败且网络监控显示网络不可用
- **THEN** MUST 立即暂停队列处理，设置状态为 offline
- **THEN** MUST NOT 继续处理队列中的其他任务
- **THEN** MUST 等待网络恢复后自动恢复队列处理

#### Scenario: HTTP 502/504 视为网络错误
- **WHEN** 上传请求返回 HTTP 502 Bad Gateway 或 504 Gateway Timeout
- **THEN** MUST 将其归类为网络错误（networkError）而非服务器错误
- **THEN** MUST 触发网络恢复等待策略，而非立即重试
- **THEN** MUST 记录错误日志包含状态码和响应体前 200 字符

### Requirement: 幂等性保证
上传队列 MUST 以 conv_id + segment_index 去重，避免重复上传。

#### Scenario: 同一文件重复失败只保留一个队列项
- **WHEN** 同一 conv_id + segment_index 的文件连续上传失败
- **THEN** 队列中仅保留一个对应任务
- **THEN** MUST 更新该任务的重试次数和最后尝试时间

#### Scenario: 已上传成功的文件不再重复上传
- **WHEN** 队列中的任务上传成功
- **THEN** MUST 从队列中移除该任务
- **THEN** MUST 更新持久化存储

### Requirement: 上传前文件校验
上传前系统 MUST 校验待上传文件存在且可读。

#### Scenario: 文件不存在时跳过上传
- **WHEN** 上传触发时发现文件不存在或不可读
- **THEN** MUST 从队列中移除该任务
- **THEN** MUST 标记录音状态为 .failed，防止 syncUploadStatus 再次 re-enqueue
- **THEN** MUST 记录警告日志

#### Scenario: 文件损坏时跳过上传
- **WHEN** 文件存在但无法读取或大小为 0
- **THEN** MUST 从队列中移除该任务
- **THEN** MUST 标记录音状态为 .failed，防止 syncUploadStatus 再次 re-enqueue
- **THEN** MUST 记录错误日志

#### Scenario: syncUploadStatus re-enqueue 时检查文件大小
- **WHEN** syncUploadStatus() 准备 re-enqueue 一个录音
- **THEN** MUST 检查文件是否存在
- **THEN** MUST 检查文件大小是否大于 0
- **THEN** 文件不存在或大小为 0 时跳过 re-enqueue 并记录日志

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

### Requirement: Vault URL 获取容错
系统 MUST 在获取 Vault endpoint 失败时使用 fallback URL，避免阻塞上传流程。

#### Scenario: fetchVaultEndpoints 失败时立即使用 fallback
- **WHEN** getVaultURL() 调用 fetchVaultEndpoints() 失败（网络错误、HTTP 502 等）
- **THEN** MUST 立即返回 fallback URL（从 WatchAuthManager.getVaultEndpoint() 获取）
- **THEN** MUST 缓存 fallback URL 及其过期时间，避免重复获取
- **THEN** MUST NOT 继续执行 LAN 探测或 tunnel 查找
- **THEN** MUST 记录 warning 日志包含失败原因

#### Scenario: uploadToVault 捕获 getVaultURL 异常
- **WHEN** uploadToVault() 调用 getVaultURL() 时发生异常
- **THEN** MUST 捕获异常并转换为 UploadError.networkError
- **THEN** MUST 记录 error 日志包含异常信息
- **THEN** MUST 触发正常的错误处理流程（重试或暂停队列）

### Requirement: App 生命周期自动触发上传状态刷新
系统 MUST 在 App 进入前台时自动触发上传状态刷新和队列处理，确保后台上传正常工作。

#### Scenario: App 启动时自动触发上传状态刷新
- **WHEN** App 启动且 scenePhase 变为 .active
- **THEN** MUST 检查是否有有效 JWT token
- **THEN** MUST 检查是否正在录音（录音中不触发）
- **THEN** MUST 调用 syncUploadStatus() 刷新上传状态
- **THEN** MUST 调用 forceRetryAll() 触发上传队列处理

#### Scenario: 从后台返回前台时自动触发上传状态刷新
- **WHEN** App 从后台返回前台且 scenePhase 变为 .active
- **THEN** MUST 检查是否有有效 JWT token
- **THEN** MUST 检查是否正在录音（录音中不触发）
- **THEN** MUST 调用 syncUploadStatus() 刷新上传状态
- **THEN** MUST 调用 forceRetryAll() 触发上传队列处理

#### Scenario: 录音中不触发自动上传状态刷新
- **WHEN** scenePhase 变为 .active 但正在录音
- **THEN** MUST NOT 触发上传状态刷新，避免干扰录音

### Requirement: 上传进度反馈
系统 SHOULD 提供上传进度反馈供 UI 展示。

#### Scenario: 发布上传状态
- **WHEN** 上传状态变化（idle/uploading/success/failed/offline）
- **THEN** MUST 通过 @Published 属性发布状态更新
- **THEN** UI 可订阅状态变化并展示

#### Scenario: 发布队列统计
- **WHEN** 离线队列变化
- **THEN** MUST 发布待上传任务数量
- **THEN** MUST 发布已上传任务数量

### Requirement: 上传状态刷新避免 UI 阻塞
syncUploadStatus() MUST 使用批量操作避免频繁主线程 I/O，确保 UI 流畅。

#### Scenario: 批量更新录音上传状态
- **WHEN** syncUploadStatus() 需要更新多个录音的上传状态
- **THEN** MUST 先收集所有状态变更到数组
- **THEN** MUST 最后一次性调用 batchUpdateUploadStatus() 批量更新
- **THEN** MUST NOT 在循环中逐个调用 updateUploadStatus()（每次都触发 saveRecordings）

#### Scenario: 批量清理 pending 队列
- **WHEN** syncUploadStatus() 需要从 pending 队列中移除已上传的文件
- **THEN** MUST 先收集所有需要移除的文件名
- **THEN** MUST 最后一次性在 MainActor 上批量移除并保存
- **THEN** MUST NOT 在循环中逐个 await MainActor.run 切换

#### Scenario: 一次性读取 pending 队列快照
- **WHEN** syncUploadStatus() 需要检查文件是否在 pending 队列中
- **THEN** MUST 在循环前一次性读取 pending 队列快照（Set<String>）
- **THEN** MUST NOT 在循环中每次 await MainActor.run 查询

### Requirement: @Published 属性必须在主线程更新
VaultUploader 和 RecordingManager 的 @Published 属性 MUST 在主线程上更新，避免 SwiftUI 运行时警告。

#### Scenario: 错误处理在主线程执行
- **WHEN** 上传错误处理需要更新 status、pendingUploads 等 @Published 属性
- **THEN** handleUploadError() MUST 标记为 @MainActor
- **THEN** MUST NOT 在后台线程直接修改 @Published 属性

### Requirement: 上传队列状态同步
系统 MUST 确保上传队列状态与实际上传任务保持同步，避免并发破坏队列完整性。

#### Scenario: forceRetryAll 不中断正在进行的上传
- **WHEN** forceRetryAll() 被调用时队列正在处理上传任务
- **THEN** MUST 检查 isProcessingQueue 标志
- **THEN** MUST 跳过执行并记录日志 "forceRetryAll skipped — queue already processing"
- **THEN** MUST NOT 重置 isProcessingQueue 标志
- **THEN** MUST NOT 调用 processQueue() 触发新的队列处理

#### Scenario: 上传成功时按 key 移除队列项
- **WHEN** 文件上传成功需要从队列中移除
- **THEN** MUST 使用 deduplicationKey 查找队列项：firstIndex(where: { $0.deduplicationKey == key })
- **THEN** MUST 使用 remove(at: index) 移除找到的项
- **THEN** MUST NOT 使用 removeFirst() 直接移除队首项（可能已被并发修改）

#### Scenario: 上传失败时按 key 更新队列项
- **WHEN** 文件上传失败需要更新重试计数或移除队列项
- **THEN** MUST 使用 deduplicationKey 查找队列项：firstIndex(where: { $0.deduplicationKey == key })
- **THEN** MUST 更新或移除找到的项
- **THEN** MUST NOT 使用 pendingUploads[0] 直接访问队首项（可能已被并发修改）
- **THEN** 如果队列项未找到，MUST 记录 warning 日志并跳过处理

#### Scenario: processingKeys 去重检查不删除 in-flight 项
- **WHEN** processNextItem() 扫描队列发现队首项正在被其他流程上传（key 在 processingKeys 中）
- **THEN** MUST 使用 break 停止扫描，等待正在上传的任务完成
- **THEN** MUST NOT 使用 removeFirst() 删除该项（会误删正在上传的任务）
- **THEN** MUST 记录 warning 日志 "item already processing: {key}, stopping scan"

#### Scenario: chunk 上传进度持久化按 key 查找
- **WHEN** 分块上传过程中需要持久化 uploadId 或 uploadedChunks
- **THEN** MUST 使用 deduplicationKey 查找队列项：firstIndex(where: { $0.deduplicationKey == upload.deduplicationKey })
- **THEN** MUST 更新找到的项并调用 savePendingUploads()
- **THEN** MUST NOT 使用 pendingUploads[0] 直接访问队首项（可能已被并发修改）

#### Scenario: 队列项未找到时优雅降级
- **WHEN** 按 key 查找队列项失败（firstIndex 返回 nil）
- **THEN** MUST 记录 warning 日志 "upload item not found in queue: {key}"
- **THEN** MUST 设置 isProcessingQueue = false
- **THEN** MUST 调用 processNextItem() 继续处理队列
- **THEN** MUST NOT 崩溃或抛出异常

### Requirement: 0-byte 文件源头过滤
系统 MUST 在录音注册和加载阶段过滤掉 0-byte 文件，防止它们进入上传队列。

#### Scenario: 孤儿文件恢复时过滤空文件
- **WHEN** fixOrphanedRecordings() 恢复孤儿文件并调用 finalizeOrphanedFile()
- **THEN** MUST 检查恢复后的文件大小是否大于 0
- **THEN** 文件大小为 0 时 MUST 删除该文件并跳过注册
- **THEN** MUST 记录 warning 日志
- **THEN** MUST NOT 将空文件注册到录音列表或加入上传队列

#### Scenario: 录音列表加载时过滤空文件
- **WHEN** RecordingManager.loadRecordings() 从持久化存储加载录音列表
- **THEN** MUST 检查每个录音文件是否存在
- **THEN** MUST 检查每个录音文件大小是否大于 0
- **THEN** 文件不存在或大小为 0 时 MUST 从列表中移除并记录 warning 日志
- **THEN** 有记录被清理时 MUST 保存更新后的列表

### Requirement: chunk 上传进度持久化节流
系统 SHOULD 减少 chunk 上传过程中的磁盘 I/O 和主线程切换频率，降低主线程压力。

#### Scenario: 节流 MainActor 切换和 savePendingUploads 调用
- **WHEN** 分块上传过程中每个 chunk 完成
- **THEN** SHOULD 每 5 个 chunk 或最后一个 chunk 时才切换到 MainActor 更新 UI 和调用 savePendingUploads()
- **THEN** MUST 始终在内存中更新 uploadedChunks（不受节流影响）
- **THEN** 断点续传时最多丢失 4 个 chunk 的进度（可接受）

### Requirement: 动态 chunk 大小策略
系统 SHALL 根据当前 Vault 连接类型（LAN/WAN）动态选择 chunk 大小，LAN 下使用更大的 chunk 以减少 HTTP 往返开销。

#### Scenario: LAN 连接使用 2MB chunk
- **WHEN** WatchAuthManager.isResolvedLAN 为 true（当前 Vault URL 为局域网地址）
- **THEN** chunkSize MUST 为 2 * 1024 * 1024（2MB）
- **THEN** 日志 MUST 输出 chunkSize 和连接类型（LAN）

#### Scenario: WAN 连接使用 512KB chunk
- **WHEN** WatchAuthManager.isResolvedLAN 为 false（当前 Vault URL 为 tunnel 或 fallback）
- **THEN** chunkSize MUST 为 512 * 1024（512KB）
- **THEN** 日志 MUST 输出 chunkSize 和连接类型（WAN）

#### Scenario: chunk 大小在上传开始时确定
- **WHEN** uploadToVault() 开始执行
- **THEN** MUST 在计算 totalChunks 前查询 isResolvedLAN 确定 chunkSize
- **THEN** 同一文件的所有 chunk MUST 使用相同的 chunkSize（上传过程中不切换）

### Requirement: 后台上传支持
系统 MUST 在 Apple watchOS 规范允许的范围内最大化后台上传能力，确保录音结束后即使用户不看屏幕也能继续上传。

#### Scenario: 录音结束后启动上传 ExtendedRuntimeSession
- **WHEN** 用户停止录音且有待上传文件
- **THEN** MUST 停止录音 ExtendedRuntimeSession 后立即启动上传专用 ExtendedRuntimeSession
- **THEN** 上传 ExtendedRuntimeSession 使用 physical-therapy 类型，支持最长 1 小时后台执行
- **THEN** 上传 ExtendedRuntimeSession 启动后 MUST 立即调用 forceRetryAll() 开始上传
- **THEN** 上传队列清空后 MUST 自动停止上传 ExtendedRuntimeSession

#### Scenario: 进入后台时立即触发上传队列
- **WHEN** App scenePhase 变为 .background 且有待上传文件
- **THEN** MUST 立即调用 forceRetryAll() 触发上传队列处理
- **THEN** MUST 注册 Background App Refresh（uploadQueueRefresh）以便系统后续唤醒继续上传

#### Scenario: Background App Refresh 触发上传
- **WHEN** 系统触发 uploadQueueRefresh Background App Refresh
- **THEN** MUST 检查 JWT token 有效性
- **THEN** MUST 调用 syncUploadStatus() 同步上传状态
- **THEN** MUST 调用 forceRetryAll() 处理上传队列
- **THEN** 仍有待上传项时 MUST 注册下一次 Background App Refresh（15 分钟后）

#### Scenario: 上传 ExtendedRuntimeSession 过期后降级
- **WHEN** 上传 ExtendedRuntimeSession 过期或被系统终止
- **THEN** 仍有待上传项时 MUST 注册 Background App Refresh 继续上传
- **THEN** MUST NOT 在 session 过期后尝试立即重启 session（避免系统限制）
