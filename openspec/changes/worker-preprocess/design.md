## Context

Worker 已有完整的任务拉取（TaskFetcher）、优先级队列（TaskQueue）、并发控制和处理框架（TaskProcessor）。当前 `TaskProcessor.process_task()` 流程为：下载音频段 → 预处理（FFmpeg 转码 + 降噪 + Silero VAD） → 转写（TODO 占位）。

现有 `preprocess.py` 依赖 torch/torchaudio 进行 VAD，且 Step 3 转写未实现。本次改动需要：
1. 将 VAD 从 torch 迁移到 ONNX（去除 ~161MB 的 torch 依赖）
2. 新增 ffmpeg silencedetect 作为备选 VAD
3. 实现预处理 ASR 转写（Apple SFSpeechRecognizer）
4. 实现 SRT 字幕生成与合并

Vault 的任务粒度是 session（一个 baseName），包含多个 audio segment。状态管理通过 Vault API（claim/heartbeat/complete/fail）完成。

## Goals / Non-Goals

**Goals:**
- 重构预处理模块，实现完整的 FFmpeg 转码 → VAD 分段 → 预处理 ASR → SRT 生成流水线
- VAD 引擎可配置切换（Silero ONNX / ffmpeg silencedetect）
- 预处理 ASR 后端可配置切换，初期实现 Apple SFSpeechRecognizer
- 去除 torch 依赖，使用 onnxruntime + numpy 运行 Silero VAD v6
- 每个子录音生成独立 SRT，合并为主录音 SRT

**Non-Goals:**
- 专业 ASR 精校阶段（后续独立 change）
- 声纹识别（voiceprint，已有独立 change）
- 降噪处理（从预处理流程中移除，交由 ASR 引擎自身处理）
- Vault 侧的 API 改动（复用现有 ingest API）
- 进度条 UI（Worker 是后台服务，不需要终端进度显示）

## Decisions

### D1: VAD 引擎抽象 — 策略模式

**决策**: 定义 `VADEngine` Protocol，Silero ONNX 和 ffmpeg silencedetect 作为两个实现，通过 `WorkerConfig.vad_engine` 配置切换。

```python
class VADSegment(NamedTuple):
    start_ms: int
    end_ms: int

class VADEngine(Protocol):
    def detect(self, wav_path: Path) -> list[VADSegment]: ...
    def segment_for_asr(self, wav_path: Path, max_duration: int) -> list[VADSegment]: ...
```

`detect()` 返回原始语音区域，`segment_for_asr()` 在此基础上贪心合并/切分为符合 ASR 限制的段。

**理由**: 两种 VAD 的检测原理不同（神经网络 vs 能量阈值），但下游消费方（预处理 ASR）只关心分段结果，策略模式解耦了 VAD 选择和 ASR 流程。

**备选方案**: 硬编码 Silero ONNX，不做抽象。否决原因：ffmpeg silencedetect 在无法安装 onnxruntime 的环境（如某些 ARM Linux）是有用的 fallback。

### D2: Silero VAD — 纯 ONNX 实现，无 torch

**决策**: 使用 `onnxruntime` + `numpy` 直接加载 Silero VAD v6 ONNX 模型，通过 `importlib.util.find_spec("silero_vad")` 定位模型文件路径，避免 `import silero_vad` 触发 torch 导入。

**理由**: torch (~161MB) 对一个 VAD 推理任务来说过重。Silero VAD v6 提供了 ONNX 格式模型，onnxruntime (~30MB) 即可完成推理。`silero-vad` pip 包仅用于分发 ONNX 模型文件。

**模型参数**:
- 输入: 512 样本 chunk（16kHz，32ms 窗口）
- 状态: `_state` (2, 1, 128) + `_context` (1, 64)，numpy 数组
- 阈值: 触发 0.5 / 结束 0.35（滞回），min_speech 250ms，min_silence 100ms，pad 30ms

### D3: 预处理 ASR 抽象 — Protocol + 工厂函数

**决策**: 定义 `PreprocessASRBackend` Protocol，通过工厂函数根据配置实例化。

```python
@dataclass
class ASRSegment:
    text: str
    start_ms: int
    end_ms: int

class PreprocessASRBackend(Protocol):
    name: str
    max_segment_duration: int

    async def transcribe(self, audio_path: Path, language: str) -> list[ASRSegment]: ...

def create_asr_backend(config: WorkerConfig) -> PreprocessASRBackend:
    if config.preprocess_asr_backend == "apple":
        return AppleASRBackend()
    raise ValueError(f"Unknown ASR backend: {config.preprocess_asr_backend}")
```

**理由**: Protocol 比 ABC 更 Pythonic，不强制继承关系。工厂函数集中管理后端注册，新增后端只需添加一个分支。

### D4: Apple ASR — multiprocessing spawn 隔离

**决策**: Apple SFSpeechRecognizer 的调用通过 `multiprocessing` spawn context 在独立子进程中执行，每个子进程拥有独立的 ObjC 运行时和 NSRunLoop。

**理由**:
- `SFSpeechRecognizer` 回调绑定在 `NSRunLoop` 上，与 Python asyncio 事件循环不兼容
- macOS 上 `fork` 对 Objective-C 运行时不安全（Apple 官方警告）
- spawn context 确保子进程有干净的 ObjC 运行时

**实现要点**:
- 主进程通过 `ProcessPoolExecutor` 或 `multiprocessing.Pool` 提交转写任务
- 子进程初始化时设置 `_VAD_MODE` 和 `_QUIET` 等全局状态（spawn 不继承父进程全局变量）
- 识别策略：On-device 优先 → Server fallback → 标记无结果
- 每段音频通过 FFmpeg 从 preprocessed WAV 中提取为独立临时文件，识别后删除

### D5: SRT 合并 — 时间偏移累加

**决策**: 合并多个子录音 SRT 时，每个子录音的时间偏移 = 前序所有 segment 的 `duration` 之和（从元数据 JSON 读取）。

```
segment_00: offset = 0
segment_01: offset = segment_00.duration
segment_02: offset = segment_00.duration + segment_01.duration
```

**理由**: 元数据 JSON 中每个 segment 有精确的 `duration` 字段（秒），比从音频文件探测更可靠且避免额外 ffprobe 调用。

**备选方案**: 用 ffprobe 探测每个音频文件的实际时长。否决原因：增加 I/O 开销，且 duration 字段是上传时由客户端写入的准确值。

### D6: 子录音命名统一 — segment_index=0 也加 _00

**决策**: 所有子录音 SRT 统一使用 `_{NN}` 后缀，包括 segment_index=0 → `{baseName}_00.srt`。这与音频文件命名（segment_index=0 无后缀）不同，但 SRT 命名更一致。

**理由**: 统一命名规则简化了代码逻辑（不需要特判 index=0），也让文件列表的排序更自然。

### D7: 处理流程在 TaskProcessor 中的位置

**决策**: 在现有 `TaskProcessor.process_task()` 的 Step 2（预处理）中扩展，将 VAD 分段 + ASR 转写 + SRT 生成全部纳入预处理阶段。Step 3 转写占位保留，留给后续专业 ASR。

```
Step 1: 下载音频段（已有）
Step 2: 预处理 ASR（本次改动）
  2a: FFmpeg 转码 → 16kHz mono WAV
  2b: VAD 分段
  2c: 预处理 ASR 转写
  2d: SRT 生成（子 SRT + 合并主 SRT）
  2e: 上传 SRT 到 Vault / 写入用户目录
Step 3: 专业 ASR（TODO，后续 change）
```

**理由**: 预处理 ASR 的产物（SRT 草稿）是预处理阶段的自然输出，不应占用 Step 3 的位置。Step 3 留给需要更高精度的专业 ASR，它可能会读取预处理 SRT 作为参考。

### D8: 状态字段扩展 — preprocessing / preprocessed

**决策**: 在现有状态流转中，预处理完成后 `processing.status` 设为 `preprocessed`（而非 `completed`），为后续专业 ASR 阶段留出空间：

```
uploading → pending → processing → preprocessed → (后续: processing → completed)
```

- `preprocessing`: 子录音级别，预处理 ASR 进行中
- `preprocessed`: 子录音级别（`segments[].preprocessStatus`）表示该 segment 预处理完成；会话级别（`processing.status`）表示所有当前 segment 预处理完成

这些状态记录在两个层级：
- `processing.status`: 会话级任务调度状态
- `segments[].preprocessStatus`: segment 级预处理进度（区别于 `segments[].status` 的上传状态）

**理由**: `completed` 状态应留给最终全流程完成（含专业 ASR），预处理阶段完成用 `preprocessed` 更精确。同时，会话级记录 `processed_segment_count` 用于判断是否有新 segment 到达。

### D9: 增量处理 — finalize 重触发 + Worker 增量 ASR

**决策**: 当已完成预处理的会话有新子录音上传后，finalize 接口比较当前 segment 数量与 `processing.processed_segment_count`，若有新增则重置 `processing.status` 为 `pending`。Worker 重新 claim 后增量处理：

1. 跳过 `preprocessStatus == "preprocessed"` 的子录音（不下载音频，只下载已有 SRT）
2. 仅对新 segment 执行 FFmpeg → VAD → ASR → SRT
3. 每处理完一个新 segment 后立即重写合并主 SRT

**理由**: 录音未结束时子录音持续上传是核心场景。增量处理避免重复 ASR 计算，即时合并 SRT 让用户不必等全部传完就能获得部分字幕。

**新增 Vault API**:
- `POST /ingest/audio/{user_id}/{base_name}/segment-status`: Worker 回写 segment 的 `preprocessStatus`
- `GET /ingest/audio/{user_id}/{base_name}/srt/{filename}`: Worker 下载已有 SRT 用于合并

## Risks / Trade-offs

**[Apple ASR 平台锁定]** → Apple SFSpeechRecognizer 仅在 macOS 上可用，Worker 必须运行在 macOS 上。通过 `PreprocessASRBackend` 抽象，后续可添加跨平台后端。

**[On-device ASR 精度]** → Apple On-device 模型精度低于 Server 模式和 Whisper large，但作为预处理草稿可接受。后续专业 ASR 会精校。

**[60s 分段限制]** → Apple ASR 每段最长 60s，VAD 切分可能在语义中间截断。通过在静音处切分缓解，但无法完全避免。合并 SRT 时保持时间连续性。

**[onnxruntime 兼容性]** → 部分 ARM Linux 平台 onnxruntime 安装困难。提供 ffmpeg silencedetect 作为零依赖 fallback。

**[multiprocessing spawn 开销]** → 每个子进程启动有 ~1s 的开销（ObjC 运行时初始化）。对长音频（数小时）来说可忽略不计。使用进程池复用进程减少开销。

**[元数据 JSON 并发写入]** → 多个 Worker 可能同时处理不同 session 的同一目录。当前 Vault 的 claim 机制保证同一 session 只有一个 Worker 处理，但 JSON 写入本身不带文件锁。风险较低，因为不同 session 写不同 JSON 文件。

**[增量处理 SRT 下载开销]** → 增量处理时需从 Vault 下载已有 per-segment SRT 文件。SRT 文件通常很小（几 KB），网络开销可忽略。若 Vault 和 Worker 在同一台机器上运行，实际为本地 HTTP 请求。
