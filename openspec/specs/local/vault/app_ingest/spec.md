# spec.local.vault.app_ingest

> 数据摄入编排 — 时间线相关扩展

## MODIFIED Requirements

### Requirement: 后处理链编排
vault SHALL 在转写数据摄入完成后，自动编排异步后处理链：声纹匹配 → 摘要生成 → 上下文生成 → 时间线增强。

#### Scenario: 后处理链触发
- **WHEN** 转写数据成功写入文件系统和索引
- **THEN** MUST 异步触发后处理链，摄入接口立即返回（不等待后处理完成）

#### Scenario: 后处理链顺序
- **WHEN** 后处理链执行
- **THEN** MUST 按顺序执行：声纹匹配 → 摘要生成 → 上下文生成 → 时间线增强（时间线增强依赖声纹匹配结果以获取说话人姓名）

#### Scenario: 后处理步骤独立
- **WHEN** 后处理链中某一步骤失败
- **THEN** MUST 记录错误并跳过该步骤，继续执行后续步骤（如声纹失败仍可生成摘要，时间线增强使用 spk_NN 标签）

#### Scenario: 后处理链状态查询
- **WHEN** 请求 GET `/ingest/status/{conv_id}`
- **THEN** MUST 返回该会话的后处理链状态：各步骤（voiceprint/summary/context/timeline）的状态（pending/processing/completed/failed/skipped）

#### Scenario: 后处理步骤重试
- **WHEN** 请求 POST `/ingest/retry/{conv_id}/{step}`（step = voiceprint/summary/context/timeline）
- **THEN** MUST 重新执行指定步骤

## ADDED Requirements

### Requirement: 音频 finalize 触发基础时间线生成
vault SHALL 在音频上传 finalize 成功后触发基础时间线生成。

#### Scenario: finalize 后生成基础时间线
- **WHEN** `POST /ingest/audio/{user_id}/{base_name}/finalize` 成功将 processing.status 设为 pending
- **THEN** MUST 调用时间线生成模块，从 audio metadata 提取时间信息，生成或更新该日的时间线文件
- **THEN** 时间线生成失败 MUST NOT 影响 finalize 接口的返回结果

#### Scenario: finalize 幂等时不重复生成
- **WHEN** finalize 接口检测到 processing.status 已为 pending（幂等调用）
- **THEN** MUST NOT 重复生成时间线 segment

### Requirement: Finalize SHALL 支持增量预处理重触发
Vault SHALL 在已处理完成的任务有新子录音上传时，允许 finalize 重新触发预处理。

#### Scenario: 已完成任务有新 segment 时重置为 pending
- **WHEN** `POST /ingest/audio/{user_id}/{base_name}/finalize` 被调用
- **AND** `processing.status` 为 `preprocessed`、`completed` 或 `failed`
- **AND** 当前 `status == "completed"` 的 segment 数量 > `processing.processed_segment_count`
- **THEN** MUST 将 `processing.status` 重置为 `pending`，清空 worker_id / claimed_at / last_heartbeat / completed_at / error
- **AND** Worker 重新 claim 后 MUST 增量处理（仅处理 `preprocessStatus` 非 `preprocessed` 的新 segment）

#### Scenario: 已完成任务无新 segment 时拒绝
- **WHEN** `POST /ingest/audio/{user_id}/{base_name}/finalize` 被调用
- **AND** `processing.status` 为 `preprocessed`、`completed` 或 `failed`
- **AND** 当前 segment 数量 <= `processing.processed_segment_count`
- **THEN** MUST 返回 409，detail 包含 "already finalized"

### Requirement: Vault SHALL 提供子录音预处理状态更新接口
Vault SHALL 提供 API 让 Worker 回写子录音的预处理状态。

#### Scenario: 更新子录音 preprocessStatus
- **WHEN** `POST /ingest/audio/{user_id}/{base_name}/segment-status` 被调用
- **AND** 请求包含 `segment_index` 和 `preprocess_status`（`preprocessed` / `preprocessing` / `failed`）
- **THEN** MUST 更新元数据 JSON 中对应 segment 的 `preprocessStatus` 字段
- **AND** segment 不存在时 MUST 返回 404

### Requirement: Vault SHALL 提供 SRT 文件下载接口
Vault SHALL 提供 API 让 Worker 下载已有的 per-segment SRT 文件，用于增量处理时合并。

#### Scenario: 下载 SRT 文件
- **WHEN** `GET /ingest/audio/{user_id}/{base_name}/srt/{filename}` 被调用
- **AND** filename 以 `.srt` 结尾
- **THEN** MUST 返回对应 SRT 文件的内容
- **AND** 文件不存在时 MUST 返回 404

### Requirement: Complete task SHALL 设置状态为 preprocessed
Vault 的 complete_task 接口 SHALL 将 `processing.status` 设置为 `preprocessed` 而非 `completed`，表示预处理阶段完成。

#### Scenario: 任务完成状态
- **WHEN** Worker 调用 complete_task 标记任务完成
- **THEN** MUST 将 `processing.status` 设为 `preprocessed`
- **AND** MUST 记录 `processing.processed_segment_count` 为当前 segment 总数
- **AND** 响应中 `status` 字段 MUST 为 `preprocessed`

### Requirement: 任务心跳超时与自动清理
Vault SHALL 自动检测并清理心跳超时的 processing 任务。

#### Scenario: 心跳超时判定
- **WHEN** 某任务 processing.status 为 processing
- **AND** 该任务 last_heartbeat 距今超过 30 分钟（或 last_heartbeat 为空）
- **THEN** 该任务 MUST 被视为超时

#### Scenario: 定时清理
- **WHEN** Vault 启动
- **THEN** MUST 立即执行一次超时任务扫描清理
- **THEN** MUST 启动后台定时任务，每 5 分钟扫描一次
- **THEN** 超时任务 MUST 被重置为 pending（清空 worker_id、claimed_at、last_heartbeat、error）

#### Scenario: 手动清理 API
- **WHEN** 请求 `POST /internal/reset-stale-tasks`
- **THEN** MUST 扫描所有 processing 任务，重置超时任务为 pending
- **THEN** 返回 `{"reset_count": N, "reset_tasks": [task_id, ...]}`

### Requirement: Worker 心跳内存追踪
Vault SHALL 在内存中追踪所有 Worker 的最后活跃时间。

#### Scenario: 心跳记录
- **WHEN** Worker 通过 claim、heartbeat、complete、fail、list_tasks 端点交互
- **AND** 请求中携带 worker_id
- **THEN** Vault MUST 在内存字典 `_worker_heartbeats` 中记录 `worker_id → 当前 ISO 时间戳`

#### Scenario: list_tasks 携带 worker_id
- **WHEN** Worker 轮询 `GET /ingest/tasks`
- **THEN** 请求 MUST 携带 `worker_id` 查询参数
- **THEN** Vault MUST 更新该 worker 的心跳时间

### Requirement: 时间线增强步骤
vault 后处理链 SHALL 包含时间线增强步骤，在声纹匹配完成后更新时间线数据。

#### Scenario: 时间线增强执行
- **WHEN** 后处理链执行到时间线增强步骤（声纹匹配完成后）
- **THEN** MUST 从 conv.srt 计算 effective_duration_ms 和 silence_ratio
- **THEN** MUST 从 speakers.json 读取说话人信息（含声纹匹配后的姓名）
- **THEN** MUST 更新对应日期时间线文件中匹配 base_name 的 segment，status 设为 processed

#### Scenario: 时间线增强失败
- **WHEN** 时间线增强步骤失败
- **THEN** MUST 记录错误，时间线 segment 保持 uploaded 状态
- **THEN** MUST NOT 影响后处理链的整体状态（时间线增强是最后一步）
