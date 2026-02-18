## Context

当前 Watch App 录音上传架构：
- **录音分段**: 55 分钟自动切分子录音（`RecordingViewModel.maxRecordingDurationSeconds`）
- **上传分段**: 15 分钟定时器触发 Azure snapshot 上传（`AzureBlobUploader.segmentDurationSeconds`）
- **上传目标**: Azure Blob Storage，使用 Shared Key 认证直传
- **同步路径**: Watch → iPhone（WCSession）→ Router → Worker → Vault

两套分段逻辑独立运行，导致复杂度高、可靠性差。Azure 上传存在文件丢失、认证过期等问题。

目标架构：
- **统一分段**: 30 分钟自动切分 = 录音分段 = 上传单元，合二为一
- **上传目标**: Vault 服务器，新增 `POST /ingest/audio` 端点接收音频文件
- **上传路径**: Watch → Vault（直传），跳过 iPhone 中转

## Goals / Non-Goals

**Goals:**
- 统一录音分段和上传分段为 30 分钟
- 移除所有 Azure Blob Storage 依赖
- 实现 Watch App 直传音频到 Vault
- 确保每个子录音文件完整可靠上传（离线队列、重试、幂等）
- 简化代码，减少两套分段逻辑的复杂度

**Non-Goals:**
- 不修改 Vault 后处理链（声纹、摘要、上下文）
- 不修改 iOS App 的上传路径（仍走 Router → Worker → Vault）
- 不修改录音格式（仍为 AAC-LC m4a）
- 不实现实时流式上传（每 30 分钟完整文件上传）

## Decisions

### Decision 1: Vault 新增 `POST /ingest/audio` 端点

**选择**: 在 Vault 新增独立的音频文件上传端点，接收 multipart/form-data。

**理由**: 
- 现有 `/ingest/transcription` 接收的是转写文本，不适合接收音频二进制
- Watch App 直传 Vault 避免了 iPhone 中转的不可靠性
- Vault 已有 JWT 认证中间件，可直接复用

**替代方案**:
- 走 Router → Worker 路径：增加延迟和中间环节，Watch 网络不稳定时更不可靠
- 用 Azure 换成 S3：仍然是外部依赖，不如直传 Vault 简单

**API 设计**:
```
POST /ingest/audio
Content-Type: multipart/form-data
Authorization: Bearer <jwt>

Fields:
  - file: 音频文件 (m4a)
  - user_id: string
  - conv_id: string (conv_YYYYMMDD_HHmmss 格式)
  - segment_index: int (0=主文件, 1+=子录音)
  - recorded_at: string (ISO 8601)
  - duration_ms: int
  - source: string (默认 "watch")

Response 201:
  { conv_id, segment_index, path, status: "uploaded", message }
```

### Decision 2: 统一 30 分钟分段，合并录音切分与上传触发

**选择**: 移除 Azure 的 15 分钟上传定时器，将 `maxRecordingDurationSeconds` 改为 30 分钟。每次录音切分时，已完成的子录音立即进入上传队列。

**理由**:
- 一套分段逻辑 = 一个定时器 = 更简单
- 30 分钟是录音切分和上传的最小单元，不再有 snapshot 概念
- 每个子录音文件是完整的、可独立播放的 m4a

**流程**:
```
用户点击开始
  → 创建主录音 (yyyyMMdd_HHmmss.m4a)
  → 30 分钟到达
    → 停止当前录音，保存文件，加入上传队列
    → 新建子录音 (yyyyMMdd_HHmmss_01.m4a)，继续录制
  → 30 分钟到达
    → 停止当前录音，保存文件，加入上传队列
    → 新建子录音 (yyyyMMdd_HHmmss_02.m4a)，继续录制
  → ... 直到用户停止或异常中断
```

### Decision 3: VaultUploader 替代 AzureBlobUploader

**选择**: 新建 `VaultUploader.swift` 替代 `AzureBlobUploader.swift`。

**职责**:
- HTTP multipart 上传到 Vault `/ingest/audio`
- JWT token 管理（从 AuthManager 获取，过期自动刷新）
- 离线队列（持久化到 JSON 文件）
- 失败重试（指数退避，最多 10 次）
- 幂等性（以 conv_id + segment_index 去重）
- 网络状态监控（NWPathMonitor）

**不再包含**:
- Azure Shared Key 认证
- SAS token 生成
- 15 分钟定时器
- Snapshot 复制逻辑

### Decision 4: 异常中断处理

**选择**: 保持现有的中断恢复机制，但简化上传逻辑。

**流程**:
- 异常中断（音频中断、低电量等）→ 立即保存当前录音 → 加入上传队列
- 恢复时 → 新建下一个子录音继续录制
- 上传队列独立于录音状态，即使 App 重启也能继续上传

## Risks / Trade-offs

- **[Risk] Vault 服务不可用** → 离线队列持久化，App 重启后自动重试。Vault 恢复后队列自动消化。
- **[Risk] JWT token 过期** → VaultUploader 在上传前检查 token 有效期，过期时从 AuthManager 刷新。
- **[Risk] Watch 网络不稳定** → 指数退避重试 + NWPathMonitor 监听网络恢复后自动处理队列。
- **[Risk] 30 分钟文件较大** → AAC-LC 48kbps 单声道，30 分钟约 10.5MB，Watch 网络可接受。
- **[Trade-off] 不再有 15 分钟增量上传** → 数据延迟从最多 15 分钟变为最多 30 分钟，但可靠性大幅提升。

## Decision 5: 录音会话元数据文件

**选择**: 为每个录音会话（主录音 + 所有子录音）创建一个独立的 JSON 元数据文件，记录会话级别信息和每个子录音的时间戳。

**文件命名**: `{baseName}.json`，例如 `20260129_143000.json`，与主录音文件 `20260129_143000.m4a` 同名（不含扩展名）

**文件位置**: `recordings/` 目录，与录音文件同级

**元数据结构**:
```json
{
  "schemaVersion": 1,
  "sessionId": "20260129_143000",
  "sessionStartTime": "2026-01-29T14:30:00Z",
  "segments": [
    {
      "segmentIndex": 0,
      "fileName": "20260129_143000.m4a",
      "createdAt": "2026-01-29T14:30:00Z",
      "duration": 1800,
      "fileSize": 10485760,
      "status": "completed"
    },
    {
      "segmentIndex": 1,
      "fileName": "20260129_143000_01.m4a",
      "createdAt": "2026-01-29T15:00:00Z",
      "duration": 1200,
      "fileSize": 6990506,
      "status": "completed"
    }
  ]
}
```

**字段说明**:
- `schemaVersion`: 元数据格式版本号，便于未来升级
- `sessionId`: 会话 ID（即 baseName）
- `sessionStartTime`: 录音会话开始时间（主录音创建时间）
- `segments`: 子录音数组，按 segmentIndex 排序
  - `segmentIndex`: 分段索引（0=主文件，1+=子录音）
  - `fileName`: 录音文件名
  - `createdAt`: 该子录音创建时间
  - `duration`: 时长（秒）
  - `fileSize`: 文件大小（字节）
  - `status`: 状态（"recording" | "completed" | "interrupted"）

**生命周期**:
1. 主录音开始时：创建元数据文件，写入 `sessionStartTime` 和第一个 segment（status="recording"）
2. 子录音创建时：追加新 segment 到数组（status="recording"）
3. 子录音完成时：更新该 segment 的 duration、fileSize、status="completed"
4. 异常中断时：更新当前 segment 的 status="interrupted"

**理由**:
- 提供会话级别的时间线视图，便于调试和数据分析
- 记录每个子录音的精确创建时间，而不是从文件名推断
- 支持未来扩展（如添加设备信息、电量、网络状态等上下文）
- 便于恢复中断的录音会话（从元数据读取会话状态）

**替代方案**:
- 不使用元数据文件，仅依赖文件名和 Recording 模型：无法记录会话级别信息，时间戳精度受限于文件名格式
- 使用数据库（如 SQLite）：过重，Watch App 存储空间有限，JSON 文件更轻量

## Open Questions

- Vault `/ingest/audio` 端点是否需要触发转写流程？还是仅存储音频，等待后续手动触发？
- Watch App 的 JWT token 刷新机制是否已完善？需要确认 AuthManager 的 token 刷新能力。
