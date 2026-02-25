# Upload Queue Cleanup

> spec.local.watchapp.inf.upload-queue-cleanup

## Purpose

自动清理 VaultUploader 中无效的上传项（文件已删除、不可读），避免"幽灵"上传项无限循环重试浪费资源。

## ADDED Requirements

### Requirement: 文件不存在的上传项立即永久移除
VaultUploader MUST 在检测到上传文件不存在时立即从队列中永久移除该项。

#### Scenario: doProcessItem 中文件不存在
- **WHEN** doProcessItem() 检测到文件不存在（FileManager.fileExists 返回 false）
- **THEN** MUST 从 pendingUploads 中移除该项
- **THEN** MUST 持久化更新后的队列到 pending_uploads.json
- **THEN** MUST 记录 warning 日志包含文件名和路径
- **THEN** MUST 继续处理队列中的下一项

#### Scenario: doProcessItem 中文件为空或不可读
- **WHEN** doProcessItem() 检测到文件大小为 0 或无法读取属性
- **THEN** MUST 从 pendingUploads 中移除该项
- **THEN** MUST 持久化更新后的队列
- **THEN** MUST 记录 error 日志包含文件名和路径

### Requirement: syncUploadStatus re-enqueue 前校验文件存在性
syncUploadStatus() 在将未上传的文件重新入队前 MUST 校验文件是否存在。

#### Scenario: re-enqueue 时文件存在
- **WHEN** syncUploadStatus() 发现服务端没有某个本地标记为 uploaded 的文件，需要 re-enqueue
- **THEN** MUST 先检查本地文件是否存在
- **THEN** 文件存在时 MUST 正常 re-enqueue

#### Scenario: re-enqueue 时文件不存在
- **WHEN** syncUploadStatus() 需要 re-enqueue 但本地文件不存在
- **THEN** MUST NOT 将该项加入队列
- **THEN** MUST 记录 info 日志 "skipping re-enqueue for missing file: {fileName}"
- **THEN** MUST 保留该录音在 RecordingManager 中的 uploaded 状态（服务端可能已有）

### Requirement: forceRetryAll 清理无效项
forceRetryAll() MUST 在重试前清理队列中文件已不存在的项。

#### Scenario: 清理后队列缩小
- **WHEN** forceRetryAll() 执行时队列中有文件已删除的项
- **THEN** MUST 移除所有文件不存在的项
- **THEN** MUST 记录 info 日志 "purged N missing file(s)"
- **THEN** MUST 仅对剩余有效项执行重试
