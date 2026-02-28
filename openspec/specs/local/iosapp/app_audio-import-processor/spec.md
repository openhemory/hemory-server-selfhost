# spec.local.iosapp.app_audio-import-processor

> 音频导入处理服务 — AVFoundation 转码、30 分钟拆分、元数据 JSON 生成、文件存储

## Dependencies

- `spec.arch.iosapp`

## ADDED Requirements

### Requirement: 音频转码为统一规格
iOS App SHALL 提供音频导入处理服务，将导入的音视频文件转码为与 Watch App 一致的统一音频规格。

#### Scenario: 转码参数
- **WHEN** 用户导入音视频文件
- **THEN** MUST 使用 AVAssetReader + AVAssetWriter 将文件转码为以下规格：
  - 编码: AAC-LC
  - 采样率: 16000 Hz
  - 声道: mono (1)
  - 码率: 48 kbps
  - 容器: M4A (.m4a)
- **THEN** 如果未来集成 FFmpegKit（通过 `#if canImport(ffmpegkit)` 条件编译），MAY 使用 ffmpeg 替代 AVFoundation 以获得更好的格式兼容性和性能

#### Scenario: 视频文件处理
- **WHEN** 导入的文件为视频格式（mp4 等）
- **THEN** MUST 仅提取音频轨道进行转码
- **THEN** MUST 丢弃视频轨道

#### Scenario: 转码在后台线程执行
- **WHEN** 转码任务开始
- **THEN** MUST 在后台线程执行转码
- **THEN** MUST NOT 阻塞主线程
- **THEN** 完成后 MUST 回到主线程通知调用方

### Requirement: 一步转码+切分
iOS App 音频导入处理服务 SHALL 将转码和按 30 分钟切分合并执行，避免生成完整的中间文件。

#### Scenario: AVFoundation 分段转码（当前实现）
- **WHEN** 用户导入音视频文件
- **THEN** MUST 使用 AVAssetReader + AVAssetWriter 按 timeRange 分段转码输出
- **THEN** 每段 MUST 独立转码，不生成完整中间文件

#### Scenario: FFmpegKit 合并命令（可选增强）
- **WHEN** FFmpegKit 已集成（`#if canImport(ffmpegkit)`）
- **THEN** MAY 使用单个 ffmpeg 命令同时完成转码和切分：
  ```
  ffmpeg -i input -ac 1 -ar 16000 -b:a 48k -c:a aac -vn -f segment -segment_time 1800 -reset_timestamps 1 output_%02d.m4a
  ```

#### Scenario: 短音频不切分
- **WHEN** 源音频时长不超过 30 分钟
- **THEN** MUST 保留为单个文件，不进行切分
- **THEN** MUST NOT 生成完整中间文件

### Requirement: 进度估算
iOS App 音频导入处理服务 SHALL 基于真实文件 I/O 驱动进度上报。

#### Scenario: 进度监控
- **WHEN** 一步转码+切分执行中
- **THEN** MUST 并行轮询输出目录（0.5s 间隔）
- **THEN** MUST 统计已完成的段文件数（排除正在写入的最后一个）
- **THEN** MUST 读取当前正在写入文件的大小，与预估段大小（48kbps * 1800s / 8）比较计算段内进度
- **THEN** 总进度 = `(已完成段 + 当前段写入比例) / 总段数`

#### Scenario: 准备阶段
- **WHEN** 转码开始前
- **THEN** MUST 获取源文件总时长
- **THEN** MUST 计算预计段数（总时长 / 1800s，向上取整）
- **THEN** MUST 推送 `.preparing(totalDuration:estimatedSegments:)` 事件

#### Scenario: 速率记录
- **WHEN** 每次转码完成
- **THEN** MUST 记录处理速率（bytes/second）到 UserDefaults
- **THEN** MUST 使用指数移动平均（70% 历史 + 30% 新值）更新速率
- **THEN** 保留用于后续预估时间显示等扩展

### Requirement: 文件命名规范
iOS App 音频导入处理服务 SHALL 按照与 Watch App 一致的命名规范命名输出文件。

#### Scenario: 主文件命名
- **WHEN** 生成输出文件
- **THEN** 主文件（第一段）MUST 命名为 `YYYYMMDD_HHmmss.m4a`
- **THEN** 时间戳 MUST 基于用户设定的开始时间，使用系统当前时区

#### Scenario: 分段文件命名
- **WHEN** 音频被拆分为多段
- **THEN** 第二段起 MUST 命名为 `YYYYMMDD_HHmmss_01.m4a`、`YYYYMMDD_HHmmss_02.m4a`，依次递增
- **THEN** 分段编号 MUST 使用两位数字，从 01 开始

### Requirement: 元数据 JSON 生成
iOS App 音频导入处理服务 SHALL 为每次导入生成元数据 JSON 文件，结构与 Watch App 的 RecordingSessionMetadata 一致。

#### Scenario: 元数据文件生成
- **WHEN** 音频处理和拆分完成
- **THEN** MUST 生成 `YYYYMMDD_HHmmss.json` 元数据文件
- **THEN** JSON MUST 包含以下字段：
  - `schemaVersion`: 1
  - `sessionId`: baseName（如 "20260226_140000"）
  - `sessionStartTime`: 用户设定的开始时间（ISO 8601 UTC）
  - `segments`: 子录音数组

#### Scenario: 子录音元数据
- **WHEN** 生成 segments 数组
- **THEN** 每个 segment MUST 包含：
  - `segmentIndex`: 0 为主文件，1+ 为分段
  - `fileName`: 文件名
  - `createdAt`: 该段对应的时间（基于开始时间 + 段偏移）
  - `duration`: 该段时长（秒）
  - `fileSize`: 该段文件大小（字节）
  - `status`: "completed"

### Requirement: 文件存储目录
iOS App 音频导入处理服务 SHALL 将处理后的文件存储到多用户隔离的音频目录。

#### Scenario: 存储路径
- **WHEN** 音频处理完成
- **THEN** 所有输出文件（音频 + JSON）MUST 存储到 `Documents/Hemory/users/<hashed_user_id>/audio/iphone/` 目录
- **THEN** 路径中的 `<hashed_user_id>` MUST 由 `UserDirectoryBindingService.getCurrentUserDirectory()` 提供
- **THEN** 如果目录不存在，MUST 自动创建

#### Scenario: 文件名冲突
- **WHEN** 目标路径已存在同名文件
- **THEN** MUST 在文件名中追加递增后缀避免覆盖（如 `YYYYMMDD_HHmmss_v2.m4a`）

### Requirement: 错误处理
iOS App 音频导入处理服务 SHALL 对处理过程中的错误进行捕获和报告。

#### Scenario: 格式不支持
- **WHEN** ffmpeg/AVFoundation 无法解码输入文件
- **THEN** MUST 抛出明确的错误，包含"不支持的文件格式"信息

#### Scenario: 相册视频加载失败
- **WHEN** 从相册选择的视频无法通过 `loadTransferable` 加载
- **THEN** MUST 依次尝试 `.movie` 和 `.mpeg4Movie` 两种 contentType
- **THEN** 如果均失败，MUST 向用户显示明确的错误提示

#### Scenario: 磁盘空间不足
- **WHEN** 写入输出文件时磁盘空间不足
- **THEN** MUST 清理已生成的临时文件
- **THEN** MUST 抛出明确的错误，包含"磁盘空间不足"信息

#### Scenario: 转码中断
- **WHEN** 用户在转码过程中关闭 App 或取消操作
- **THEN** MUST 清理已生成的临时文件和不完整的输出文件
