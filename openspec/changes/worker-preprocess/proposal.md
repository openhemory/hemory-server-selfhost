## Why

Worker 基础框架（任务拉取、并发控制）已就绪，需要实现音频预处理能力，将各种格式的原始音频标准化为统一格式（16kHz mono WAV），并通过 VAD 检测有效语音段，为后续转写模块提供高质量输入。

## What Changes

- **音频格式转换**：使用 FFmpeg 将 ADTS .aac、M4A、WAV、MP3 统一转为 16kHz mono WAV
- **降噪处理**：使用 FFmpeg afftdn 或 noisereduce 库降噪，提升转写质量
- **VAD 检测**：使用 Silero VAD 检测语音活动区间，过滤静音和噪声
- **预处理输出**：将 preprocessed.wav 和 vad_segments.json 保存到临时目录

## Capabilities

### Modified Capabilities
- `spec.local.worker.dom_preprocess`: 实现完整的预处理需求（FFmpeg 转码、降噪、VAD 切割）

## Impact

**新增代码**:
- `worker/src/hemory_worker/pipeline/preprocess.py`: 音频预处理模块

**依赖变更**:
- Worker 新增：`ffmpeg-python`, `silero-vad`（或 `torch` 内置）

**前置依赖**: `worker-task-processing` change 已完成
