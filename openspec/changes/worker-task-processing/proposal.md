## Why

Worker 是分布式音频处理服务，负责从 Vault 的 audio 目录获取待处理任务（原始音频文件），执行预处理、转写、声纹识别等复杂计算任务，并将结果（SRT、speakers.json）回传至 Vault 创建 conversation。多个 Worker 实例可并行部署，根据用户、优先级等策略分配任务，提升系统吞吐量和容错能力。

## What Changes

- **新增 Worker 服务**：独立的 Python 服务，支持分布式部署，从 Vault 拉取任务并处理
- **任务获取机制**：Worker 从 Vault 的 `{user_id}/audio/{YYYY}/{MMDD}/` 目录扫描待处理音频（基于 JSON 元数据）
- **任务锁定机制**：Vault 提供任务分配 API，确保多个 Worker 之间任务互斥（基于文件锁或状态标记）
- **处理流水线**：Worker 执行 预处理（FFmpeg）→ 转写（Whisper）→ 声纹识别（WeSpeaker）→ 结果回传（POST /ingest/transcription）
- **结果回传**：Worker 将 SRT、speakers.json、summary 等结果通过 Vault 的 `/ingest/transcription` 接口提交，触发 Vault 的后处理链
- **并发控制**：Worker 支持配置并发任务数、优先级队列、失败重试策略
- **健康监控**：Worker 提供健康检查端点，支持任务状态查询和指标上报

## Capabilities

### New Capabilities
- `worker-task-fetch`: Worker 从 Vault 获取待处理任务的机制（扫描 audio 目录、解析 JSON 元数据、过滤已处理任务）
- `worker-audio-pipeline`: Worker 音频处理流水线（预处理 → 转写 → 声纹识别 → 结果组装）
- `worker-result-submit`: Worker 将处理结果提交回 Vault 的机制（调用 /ingest/transcription API）
- `worker-concurrency-control`: Worker 并发控制和任务队列管理（优先级、重试、超时）
- `vault-task-lock`: Vault 侧任务锁定机制，防止多个 Worker 重复处理同一任务（文件锁或状态标记）
- `vault-audio-metadata`: Vault 音频元数据管理（JSON 文件格式、状态字段、Worker 标识）

### Modified Capabilities
- `spec.local.vault.inf_storage`: 需要扩展 audio 目录的元数据格式，增加任务状态字段（pending/processing/completed/failed）和 worker_id 标识
- `spec.local.worker.dom_preprocess`: 补充完整的预处理需求（FFmpeg 转码、降噪、VAD 切割）
- `spec.local.worker.dom_transcribe`: 补充完整的转写需求（Whisper 推理、SRT 生成、时间戳对齐）
- `spec.local.worker.dom_voiceprint`: 补充完整的声纹需求（WeSpeaker 推理、embedding 提取、说话人分离）
- `spec.local.worker.app_batch`: 补充完整的批处理需求（任务队列、并发控制、失败重试）

## Impact

**新增代码**:
- `worker/` 目录：新建 Worker 服务（Python 3.11+, FastAPI）
- `worker/src/hemory_worker/`: 核心模块（task_fetch, audio_pipeline, result_submit, batch）
- `worker/start.sh`: Worker 启动脚本
- `worker/pyproject.toml`: 依赖管理（FFmpeg, Whisper, WeSpeaker, FastAPI）

**修改代码**:
- `vault/src/hemory_vault/core_data/filesystem.py`: 扩展 audio 元数据格式，增加任务状态和锁定逻辑
- `vault/src/hemory_vault/ingest/api.py`: 可能需要新增任务分配端点（如 `/ingest/tasks/claim`）

**API 变更**:
- Vault 新增 API：`GET /ingest/tasks` (Worker 获取待处理任务列表)
- Vault 新增 API：`POST /ingest/tasks/{task_id}/claim` (Worker 声明任务锁定)
- Vault 新增 API：`POST /ingest/tasks/{task_id}/release` (Worker 释放任务锁)
- Worker 新增 API：`GET /health` (健康检查)
- Worker 新增 API：`GET /metrics` (任务指标)

**依赖变更**:
- Worker 新增依赖：`ffmpeg-python`, `openai-whisper`, `wespeaker`, `torch`
- Vault 无新增依赖

**部署影响**:
- Worker 可独立部署多个实例，需配置 Vault 地址和认证密钥
- Vault 需确保 audio 目录的并发访问安全（文件锁或数据库锁）
