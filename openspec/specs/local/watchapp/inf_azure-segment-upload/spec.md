# Azure Segment Upload (Deprecated → Vault Upload)

> spec.local.watchapp.inf.azure-segment-upload

## Status

此 spec 已被重构。Azure Blob 上传已移除，录音文件改为上传到 Vault `/ingest/audio`。

## REMOVED Requirements

### Requirement: 15 分钟上传不得影响录音拆分
**Reason**: 统一为 30 分钟分段机制，不再有独立的 15 分钟上传定时器
**Migration**: 移除 `AzureBlobUploader.segmentDurationSeconds` 和 `onSegmentRotate` 回调，录音切分时直接触发上传

### Requirement: 上传时文件必须可读且存在
**Reason**: 迁移到新的 `vault-audio-upload` spec
**Migration**: 参见 `spec.local.watchapp.inf.vault-audio-upload` 的 "上传前文件校验" 要求

### Requirement: 离线缓存队列可重试且幂等
**Reason**: 迁移到新的 `vault-audio-upload` spec
**Migration**: 参见 `spec.local.watchapp.inf.vault-audio-upload` 的 "离线缓存队列" 和 "幂等性保证" 要求

## Replacement

### Requirement: 30 分钟分段上传到 Vault
录音每 30 分钟自动切分时，已完成的子录音文件 MUST 立即加入 Vault 上传队列。

#### Scenario: 30 分钟到达时触发上传
- **WHEN** 录音进行到 30 分钟
- **THEN** 当前录音 MUST 停止并保存文件
- **THEN** 该文件 MUST 立即加入 VaultUploader 的上传队列
- **THEN** 系统 MUST 新建下一个子录音继续录制

#### Scenario: 用户停止时上传最后一段
- **WHEN** 用户手动停止录音（不足 30 分钟）
- **THEN** 当前录音 MUST 保存文件
- **THEN** 该文件 MUST 加入 VaultUploader 的上传队列

#### Scenario: 异常中断时上传当前段
- **WHEN** 录音因异常中断（音频中断、低电量等）
- **THEN** 当前录音 MUST 立即保存文件
- **THEN** 该文件 MUST 加入 VaultUploader 的上传队列
- **THEN** 恢复时新建下一个子录音

### Requirement: 上传目标为 Vault 服务器
所有录音文件 MUST 上传到 Vault 的 `/ingest/audio` 端点，不再上传到 Azure Blob Storage。

#### Scenario: 使用 VaultUploader 上传
- **WHEN** 录音文件需要上传
- **THEN** MUST 调用 VaultUploader.uploadRecording() 方法
- **THEN** MUST NOT 调用 AzureBlobUploader 的任何方法

#### Scenario: 移除 Azure 相关代码
- **WHEN** 重构完成
- **THEN** MUST 删除 `AzureBlobUploader.swift` 文件
- **THEN** MUST 从 RecordingViewModel 移除所有 Azure 相关引用

## See Also

- `spec.local.watchapp.inf.vault-audio-upload` — 完整的 Vault 上传规范
