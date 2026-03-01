## Why

Worker 已具备转写能力（worker-transcription），但所有说话人标注为匿名（spk_00, spk_01）。需要引入声纹识别，将说话人与 Vault 中已注册的声纹档案匹配，实现"谁在说话"的识别能力。

## What Changes

- **声纹识别模块**：使用 WeSpeaker 提取说话人 embedding，执行说话人分离（Speaker Diarization）
- **声纹匹配**：将 embedding 与 Vault 的 `voiceprints/registry.json` 比较，识别已知说话人
- **流水线扩展**：在转写步骤后增加声纹识别步骤，更新 SRT 中的说话人标签

## Capabilities

### Modified Capabilities
- `spec.local.worker.dom_voiceprint`: 实现完整的声纹需求（WeSpeaker 推理、embedding 提取、说话人分离、声纹匹配）
- `spec.local.worker.dom_audio-pipeline`: 流水线扩展，加入声纹识别步骤

## Impact

**新增代码**:
- `worker/src/hemory_worker/pipeline/voiceprint.py`: WeSpeaker 声纹识别模块

**修改代码**:
- `worker/src/hemory_worker/pipeline/orchestrator.py`: 流水线增加声纹步骤
- `worker/src/hemory_worker/result_submit/submitter.py`: 结果中包含 speakers.json 和 embeddings.json

**依赖变更**:
- Worker 新增：`wespeaker`

**前置依赖**: `worker-transcription` change 已完成
