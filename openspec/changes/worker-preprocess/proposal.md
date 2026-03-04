## Why

Worker 基础框架（任务拉取、并发控制、Orchestrator）已就绪，需要实现批量音频预处理 ASR 能力。Vault 服务器中 `{user_id}/audio/` 目录下存储了大量原始录音，需要 Worker 遍历所有主录音及子录音，完成格式标准化、VAD 分段、预处理 ASR 转写，为每段录音生成 SRT 字幕文件。

预处理 ASR 定位为快速、廉价的初步转写，生成可用的字幕草稿，后续还会有专业 ASR 阶段对结果进行精校。

## What Changes

### 核心流程

Worker 根据用户遍历 `{user_id}/audio/{YYYY}/{MMDD}/` 目录下的所有录音会话，读取元数据 JSON，对状态为 `pending` 的主录音进行预处理：

1. **遍历与状态过滤**：扫描音频元数据 JSON，仅处理 `processing.status == "pending"` 的会话，非 pending 状态跳过
2. **格式标准化**：使用 FFmpeg 将 .aac / .m4a 转为 16kHz mono 16-bit PCM WAV
3. **VAD 分段**：通过可配置的 VAD 引擎检测语音活动区间，根据预处理 ASR 后端的 `max_segment_duration` 贪心合并/切分为合适长度的片段
4. **预处理 ASR 转写**：通过 `PreprocessASRBackend` 抽象接口调用转写，初期实现 Apple SFSpeechRecognizer 后端
5. **SRT 生成**：将转写结果按时间区间生成 SRT 字幕文件

### 子录音处理规则

- 主录音文件名为 `{baseName}.aac`（segment_index=0），但 SRT 输出统一命名为 `{baseName}_00.srt`
- 子录音 `{baseName}_01.aac` → `{baseName}_01.srt`，以此类推
- 所有子录音的 SRT 按 segment_index 顺序合并，时间戳累加前序 segment 的 duration，生成一个主文件 `{baseName}.srt`
- 缺失的音频文件自动跳过，仅处理实际存在的段

### 状态管理

- 处理前检查：主录音 JSON 中 `processing.status` 必须为 `pending`，否则跳过
- 每个子录音开始处理时：`preprocessStatus` 改为 `preprocessing`
- 子录音处理完成后：`preprocessStatus` 改为 `preprocessed`，通过 Vault API 回写
- 同一主录音内的子录音逐个顺序处理（保证时间连续性），多个主录音间可并发
- 会话级 `processing.status` 处理完成后设为 `preprocessed`（而非 `completed`），同时记录 `processed_segment_count`

### 增量处理

录音未结束时子录音会持续上传。已完成预处理的会话收到新 segment 后，iOS 调用 finalize 时 Vault 会比较当前 segment 数量与 `processed_segment_count`，若有新 segment 则重置为 `pending` 重新触发。Worker 处理时：
- 跳过 `preprocessStatus == "preprocessed"` 的子录音（不下载音频，只下载已有 SRT）
- 仅处理新增子录音
- 每处理完一个新子录音后立即重写合并主 SRT，已处理部分的字幕即时可用

### VAD 引擎

VAD 负责检测语音活动区间，将长音频切分为符合 ASR 后端限制的短段。通过 `WorkerConfig.vad_engine` 配置选择（默认 `"silero"`）。

#### Silero VAD v6 ONNX（默认）

纯 numpy + onnxruntime 实现，无 torch 依赖（~30MB）。使用 Silero VAD v6 ONNX 模型，512 样本窗口（16kHz / 32ms），输出语音概率 [0, 1]。

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `threshold` | 0.5 | 语音触发阈值 |
| `neg_threshold` | 0.35 | 语音结束阈值（滞回） |
| `min_speech` | 250ms | 最短语音段 |
| `min_silence` | 100ms | 确认静音的最短间隔 |
| `speech_pad` | 30ms | 语音段前后 padding |

分段策略：贪心合并连续语音区域至接近 `max_segment_duration - 5s`（留余量），超限则开新段，最终对仍超时的段做硬切分。只包含有语音的区域，自动跳过长静音段。

#### ffmpeg silencedetect（备选）

零额外依赖，使用 ffmpeg 内置 `silencedetect` 滤镜，基于能量阈值检测静音区间。

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `silence_thresh_db` | -20 dB | 静音阈值 |
| `min_silence_duration` | 0.3s | 最短静音时长 |

分段策略：取静音区间中点为候选切分点，贪心扫描选择 10s~`max_segment_duration - 5s` 范围内最远切分点（尽量长，避免碎片），无候选点则硬切。

### 预处理 ASR 抽象层

预处理 ASR 与后续的专业 ASR 是两个独立阶段。预处理 ASR 追求速度和低成本，生成字幕草稿；专业 ASR 追求精度，后续独立 change 实现。

预处理 ASR 通过 `PreprocessASRBackend` 抽象接口实现，支持多种后端切换。接口定义：

```python
class PreprocessASRBackend(Protocol):
    name: str
    max_segment_duration: int  # 单段最大秒数，用于 VAD 切分策略

    async def transcribe(self, audio_path: Path, language: str) -> list[ASRSegment]:
        """转写单段音频，返回带时间戳的文本片段列表"""
        ...
```

通过 `WorkerConfig.preprocess_asr_backend` 配置项选择后端（默认 `"apple"`）。VAD 分段的最大长度由所选后端的 `max_segment_duration` 决定。

#### Apple SFSpeechRecognizer 后端（本次实现）

| 属性 | 值 |
|------|-----|
| `max_segment_duration` | 60s |
| 平台限制 | macOS（通过 PyObjC 桥接） |
| 识别策略 | On-device 优先，失败 fallback 到 Server |
| 事件循环 | NSRunLoop 驱动异步回调 |
| 并行方式 | multiprocessing spawn（ObjC 运行时要求独立进程） |

识别策略：先检查 `supportsOnDeviceRecognition()`，支持则设置 `setRequiresOnDeviceRecognition_(True)` 进行本地识别；失败则回退到服务器识别；两者均失败则标记该段为无识别结果。

并行约束：`SFSpeechRecognizer` 的回调绑定在 `NSRunLoop` 上，macOS 上 `fork` 对 Objective-C 运行时不安全，必须使用 `multiprocessing` spawn context。

### 配置汇总

| 配置项 | 默认值 | 说明 |
|--------|--------|------|
| `preprocess_asr_backend` | `"apple"` | 预处理 ASR 后端 |
| `vad_engine` | `"silero"` | VAD 引擎（`silero` / `ffmpeg`） |
| `vad_threshold` | 0.5 | VAD 语音触发阈值 |

## Capabilities

### Modified Capabilities
- `spec.local.worker.dom_preprocess`: 实现完整预处理流水线（FFmpeg 转码 → VAD 分段 → 预处理 ASR 转写 → SRT 生成）

## Impact

**修改代码**:
- `worker/src/hemory_worker/pipeline/preprocess.py`: 重构预处理模块，增加 VAD 分段、预处理 ASR 转写、SRT 生成，支持增量处理
- `worker/src/hemory_worker/processor.py`: 集成增量处理（跳过已 preprocessed segment）、async 状态回调、SRT 下载
- `worker/src/hemory_worker/task_fetch/models.py`: AudioSegment 增加 `preprocess_status` 字段，TaskStatus 增加 `PREPROCESSED`
- `vault/src/hemory_vault/ingest/api.py`: finalize 支持 preprocessed→pending 重触发、新增 segment-status 和 SRT 下载接口、complete_task 状态改为 preprocessed

**新增代码**:
- `worker/src/hemory_worker/pipeline/asr.py`: PreprocessASRBackend 抽象接口 + ASRSegment 数据模型
- `worker/src/hemory_worker/pipeline/asr_apple.py`: Apple SFSpeechRecognizer 预处理 ASR 后端实现（PyObjC + NSRunLoop + multiprocessing spawn）
- `worker/src/hemory_worker/pipeline/vad.py`: VAD 引擎抽象 + Silero ONNX / ffmpeg silencedetect 实现
- `worker/src/hemory_worker/pipeline/srt.py`: SRT 字幕文件生成与合并

**输出文件**（写入 Vault 用户目录）:
```
{user_id}/audio/{YYYY}/{MMDD}/
    {baseName}_00.srt    # segment_index=0 的子字幕
    {baseName}_01.srt    # segment_index=1 的子字幕
    {baseName}.srt       # 合并后的主字幕
```

**依赖变更**:
- Worker 新增：`onnxruntime`, `silero-vad`（仅用于获取 ONNX 模型文件，不依赖 torch）, `PyObjC`（macOS）
- 系统依赖：`ffmpeg` / `ffprobe`

**前置依赖**: `worker-task-processing` change 已完成
