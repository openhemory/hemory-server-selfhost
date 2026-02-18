## Why

现有 Watch App 上传录音到 Azure 的机制不可靠，存在文件丢失、上传失败等问题。需要重构为上传到 Vault 服务器，移除所有 Azure 相关代码，并确保每个子录音数据都能完整可靠地上传。同时，统一录音分段逻辑，将现有的"55分钟录音切分"和"15分钟上传分段"合并为统一的"30分钟自动分段"机制。

## What Changes

- **移除 Azure 上传**: 删除 `AzureBlobUploader.swift` 及所有 Azure Blob Storage 相关代码（认证、SAS token、REST API 调用、15分钟上传定时器）
- **新增 Vault 上传**: 实现上传到 Vault 服务器的 `/ingest/transcription` 端点，使用 JWT 认证
- **任务队列可靠性**: 确保上传任务队列支持离线缓存、失败重试、幂等性，保证每个子录音文件都能完整上传
- **统一分段逻辑为 30 分钟**: 
  - 将 `maxRecordingDurationSeconds` 从 55 分钟改为 30 分钟
  - 移除 Azure 的 15 分钟上传定时器和 snapshot 机制
  - 录音逻辑：用户点击开始 → 创建主录音 → 每 30 分钟自动保存并加入同步队列 → 新建下一个子录音继续录制 → 直到用户停止或异常中断
  - 异常中断时立即保存当前录音，恢复时新建下一个子录音
- **新增录音会话元数据文件**: 每个主录音会话对应一个 `{baseName}.json` 元数据文件，记录会话级别信息和每个子录音的创建时间等元数据
  - 文件位置：与录音文件同目录 `recordings/{baseName}.json`
  - 主录音创建时生成元数据文件，记录会话开始时间
  - 每个子录音创建时追加该子录音的创建时间到元数据文件
  - 子录音完成时更新其时长、文件大小等信息

## Capabilities

### New Capabilities
- `vault-audio-upload`: Watch App 上传录音文件到 Vault 服务器的能力，包含 JWT 认证、multipart/form-data 上传、离线队列、失败重试机制
- `recording-session-metadata`: 录音会话元数据文件管理，每个主录音对应一个 `{baseName}.json` 文件，记录会话开始时间和每个子录音的创建时间、时长、状态等元数据

### Modified Capabilities
- `inf_azure-segment-upload`: 将现有 Azure 分段上传规范替换为 Vault 上传规范，并将分段时长从 15 分钟改为 30 分钟（需要重命名为 `inf_vault-segment-upload`）
- `app_background-recording`: 修改录音分段逻辑，将 55 分钟切分改为 30 分钟统一分段

## Impact

**代码影响**:
- `app/Hemory Watch App/Services/AzureBlobUploader.swift`: 完全移除或重构为 VaultUploader
- `app/Hemory Watch App/ViewModels/RecordingViewModel.swift`: 
  - 修改上传调用逻辑，从 Azure 切换到 Vault
  - 将 `maxRecordingDurationSeconds` 从 55 分钟改为 30 分钟
  - 移除 Azure 的 15 分钟上传定时器回调 (`setupAzureUploadCallback`, `splitAndUploadSegment`)
  - 简化分段逻辑，统一为 30 分钟自动切分
  - 新增元数据文件管理：主录音创建时生成 JSON 元数据文件，子录音创建/完成时更新元数据
- `app/Hemory Watch App/Models/Recording.swift`: 
  - 更新注释，反映 30 分钟分段机制
  - 新增 `RecordingSessionMetadata` 模型，定义元数据文件结构
- `app/Hemory Watch App/Services/StorageManager.swift`: 新增元数据文件读写方法
- `openspec/specs/local/watchapp/inf_azure-segment-upload/spec.md`: 需要更新或替换为新的 Vault 上传规范
- `openspec/specs/local/watchapp/app_background-recording/spec.md`: 需要更新录音分段时长规范

**API 依赖**:
- 依赖 Vault 的 `POST /ingest/transcription` 端点（已存在）
- 需要 JWT token 认证（Watch App 需要获取并管理 token）

**系统影响**:
- 不再依赖 Azure Blob Storage，降低外部服务依赖
- 上传目标从 Azure 切换到 Vault，需要确保 Vault 服务稳定性和存储容量
- 录音分段时长统一为 30 分钟，简化逻辑，减少文件碎片化
