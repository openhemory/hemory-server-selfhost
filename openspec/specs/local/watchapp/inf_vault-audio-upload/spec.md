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
- **THEN** MUST 记录警告日志

#### Scenario: 文件损坏时跳过上传
- **WHEN** 文件存在但无法读取或大小为 0
- **THEN** MUST 从队列中移除该任务
- **THEN** MUST 记录错误日志

### Requirement: 网络状态监控
系统 MUST 监控网络状态，网络恢复时自动处理离线队列。

#### Scenario: 监听网络状态变化
- **WHEN** App 运行中
- **THEN** MUST 使用 NWPathMonitor 监听网络状态
- **THEN** MUST 在网络状态变化时更新内部状态

#### Scenario: 网络恢复时触发队列处理
- **WHEN** 网络从不可用变为可用
- **THEN** MUST 延迟 2 秒后开始处理离线队列
- **THEN** MUST 避免同时处理多个上传任务（串行上传）

### Requirement: App 生命周期自动触发上传同步
系统 MUST 在 App 进入前台时自动触发上传状态同步和队列处理，确保后台上传正常工作。

#### Scenario: App 启动时自动触发同步
- **WHEN** App 启动且 scenePhase 变为 .active
- **THEN** MUST 检查是否有有效 JWT token
- **THEN** MUST 检查是否正在录音（录音中不触发）
- **THEN** MUST 调用 syncUploadStatus() 同步服务端状态
- **THEN** MUST 调用 forceRetryAll() 触发上传队列处理

#### Scenario: 从后台返回前台时自动触发同步
- **WHEN** App 从后台返回前台且 scenePhase 变为 .active
- **THEN** MUST 检查是否有有效 JWT token
- **THEN** MUST 检查是否正在录音（录音中不触发）
- **THEN** MUST 调用 syncUploadStatus() 同步服务端状态
- **THEN** MUST 调用 forceRetryAll() 触发上传队列处理

#### Scenario: 录音中不触发自动同步
- **WHEN** scenePhase 变为 .active 但正在录音
- **THEN** MUST NOT 触发上传同步，避免干扰录音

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

### Requirement: 上传状态同步避免 UI 阻塞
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
