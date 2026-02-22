# spec.local.vault.inf_audio-metadata

> Vault 音频元数据管理

## ADDED Requirements

### Requirement: Vault SHALL 扩展 audio metadata JSON 格式
Vault MUST 在现有 RecordingSessionMetadata 格式基础上增加 `processing` 字段，记录任务处理状态。

#### Scenario: 新增 processing 字段
- **WHEN** Vault 创建或更新 audio metadata JSON
- **THEN** MUST 包含 `processing` 对象，包含以下字段：`status`（pending/processing/completed/failed）、`worker_id`（处理该任务的 Worker 标识）、`claimed_at`（锁定时间戳）、`last_heartbeat`（最后心跳时间戳）、`completed_at`（完成时间戳）、`error`（错误信息）

#### Scenario: 向后兼容
- **WHEN** Vault 读取旧版 audio metadata JSON（无 `processing` 字段）
- **THEN** MUST 视为 `status=pending`，允许 Worker 声明锁定

#### Scenario: 完整格式示例
- **WHEN** Vault 写入 audio metadata JSON
- **THEN** MUST 符合以下格式：
```json
{
  "schemaVersion": 1,
  "sessionId": "20250220_140000",
  "sessionStartTime": "2025-02-20T14:00:00Z",
  "segments": [
    {
      "segmentIndex": 0,
      "fileName": "20250220_140000.aac",
      "createdAt": "2025-02-20T14:00:00Z",
      "duration": 60,
      "fileSize": 1024000,
      "status": "completed"
    }
  ],
  "processing": {
    "status": "processing",
    "worker_id": "worker-abc123",
    "claimed_at": "2025-02-20T14:01:00Z",
    "last_heartbeat": "2025-02-20T14:05:00Z",
    "completed_at": null,
    "error": null
  }
}
```

### Requirement: Vault SHALL 在音频上传完成后初始化 processing 状态
Vault MUST 在 Watch App 上传音频完成后，自动初始化 `processing.status=pending`。

#### Scenario: 单段音频上传完成
- **WHEN** Watch App 调用 `POST /ingest/audio` 且 `segment_index=0`
- **THEN** Vault MUST 在 audio metadata JSON 中初始化 `processing.status=pending`

#### Scenario: 多段音频上传完成
- **WHEN** Watch App 上传最后一个 segment 且所有 segments 的 `status=completed`
- **THEN** Vault MUST 更新 `processing.status=pending`，允许 Worker 开始处理

#### Scenario: 部分上传不触发处理
- **WHEN** Watch App 上传部分 segments（如 segment 0 和 1，但 segment 2 缺失）
- **THEN** Vault MUST NOT 设置 `processing.status=pending`，等待所有 segments 上传完成

### Requirement: Vault SHALL 提供 audio metadata 查询接口
Vault MUST 提供 API 查询指定 audio session 的元数据和处理状态。

#### Scenario: 查询元数据
- **WHEN** Worker 或管理员调用 `GET /ingest/audio/{base_name}/metadata`
- **THEN** Vault MUST 返回完整的 audio metadata JSON，包含 `segments` 和 `processing` 字段

#### Scenario: 任务不存在
- **WHEN** 调用 `GET /ingest/audio/{base_name}/metadata` 但文件不存在
- **THEN** Vault MUST 返回 404 Not Found

### Requirement: Vault SHALL 清理过期的 processing 状态
Vault MUST 定期扫描 audio 目录，清理长时间未完成的任务锁。

#### Scenario: 后台清理任务
- **WHEN** Vault 启动后台清理任务（每小时执行一次）
- **THEN** MUST 扫描所有 `processing.status=processing` 且 `last_heartbeat` 超过 24 小时的任务，重置为 `status=pending`

#### Scenario: 清理日志
- **WHEN** 清理任务重置状态
- **THEN** MUST 记录 WARNING 级别日志：`Task {task_id} reset to pending due to heartbeat timeout (worker_id={worker_id})`
