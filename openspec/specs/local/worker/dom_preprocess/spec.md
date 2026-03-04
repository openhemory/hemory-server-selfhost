# spec.local.worker.dom_preprocess

> 音频预处理 ASR 流水线：FFmpeg 转码 → VAD 分段 → 预处理 ASR 转写 → SRT 字幕生成。预处理 ASR 追求速度和低成本，生成字幕草稿；后续专业 ASR 阶段独立实现精校。

## ADDED Requirements

### Requirement: Worker SHALL 遍历用户音频目录并按状态过滤
Worker MUST 扫描 `{user_id}/audio/{YYYY}/{MMDD}/` 下的元数据 JSON，仅处理符合条件的录音会话。

#### Scenario: 仅处理 pending 状态
- **WHEN** Worker 扫描到一个录音会话的元数据 JSON
- **AND** `processing.status` 为 `pending`
- **THEN** MUST 将该会话加入处理队列

#### Scenario: 跳过非 pending 状态
- **WHEN** Worker 扫描到一个录音会话的元数据 JSON
- **AND** `processing.status` 不为 `pending`（如 uploading / processing / preprocessed / completed / failed）
- **THEN** MUST 跳过该会话，不做任何处理

### Requirement: Worker SHALL 将输入音频转换为标准格式
Worker MUST 使用 FFmpeg 将原始音频转换为 16kHz mono 16-bit PCM WAV，作为后续 VAD 和 ASR 的统一输入。

#### Scenario: AAC/M4A 转码
- **WHEN** Worker 处理 `.aac` 或 `.m4a` 格式音频
- **THEN** MUST 使用 FFmpeg 转换为 16kHz、单声道、16-bit PCM WAV 文件
- **THEN** MUST 在转码时应用 `speechnorm=e=12.5:r=0.0001:l=1` 滤镜，归一化语音响度，增强远场/弱信号人声

#### Scenario: WAV 转码
- **WHEN** Worker 接收到 WAV 格式音频
- **THEN** MUST 同样使用 FFmpeg 转换并应用 `speechnorm` 滤镜，MUST NOT 跳过转码步骤

#### Scenario: 不支持的格式
- **WHEN** Worker 接收到不支持的音频格式
- **THEN** MUST 标记该子录音处理失败，记录错误信息 `Unsupported audio format: <ext>`

### Requirement: Worker SHALL 通过可配置的 VAD 引擎检测语音段并切分
Worker MUST 通过 `WorkerConfig.vad_engine` 配置选择 VAD 引擎（默认 `"silero"`），检测语音活动区间，并根据 `PreprocessASRBackend.max_segment_duration` 将音频切分为合适长度的片段。

#### Scenario: Silero VAD v6 ONNX 引擎（默认）
- **WHEN** `vad_engine="silero"`
- **THEN** MUST 使用 Silero VAD v6 ONNX 模型（纯 numpy + onnxruntime，无 torch 依赖）
- **AND** 使用 512 样本窗口（16kHz / 32ms）逐帧计算语音概率
- **AND** 使用滞回阈值策略：触发阈值 `threshold=0.5`，结束阈值 `neg_threshold=0.35`
- **AND** 最短语音段 250ms，最短静音确认 100ms，语音段前后 padding 30ms
- **AND** 贪心合并连续语音区域至接近 `max_segment_duration - 5s`，超限开新段
- **AND** 仅包含有语音的区域，自动跳过长静音段

#### Scenario: ffmpeg silencedetect 引擎（备选）
- **WHEN** `vad_engine="ffmpeg"`
- **THEN** MUST 使用 ffmpeg `silencedetect` 滤镜检测静音区间
- **AND** 默认参数：静音阈值 `-20dB`，最短静音时长 `0.3s`
- **AND** 取静音区间中点为候选切分点
- **AND** 贪心选择 `10s ~ max_segment_duration - 5s` 范围内最远切分点，无候选点则硬切

#### Scenario: 全静音音频
- **WHEN** VAD 检测到音频中无有效语音段
- **THEN** MUST 生成空 SRT 文件，标记该子录音为 `preprocessed`，MUST NOT 视为失败

#### Scenario: 缺失音频文件
- **WHEN** 元数据中记录的某个 segment 的音频文件不存在
- **THEN** MUST 跳过该 segment，继续处理其他 segment

### Requirement: Worker SHALL 通过 PreprocessASRBackend 抽象接口调用预处理转写
Worker MUST 通过统一的 `PreprocessASRBackend` 接口调用预处理 ASR 转写，支持多种后端实现。此阶段的 ASR 追求速度和低成本，与后续专业 ASR 精校阶段独立。

#### Scenario: PreprocessASRBackend 接口定义
- **WHEN** Worker 需要进行预处理转写
- **THEN** MUST 通过 `PreprocessASRBackend` Protocol 调用，接口包含：
  - `name: str` — 后端标识
  - `max_segment_duration: int` — 单段最大秒数（VAD 切分依据）
  - `transcribe(audio_path, language) -> list[ASRSegment]` — 转写方法
- **AND** `ASRSegment` 包含 `text: str`, `start_ms: int`, `end_ms: int`

#### Scenario: 后端选择
- **WHEN** Worker 配置 `preprocess_asr_backend` 参数（默认 `"apple"`）
- **THEN** MUST 加载对应的 PreprocessASRBackend 实现
- **AND** VAD 切分 MUST 使用该后端的 `max_segment_duration`

#### Scenario: Apple SFSpeechRecognizer 后端
- **WHEN** `preprocess_asr_backend="apple"`
- **THEN** MUST 通过 PyObjC 桥接调用 macOS 原生 `SFSpeechRecognizer`
- **AND** `max_segment_duration=60`
- **AND** 识别策略：On-device 优先（`setRequiresOnDeviceRecognition_(True)`），on-device 返回空文本时 MUST 重试一次（Apple on-device 失败具有随机性），两次均失败后 MUST fallback 到 Server 模式
- **AND** Server fallback 仅在 on-device 两次尝试均未返回有效文本时触发，以避免触发 Apple server 每小时约 1000 次请求的限流
- **AND** MUST 设置 `setShouldReportPartialResults_(True)`，接收 partial results 中的识别文本
- **AND** handler 回调中 MUST 在每次 partial result 时更新 result 引用，确保 error 发生前已有的识别结果不丢失
- **AND** fallback 判断 MUST 基于提取的文本段是否为空，而非 result 对象是否为 None（on-device 的 isFinal result 可能 text 为空但 partial 中有内容）
- **AND** 每次识别调用 MUST 在独立的 spawn 子进程中执行，避免 ObjC runtime 状态累积
- **AND** 使用 `NSRunLoop` 驱动异步识别回调，单次识别 MUST 设置 120 秒超时，超时后 MUST 使用已收集的 partial result 而非丢弃；外层通过子进程 join(300s) 兜底
- **AND** on-device 两次重试之间 MUST 间隔 0.5 秒，给系统释放资源
- **AND** 获取转写文本及其在片段内的时间偏移，换算为相对于原始子录音的绝对时间

#### Scenario: Apple Server 模式限流约束
- **GIVEN** Apple SFSpeechRecognizer server 模式有以下已知限制：
  - 每台设备每小时约 1000 次请求
  - 每个 App 有每日总量限制
  - 超限后 Apple 返回错误并暂时拒绝服务（可能持续数小时）
- **WHEN** 使用 Apple ASR 后端处理音频
- **THEN** MUST 优先使用 on-device 识别，MUST NOT 在 on-device 可用时直接调用 server
- **AND** 每个 VAD 片段算一次请求，on-device 失败 fallback 到 server 会额外增加一次请求
- **AND** MUST 通过 on-device 重试（最多 2 次）减少 server fallback 频率
- **AND** 批量处理多个文件时 SHOULD 监控 server 错误，遇到限流错误时 SHOULD 暂停 server 请求，仅使用 on-device

#### Open Issue: Apple ASR 高并发拒绝导致识别错误
- **现象**：长录音（>15 分钟）处理时，大量 VAD chunk 连续调用 Apple SFSpeechRecognizer，从中后段开始密集出现 `kAFAssistantErrorDomain Code=1110 "No speech detected"` 错误，但实际音频包含正常语音
- **已知原因**：每个 chunk 都 spawn 独立子进程创建新的 SFSpeechRecognizer 实例，高频连续调用导致 Apple 系统级资源耗尽或限流；handler 回调中 error 优先于 result 检查也会丢弃有效 partial result
- **临时缓解**：已增加指数退避重试（on-device 3 次 1s/2s/4s + server 2 次 2s）、修复 handler 逻辑（result 优先）、chunk 间增加 0.5s 间隔
- **待解决方向**：考虑复用单个长寿命子进程处理多个 chunk（避免反复 spawn）、引入自适应限流（根据连续失败次数动态增加间隔）、或在 on-device 连续失败时暂停一段时间后批量重试

#### Scenario: 预处理 ASR 转写失败
- **WHEN** 某个片段的预处理 ASR 转写失败
- **THEN** MUST 记录错误并重试（最多 3 次），全部失败则标记该子录音为 failed

### Requirement: Worker SHALL 为每个子录音生成预处理 SRT 字幕文件
Worker MUST 将预处理 ASR 转写结果按时间区间生成标准 SRT 格式字幕文件。

#### Scenario: SRT 格式
- **WHEN** 生成 SRT 文件
- **THEN** MUST 符合标准 SRT 格式：
  - 序号从 1 开始递增
  - 时间戳格式 `HH:MM:SS,mmm --> HH:MM:SS,mmm`
  - 每条记录之间空行分隔
  - 文件编码 UTF-8

#### Scenario: 子录音 SRT 命名
- **WHEN** 处理 segment_index=0 的主录音文件 `{baseName}.aac`
- **THEN** MUST 生成 `{baseName}_00.srt`（统一添加 `_00` 后缀）
- **WHEN** 处理 segment_index=N（N>=1）的子录音文件 `{baseName}_{NN}.aac`
- **THEN** MUST 生成 `{baseName}_{NN}.srt`

#### Scenario: 主录音合并 SRT
- **WHEN** Worker 处理完一个子录音的预处理
- **THEN** MUST 立即按 segment_index 顺序合并所有已有子 SRT，重写 `{baseName}.srt`
- **AND** 合并时 MUST 累加前序 segment 的 duration 作为时间偏移，使时间戳连续递增
- **AND** 缺失的子 SRT 文件 MUST 跳过，不影响其他 segment 的合并

#### Scenario: SRT 输出位置
- **WHEN** SRT 文件生成完成
- **THEN** MUST 将 SRT 文件保存到与源音频相同的目录：
  ```
  {user_id}/audio/{YYYY}/{MMDD}/
      {baseName}_00.srt
      {baseName}_01.srt
      {baseName}.srt
  ```

### Requirement: Worker SHALL 管理子录音的处理状态
Worker MUST 在处理过程中更新每个子录音的状态，支持增量处理和断点续处理。

#### Scenario: 开始处理
- **WHEN** Worker 开始处理某个子录音
- **THEN** MUST 将该子录音的 `preprocessStatus` 更新为 `preprocessing`

#### Scenario: 处理完成
- **WHEN** Worker 完成某个子录音的 SRT 生成
- **THEN** MUST 将该子录音的 `preprocessStatus` 更新为 `preprocessed`
- **THEN** MUST 通过 Vault API `POST /ingest/audio/{user_id}/{base_name}/segment-status` 回写状态

#### Scenario: 增量处理 — 跳过已完成子录音
- **WHEN** Worker 处理一个录音会话
- **AND** 某个子录音的 `preprocessStatus` 已为 `preprocessed`
- **THEN** MUST 跳过该子录音的音频下载和 ASR 转写
- **AND** MUST 从 Vault 下载该子录音已有的 SRT 文件用于合并

#### Scenario: 增量处理 — 即时合并 SRT
- **WHEN** Worker 完成一个新子录音的预处理
- **THEN** MUST 立即重写合并主 SRT（包含所有已有 SRT + 新生成 SRT）
- **AND** 不必等待所有子录音处理完成，已处理部分的字幕即时可用

#### Scenario: 会话级状态
- **WHEN** Worker 完成一个录音会话中所有待处理子录音的预处理
- **THEN** MUST 将 `processing.status` 设为 `preprocessed`（而非 `completed`）
- **AND** MUST 在 `processing` 中记录 `processed_segment_count`（已处理的 segment 数量）

#### Scenario: 并发控制
- **WHEN** Worker 处理多个主录音
- **THEN** 多个主录音之间 MAY 并发处理
- **AND** 同一主录音内的子录音 MUST 逐个顺序处理（保证时间连续性）
