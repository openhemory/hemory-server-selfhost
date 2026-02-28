## Context

当前 HomeView 的时间线是纯展示型的，所有图层（录音色块、睡眠块、日历事件、健康数据）都设置了 `allowsHitTesting(false)`。TimelineViewModel 使用 `ObservableObject` + `@Published`，数据来自 Vault 服务端 + 本地缓存。

现有 URL scheme `himory://` 仅用于 Watch Complication 的 `himory://record` 深度链接。iOS App 的 Info.plist 已启用 `UIFileSharingEnabled` 和 `UISupportsDocumentBrowser`，但未注册具体的 Document Types。

项目无 DIContainer，Service 使用单例模式（如 `TimelineService.shared`、`CalendarService.shared`）。

## Goals / Non-Goals

**Goals:**
- Timeline 支持点击交互，按图层优先级响应对话块、日程块、时间块
- 提供导入录音的完整流程：文件选择 → ffmpeg 转码 → 30 分钟拆分 → 元数据生成
- 提供导入对话字幕的入口和 UI
- 支持 iOS 系统级文件共享（"打开方式" / "共享"到 Hemory）

**Non-Goals:**
- 对话块的点击响应（列为 TODO，本次不实现）
- 日程块的实际功能（本次仅 mock 提示）
- 导入后的上传到 Vault（后续迭代）
- 字幕文件的解析和展示逻辑（本次仅导入存储）

## Decisions

### D1: 点击命中检测方案 — 透明覆盖层 + 坐标换算

**选择**: 在 `realTimelineView` 的 ZStack 最顶层（Current Time Indicator 之下）添加一个透明的 tap gesture 覆盖层，通过点击的 y 坐标换算出对应时间点，再查询 ViewModel 中的数据判断命中了什么。

**替代方案**: 给每个日历事件块单独加 `onTapGesture`。但这样无法捕获空白区域的点击，且需要移除 CalendarOverlayView 的 `allowsHitTesting(false)` 并重构其内部结构。

**理由**: 统一的覆盖层方案更简洁，一个手势处理所有命中逻辑，不需要改动现有 Overlay View 的结构。命中优先级在一个函数中集中管理。

### D2: 命中优先级判断逻辑

点击 y 坐标 → 换算为时间点（分钟精度）→ 按优先级查询：

1. 对话块：遍历 `segments` 找 `convId != nil` 且时间范围包含该时间点的 → TODO（本次跳过）
2. 日程块：遍历 `calendarEvents` 找时间范围包含该时间点的 → 弹出 mock 提示
3. 时间块：以上都未命中 → 弹出导入操作菜单

健康数据块和录音色块不参与命中检测。

### D3: 时间取整规则

点击位置换算出的时间，取整到最近的整点或半点作为默认开始时间：
- 14:00~14:29 → 14:00
- 14:30~14:59 → 14:30

结束时间默认为开始时间 + 1 小时。

### D4: ffmpeg 集成方案 — ffmpegkit-ios SPM

**选择**: 使用 `ffmpeg-kit` 的 iOS SPM 包（`ffmpeg-kit-ios-full` 或 `ffmpeg-kit-ios-min`）。

**替代方案**: 通过 `AVAssetExportSession` 原生转码。但 AVAssetExportSession 不支持精确的时间切割和自定义编码参数（如 16kHz 采样率），且无法处理部分格式（如某些 aac raw 文件）。

**理由**: ffmpeg-kit 提供完整的 ffmpeg 命令行能力，可以精确控制输出参数，与 Watch App 的音频规格完全对齐。SPM 集成简单。

### D5: 音频转码参数 — 一步转码+切分

统一输出规格（与 Watch App 一致）：
- 编码: AAC-LC
- 采样率: 16000 Hz
- 声道: mono
- 码率: 48 kbps
- 容器: M4A（`.m4a`）

ffmpeg 一步转码+切分命令模板：
```
ffmpeg -i input.mp3 -ac 1 -ar 16000 -b:a 48k -c:a aac -vn -f segment -segment_time 1800 -reset_timestamps 1 baseName_%02d.m4a
```

**设计决策**: 将转码和切分合并为一个 ffmpeg 命令，而非先转码再切分。

优势：
- 流式处理：ffmpeg 逐帧读取、编码、按时间点切割写入，不需要生成完整的中间文件
- 减少临时磁盘占用：10 小时音频不再需要 ~210MB 的中间文件
- 少一次文件 I/O：不需要再读一遍已转码文件进行切分
- 进度更自然：每完成一段即可报告

短音频（≤ 30 分钟）只输出一个文件，ffmpeg segment muxer 自动处理。

Fallback（FFmpegKit 未集成时）：使用 AVAssetReader + AVAssetWriter，按 timeRange 分段转码输出，同样避免生成完整中间文件。

拆分后重命名：第一段为 `YYYYMMDD_HHmmss.m4a`，后续为 `YYYYMMDD_HHmmss_01.m4a`、`_02.m4a`...

### D6: 文件存储目录

导入的音频存储在 App 沙盒 Documents 目录下的 `/audio/` 子目录：
```
Documents/
  audio/
    20260226_140000.m4a        # 主文件（第一段）
    20260226_140000_01.m4a     # 第二段
    20260226_140000_02.m4a     # 第三段
    20260226_140000.json       # 元数据
```

### D7: 元数据结构复用

复用 Watch App 的 `RecordingSessionMetadata` 和 `SegmentMetadata` 结构。iOS App 需要将这两个 struct 提取到共享模块，或在 iOS App 端定义相同结构。

考虑到当前项目没有共享 framework，选择在 iOS App 的 `Domain/Entities/` 下定义 `ImportedRecording.swift`，包含与 Watch App 相同的 JSON schema，确保序列化后的 JSON 格式一致。

### D8: 系统共享入口 — Document Types + onOpenURL

**选择**: 在 Info.plist 注册 Document Types（音频和文本 UTType），当用户从其他 App "共享"或"打开方式"选择 Hemory 时，系统通过 URL 传递文件。iOS App 在 `onOpenURL` 中解析文件类型，自动跳转到对应导入页面。

扩展现有 `himory://` scheme：
- `himory://import-audio?file=<path>` → 打开录音导入页
- `himory://import-subtitle?file=<path>` → 打开字幕导入页

同时注册 Document Types 让系统直接传递文件 URL。

### D9: 文件选择器实现

- 音频/视频文件选择：`UIDocumentPickerViewController`，配置 `UTType` 为 `.audio`, `.mpeg4Movie`, `.movie`
- 相册视频选择：`PHPickerViewController`，filter 为 `.videos`
- 字幕文件选择：`UIDocumentPickerViewController`，配置 `UTType` 为 `.plainText`, `.text`（覆盖 srt/txt/md）

均通过 SwiftUI 的 `UIViewControllerRepresentable` 桥接。

### D10: 导入进度显示与步骤状态

转码和切分合并为一步，进度基于真实文件 I/O 驱动：

1. **准备** — 获取源文件总时长，计算预计段数（总时长 / 1800s）
2. **转码+切分中** — ffmpeg 一步完成，并行轮询 temp 目录（0.5s 间隔）监控：
   - 已完成段数：已关闭的输出文件数（排除最后一个正在写入的）
   - 当前段进度：正在写入文件的大小 / 预估段大小（48kbps * 1800s / 8 ≈ 10.5MB）
   - 总进度 = `(已完成段 + 当前段写入比例) / 总段数 * 90%`
3. **生成元数据** — 进度 95%
4. **完成** — 进度 100%，显示结果摘要（文件名、段数），用户点击"确认"后关闭 sheet 并刷新时间线

UI 组件：
- 进度条：由真实文件写入驱动，不使用 Timer 或动画估算
- 当前步骤文字 + 完成比例（如 "2/5 段 (36%)"）
- 完成后显示摘要 + 确认按钮（不自动关闭）
- 失败时显示错误 alert，并清理临时文件

历史速率记录（`ImportSpeedTracker`）：
- 每次转码完成后用 EMA（70% 历史 + 30% 新值）记录 bytes/second 到 UserDefaults
- 保留用于后续预估时间显示等扩展

处理服务通过 `AsyncStream<ImportProgress>` 向 UI 推送进度事件：
```swift
enum ImportProgress {
    case preparing(totalDuration: Double, estimatedSegments: Int)
    case transcoding(completedSegments: Int, totalSegments: Int, segmentProgress: Double)
    case generatingMetadata
    case log(String)       // Debug 模式下的详细日志
    case completed
    case failed(Error)
}
```

### D11: 全局 Debug 模式

**选择**: 使用 `DebugModeManager`（ObservableObject 单例）+ UserDefaults 持久化，在侧边栏菜单中提供 Toggle 快捷开关。

开启 Debug 模式后的效果：
- 导入界面底部显示实时日志框（ScrollView + monospace 字体），自动滚动到最新日志
- 日志内容包括：ffmpeg 完整命令、执行耗时、文件大小、切分数量、错误详情等
- 日志框高度约 200pt，可手动展开/收起

实现方式：
- `DebugModeManager.shared.isEnabled` 作为全局开关
- 导入界面通过 `@ObservedObject` 监听开关状态，条件渲染日志框
- 处理服务在执行每个步骤时通过 `.log(String)` 事件推送详细日志
- 侧边栏 Toggle 放在"其他"分组下，图标用 `ladybug.fill`，标题 "Debug 模式"

## Risks / Trade-offs

- **ffmpeg-kit 包体积**: ffmpeg-kit-ios-full 约 40-60MB，min 版约 15MB → 使用 min 版（包含 AAC 编码器即可），或按需选择 `min-gpl` 变体
- **大文件处理内存**: 导入几小时的音频文件时 ffmpeg 内存占用 → ffmpeg-kit 使用流式处理，不会一次性加载整个文件到内存，风险可控
- **相册视频权限**: 需要 `NSPhotoLibraryUsageDescription` → 仅在用户选择"从相册导入"时触发权限请求
- **Document Types 冲突**: 注册过多文件类型可能导致 Hemory 出现在不相关的"打开方式"列表中 → 精确限定 UTType，只注册音频和特定文本格式

## Open Questions

- ffmpeg-kit SPM 包的具体版本选择（full vs min vs min-gpl），需要确认 min 版是否包含所有需要的编解码器
- 导入的音频是否需要立即触发上传到 Vault，还是等待下次同步周期
- 字幕文件导入后的存储格式和目录结构（是否也放在 `/audio/` 下，还是单独的 `/subtitles/` 目录）
