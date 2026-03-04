## 1. 配置与依赖

- [x] 1.1 在 `WorkerConfig` 中新增配置项：`preprocess_asr_backend`（默认 `"apple"`）、`vad_engine`（默认 `"silero"`）
- [x] 1.2 更新 Worker 依赖：添加 `onnxruntime`、`silero-vad`、`PyObjC`（pyobjc-framework-Speech），移除 `torch`/`torchaudio` 依赖
- [x] 1.3 验证 `ffmpeg`/`ffprobe` 系统依赖可用性检查逻辑

## 2. 数据模型

- [x] 2.1 定义 `VADSegment`（start_ms, end_ms）和 `ASRSegment`（text, start_ms, end_ms）数据类
- [x] 2.2 定义 `VADEngine` Protocol（`detect()` + `segment_for_asr()`）
- [x] 2.3 定义 `PreprocessASRBackend` Protocol（`name`, `max_segment_duration`, `transcribe()`）

## 3. VAD 引擎实现

- [x] 3.1 创建 `pipeline/vad.py`，实现 `SileroVADOnnx` 类：纯 numpy + onnxruntime 加载 Silero VAD v6 ONNX 模型，512 样本窗口逐帧推理，滞回阈值策略（0.5/0.35）
- [x] 3.2 实现 `SileroVADOnnx.detect()` — 语音区域检测（min_speech 250ms, min_silence 100ms, pad 30ms）
- [x] 3.3 实现 `SileroVADOnnx.segment_for_asr()` — 贪心合并语音区域至 `max_duration - 5s`，超限开新段，硬切兜底
- [x] 3.4 实现 `FfmpegVAD` 类：调用 `ffmpeg silencedetect`（-20dB, 0.3s），解析 silence_start/silence_end
- [x] 3.5 实现 `FfmpegVAD.segment_for_asr()` — 取静音中点为候选切分点，贪心选择 10s~max_duration-5s 范围内最远切分点
- [x] 3.6 实现 `create_vad_engine(config)` 工厂函数
- [x] 3.7 为两种 VAD 引擎编写单元测试

## 4. Apple ASR 后端实现

- [x] 4.1 创建 `pipeline/asr.py`，定义 `PreprocessASRBackend` Protocol 和 `ASRSegment`，实现 `create_asr_backend(config)` 工厂函数
- [x] 4.2 创建 `pipeline/asr_apple.py`，实现 `AppleASRBackend` 类：PyObjC 桥接 `SFSpeechRecognizer`
- [x] 4.3 实现识别策略：On-device 优先 → Server fallback → 标记无结果
- [x] 4.4 实现 NSRunLoop 事件循环驱动异步回调
- [x] 4.5 实现 multiprocessing spawn context 隔离：子进程初始化、ProcessPoolExecutor 提交转写任务
- [x] 4.6 实现 VAD 分段音频的临时文件提取（FFmpeg `-ss -t`）与清理
- [x] 4.7 实现片段内时间偏移到子录音绝对时间的换算
- [x] 4.8 为 Apple ASR 后端编写单元测试（mock SFSpeechRecognizer）

## 5. SRT 生成与合并

- [x] 5.1 创建 `pipeline/srt.py`，实现 SRT 格式写入：序号递增、`HH:MM:SS,mmm --> HH:MM:SS,mmm` 时间戳、UTF-8 编码
- [x] 5.2 实现子录音 SRT 命名：`per_file_srt_name(base_name, segment_index)` — segment_index=0 → `{baseName}_00.srt`
- [x] 5.3 实现主录音 SRT 合并：按 segment_index 顺序合并，累加前序 segment duration 作为时间偏移
- [x] 5.4 为 SRT 生成和合并编写单元测试

## 6. 预处理流水线重构

- [x] 6.1 重构 `pipeline/preprocess.py`：移除 torch/torchaudio 依赖和降噪逻辑，保留 FFmpeg 转码（16kHz mono 16-bit PCM WAV）
- [x] 6.2 整合完整流水线：转码 → VAD 分段 → 预处理 ASR 转写 → SRT 生成
- [x] 6.3 实现子录音状态管理：开始时更新为 `preprocessing`，完成后更新为 `preprocessed`
- [x] 6.4 实现缺失音频文件跳过逻辑
- [x] 6.5 实现全静音音频处理：生成空 SRT，标记 `preprocessed`
- [x] 6.6 实现 ASR 转写失败重试（最多 3 次）

## 7. TaskProcessor 集成

- [x] 7.1 修改 `processor.py` Step 2，集成新的预处理流水线（替换旧的 AudioPreprocessor 调用）
- [x] 7.2 实现并发控制：同一主录音内子录音顺序处理，多个主录音间并发
- [x] 7.3 实现 SRT 文件写入 Vault 用户音频目录（`{user_id}/audio/{YYYY}/{MMDD}/`）
- [x] 7.4 集成测试：端到端验证完整流水线（下载 → 转码 → VAD → ASR → SRT）

## 8. 验证与清理

- [x] 8.1 运行全量单元测试，确保无回归
- [x] 8.2 清理 vault 目录下的 MagicMock 测试残留文件
- [x] 8.3 验证配置项在环境变量中的正确加载（`HEMORY_WORKER_PREPROCESS_ASR_BACKEND`、`HEMORY_WORKER_VAD_ENGINE`）

## 9. 增量预处理与状态改进

- [x] 9.1 Vault finalize 接口支持 preprocessed/completed/failed → pending 重触发（新 segment 数 > processed_segment_count）
- [x] 9.2 Vault 新增 `POST /ingest/audio/{user_id}/{base_name}/segment-status` 接口（Worker 回写子录音 preprocessStatus）
- [x] 9.3 Vault 新增 `GET /ingest/audio/{user_id}/{base_name}/srt/{filename}` 接口（Worker 下载已有 SRT）
- [x] 9.4 Worker AudioPreprocessor 增量处理：跳过已 preprocessed 子录音，每处理完一个新子录音立即重写合并主 SRT
- [x] 9.5 Worker TaskProcessor：async on_status_change 回调回写 preprocessStatus，跳过已处理 segment 的音频下载
- [x] 9.6 Worker AudioSegment 模型增加 `preprocess_status` 字段，TaskStatus 增加 `PREPROCESSED`
- [x] 9.7 Vault complete_task 状态改为 `preprocessed`，记录 `processed_segment_count`
- [x] 9.8 Vault models/admin 同步更新 preprocessed 状态
- [x] 9.9 测试验证：Vault 563 passed，Worker 95 passed
