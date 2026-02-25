# Upload Concurrency Control

> spec.local.watchapp.inf.upload-concurrency-control

## Purpose

防止 VaultUploader 中同一文件被多个并发流程同时上传，避免内存暴涨导致 watchOS OOM kill。

## ADDED Requirements

### Requirement: syncUploadStatus 互斥执行
VaultUploader.syncUploadStatus() MUST 保证同一时刻只有一个实例在执行。

#### Scenario: 首次调用正常执行
- **WHEN** syncUploadStatus() 被调用且当前没有其他 sync 在执行
- **THEN** MUST 设置 isSyncing = true
- **THEN** MUST 正常执行 sync 逻辑
- **THEN** MUST 在函数退出时（包括异常路径）设置 isSyncing = false

#### Scenario: 并发调用被跳过
- **WHEN** syncUploadStatus() 被调用但已有另一个 sync 在执行（isSyncing == true）
- **THEN** MUST 立即返回，不执行任何 sync 逻辑
- **THEN** MUST 记录 debug 日志 "syncUploadStatus skipped — already syncing"

### Requirement: 上传 item 级别去重
VaultUploader MUST 跟踪正在上传的文件，防止同一文件被并发处理。

#### Scenario: 开始处理时注册 key
- **WHEN** doProcessItem() 开始处理一个上传项
- **THEN** MUST 将该项的 deduplicationKey 加入 processingKeys Set
- **THEN** MUST 在上传完成（成功或失败）后从 processingKeys 中移除

#### Scenario: 重复 key 被跳过
- **WHEN** doProcessItem() 检测到该项的 deduplicationKey 已在 processingKeys 中
- **THEN** MUST 跳过该项，不发起任何网络请求
- **THEN** MUST 记录 warning 日志 "skipping duplicate upload: {key}"
- **THEN** MUST 继续处理队列中的下一项

#### Scenario: 异常退出时清理 key
- **WHEN** doProcessItem() 因异常（网络错误、文件读取失败等）退出
- **THEN** MUST 确保该项的 deduplicationKey 从 processingKeys 中移除
- **THEN** MUST NOT 导致 key 泄漏（永久留在 Set 中阻止后续上传）

### Requirement: forceRetryAll 不触发并行 processQueue
forceRetryAll() MUST 确保不会与已在运行的 processQueue 产生并行上传。

#### Scenario: processQueue 已在运行时跳过
- **WHEN** forceRetryAll() 调用 processQueue() 但 isProcessingQueue == true
- **THEN** MUST 跳过 processQueue() 调用
- **THEN** 已在运行的 processQueue 会自然处理新入队的项
