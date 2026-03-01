## Why

Worker 基础框架（任务拉取、并发控制、预处理）已就绪，需要实现核心转写能力，打通"拉取任务 → 预处理 → 转写 → 提交结果"的最小闭环，使 Worker 能端到端处理音频并生成字幕。

## What Changes

- **语音转写模块**：使用 faster-whisper 进行语音识别，生成标准 SRT 格式输出
- **流水线编排**：实现预处理 → 转写的串行流水线，支持断点恢复、长音频分片、内存监控
- **结果提交模块**：将 SRT 和元数据提交到 Vault 的 `/ingest/transcription` API
- **心跳更新**：后台线程定期更新任务心跳，防止超时释放

注意：本 change 不含声纹识别，流水线中声纹步骤跳过（等同 `voiceprint_enabled=false`）。

## Capabilities

### New Capabilities
- `worker-audio-pipeline`: Worker 音频处理流水线编排（预处理 → 转写 → 结果组装）
- `worker-result-submit`: Worker 将处理结果提交回 Vault

### Modified Capabilities
- `spec.local.worker.dom_transcribe`: 实现完整的转写需求（faster-whisper 推理、SRT 生成、分片合并）

## Impact

**新增代码**:
- `worker/src/hemory_worker/pipeline/transcribe.py`: Whisper 转写模块
- `worker/src/hemory_worker/pipeline/orchestrator.py`: 流水线编排
- `worker/src/hemory_worker/result_submit/submitter.py`: 结果提交
- `worker/src/hemory_worker/heartbeat.py`: 心跳更新

**API 变更**: 无新增 API（使用已有的 Vault 任务 API 和 `/ingest/transcription`）

**依赖变更**:
- Worker 新增：`faster-whisper`, `torch`（若尚未安装）

**前置依赖**: `worker-task-processing` change 已完成
