## ADDED Requirements

### Requirement: 录音来源标记
iPhone 端录音上传时 SHALL 根据录音来源类型设置 source 字段值，用于 Vault 服务端区分数据来源。

#### Scenario: iPhone 直接录制的音频
- **WHEN** iPhoneRecordingViewModel 录音完成，调用 iPhoneVaultUploader.enqueueUpload
- **THEN** source 字段值 SHALL 为 `iphone_recorded`
- **实现**: iPhoneRecordingViewModel 中 3 处 enqueueUpload 调用（finalizeRecording、stopRecording segment 完成、processExistingRecording）均传入 `source: "iphone_recorded"`

#### Scenario: iPhone 导入的外部音频
- **WHEN** AudioImportProcessor 导入完成，调用 iPhoneVaultUploader.enqueueUpload
- **THEN** source 字段值 SHALL 为 `iphone_imported`
- **实现**: AudioImportProcessor 中 3 处自动入队上传（processTranscode 分段完成后、processAudioImportWithProgress 完成前、processAudioImport 返回前），均通过 `await MainActor.run` 调用 enqueueUpload，传入 `source: "iphone_imported"`

#### Scenario: Watch 录音保持不变
- **WHEN** Watch VaultUploader 上传录音
- **THEN** source 字段值保持为 `watch`（不受本次变更影响）

### Requirement: 导入完成自动入队上传
AudioImportProcessor 在音频导入处理完成后 SHALL 自动将所有 segment 入队到 iPhoneVaultUploader，无需外部调用方手动触发。

#### Scenario: processTranscode 完成后入队
- **WHEN** processTranscode 创建新 segment 后
- **THEN** 遍历新 segment 列表，每个 segment 调用 enqueueUpload（convId 为 "conv_{sessionId}"，isLastSegment 标记最后一个）

#### Scenario: processAudioImportWithProgress 完成后入队
- **WHEN** processAudioImportWithProgress 处理完成、状态设为 .completed 前
- **THEN** 遍历所有 segment 调用 enqueueUpload（convId 为 "conv_{baseName}"）

#### Scenario: processAudioImport 完成后入队
- **WHEN** processAudioImport 处理完成、返回前
- **THEN** 遍历所有 segment 调用 enqueueUpload（convId 为 "conv_{baseName}"）

### Requirement: source 字段传递到 Vault API
enqueueUpload 调用时传入的 source 值 SHALL 原样传递到 Vault `/ingest/audio/init` 请求的 source 字段中。

#### Scenario: init 请求包含正确 source
- **WHEN** 上传流程执行 init 请求
- **THEN** 请求 body 中的 source 字段值与入队时指定的值一致

### Requirement: session metadata 记录来源
iPhoneRecordingSessionMetadata 的 source 字段 SHALL 记录录音来源类型（`recorded` 或 `imported`），用于本地元数据和录音列表展示。

#### Scenario: 录制的 session metadata
- **WHEN** iPhone 录音创建 session metadata
- **THEN** metadata 的 source 字段为 `recorded`

#### Scenario: 导入的 session metadata
- **WHEN** 导入音频创建 session metadata
- **THEN** metadata 的 source 字段为 `imported`
