# spec.local.worker.inf_result-submit

> Worker 将处理结果提交回 Vault

## ADDED Requirements

### Requirement: Worker SHALL 调用 Vault 的 /ingest/transcription API 提交结果
Worker MUST 在流水线完成后，将 SRT、speakers.json、元数据提交到 Vault，触发 Vault 的后处理链（摘要生成、上下文生成）。

#### Scenario: 提交成功
- **WHEN** Worker 调用 `POST /ingest/transcription` 且 Vault 返回 201
- **THEN** Worker MUST 调用 `POST /ingest/tasks/{task_id}/complete` 标记任务完成，删除临时文件

#### Scenario: 提交失败重试
- **WHEN** Worker 调用 `POST /ingest/transcription` 失败（网络错误、5xx 错误）
- **THEN** Worker MUST 使用指数退避重试（30s、2m、5m），最多 3 次，失败后调用 `POST /ingest/tasks/{task_id}/fail`

#### Scenario: 幂等性保护
- **WHEN** Worker 调用 `POST /ingest/transcription` 返回 200（已存在）
- **THEN** Worker MUST 视为成功，调用 `POST /ingest/tasks/{task_id}/complete`，MUST NOT 重复提交

### Requirement: Worker SHALL 组装完整的转写结果
Worker MUST 生成符合 Vault 要求的 IngestTranscriptionRequest 格式。

#### Scenario: SRT 格式
- **WHEN** Worker 生成 SRT 内容
- **THEN** MUST 包含说话人标注（`[Speaker_1]` 或 `[已知姓名]`），时间戳精度为毫秒，编码为 UTF-8

#### Scenario: speakers.json 格式
- **WHEN** Worker 生成 speakers.json
- **THEN** MUST 包含每个说话人的 `speaker_id`（spk_00, spk_01...）、`name`（若声纹匹配成功）、`voiceprint_id`（若匹配成功）

#### Scenario: 元数据完整性
- **WHEN** Worker 提交结果
- **THEN** MUST 包含 `user_id`、`conv_id`、`recorded_at`、`source`、`duration_ms`、`language`、`audio_path`

### Requirement: Worker SHALL 处理提交失败
Worker MUST 在提交失败后保留中间结果，支持手动重试或人工介入。

#### Scenario: 保留失败任务的中间结果
- **WHEN** Worker 提交结果失败且达到最大重试次数
- **THEN** MUST 保留临时目录 `{temp_dir}/{task_id}/`，记录错误日志，调用 `POST /ingest/tasks/{task_id}/fail`

#### Scenario: 手动重试接口
- **WHEN** 管理员调用 Worker 的 `POST /tasks/{task_id}/retry` 接口
- **THEN** Worker MUST 从临时目录读取中间结果，重新执行结果提交步骤

### Requirement: Worker SHALL 验证 Vault 响应
Worker MUST 验证 Vault 返回的响应格式，确保任务确实被接受。

#### Scenario: 响应格式验证
- **WHEN** Worker 收到 Vault 的 201 响应
- **THEN** MUST 解析响应 JSON，验证包含 `conv_id`、`path`、`status`、`utterance_count` 字段

#### Scenario: 响应异常处理
- **WHEN** Worker 收到 201 但响应 JSON 格式错误
- **THEN** MUST 记录错误日志，视为提交失败，进入重试流程
