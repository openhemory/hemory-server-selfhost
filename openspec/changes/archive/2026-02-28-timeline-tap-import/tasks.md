## 1. Timeline 点击交互层

- [x] 1.1 在 HomeView 的 `realTimelineView` ZStack 中添加透明 Tap Interaction Overlay（位于 Calendar Overlay 之上、Current Time Indicator 之下）
- [x] 1.2 实现 y 坐标到时间点的换算函数（基于 `pixelsPerMinute`，返回分钟精度时间）
- [x] 1.3 实现时间取整函数（取整到最近的整点或半点）
- [x] 1.4 实现命中检测函数：按优先级查询对话块（convId != nil 的 segment）→ 日程块（calendarEvents）→ 时间块（空白）
- [x] 1.5 日程块命中时弹出 mock 提示菜单（显示日程标题 + "日程详情 - 即将支持"）
- [x] 1.6 时间块命中时弹出 `.confirmationDialog` 操作菜单（"导入录音" / "导入对话字幕"）
- [x] 1.7 对话块命中时暂不响应（TODO 注释占位）

## 2. 导入录音 Sheet UI

- [x] 2.1 创建 `AudioImportView.swift`（Presentation/Views/），包含开始时间、结束时间选择器
- [x] 2.2 实现"选择文件"按钮，桥接 `UIDocumentPickerViewController`（支持 m4a/mp3/aac/wav/mp4）
- [x] 2.3 实现"从相册导入"按钮，桥接 `PHPickerViewController`（筛选视频）
- [x] 2.4 选择文件后显示文件名和大小，启用"导入"按钮
- [x] 2.5 点击"开始导入"后进入进度视图：显示进度条、当前步骤文字（转码中/切分中/生成元数据）、已完成/总计信息
- [x] 2.6 处理服务通过 `AsyncStream<ImportProgress>` 推送进度事件，UI 实时更新
- [x] 2.7 Debug 模式下在进度视图底部显示实时日志框（ScrollView + monospace），自动滚动到最新
- [x] 2.8 处理成功后关闭 sheet 并刷新时间线；失败时显示错误 alert

## 3. 导入对话字幕 Sheet UI

- [x] 3.1 创建 `SubtitleImportView.swift`（Presentation/Views/），包含开始时间、结束时间选择器
- [x] 3.2 实现"选择文件"按钮，桥接 `UIDocumentPickerViewController`（支持 srt/txt/md）
- [x] 3.3 点击"导入"按钮后将字幕文件复制到 App 沙盒对应目录，关闭 sheet
- [x] 3.4 文件复制失败时显示错误 alert

## 4. 音频导入处理服务

- [x] 4.1 ~~集成 ffmpeg-kit-ios SPM 依赖到 Xcode 项目~~ 已移除，SPM 包在当前 Xcode 版本下 resolve 失败，改用 AVFoundation 作为主要实现
- [x] 4.2 创建 `AudioImportProcessor.swift`（Data/Services/），定义处理接口（返回 `AsyncStream<ImportProgress>`）
- [x] 4.3 定义 `ImportProgress` 枚举：`.preparing(fileSize:estimatedSeconds:)` / `.transcoding(message:)` / `.splitting(current:total:)` / `.generatingMetadata` / `.log(String)` / `.completed` / `.failed(Error)`
- [x] 4.4 实现 AVFoundation 分段转码+切分：AVAssetReader + AVAssetWriter 按 timeRange 分段输出，30 分钟切分，无需中间大文件（FFmpegKit 代码保留在 `#if canImport` 条件编译中）
- [x] 4.5 实现视频文件音频轨道提取
- [x] 4.6 ~~Fallback 路径~~ AVFoundation 已作为主要实现路径，FFmpegKit 为可选增强
- [x] 4.7 实现文件命名：主文件 `YYYYMMDD_HHmmss.m4a`，分段 `_01`/`_02`...，处理文件名冲突
- [x] 4.8 实现元数据 JSON 生成（RecordingSessionMetadata 结构），写入 `YYYYMMDD_HHmmss.json`，推送 `.generatingMetadata` 事件
- [x] 4.9 确保多用户隔离音频目录 `Documents/Hemory/users/<user>/audio/iphone/` 自动创建
- [x] 4.10 实现错误处理：格式不支持、磁盘空间不足、转码中断时清理临时文件，推送 `.failed(Error)` 事件
- [x] 4.11 每个关键步骤推送 `.log(String)` 事件（ffmpeg 完整命令、执行耗时、文件大小、切分数量等）
- [x] 4.12 创建 `ImportSpeedTracker.swift` — 记录历史转码速率（EMA），基于文件大小估算耗时
- [x] 4.13 转码前推送 `.preparing(fileSize:estimatedSeconds:)` 事件，转码完成后更新速率

## 5. 全局 Debug 模式

- [x] 5.1 创建 `DebugModeManager.swift`（Data/Services/），ObservableObject 单例，`@Published var isEnabled: Bool`，UserDefaults 持久化
- [x] 5.2 在 SidebarView 的"其他"分组下新增 Debug 模式 Toggle（图标 `ladybug.fill`）
- [x] 5.3 导入进度视图中根据 `DebugModeManager.shared.isEnabled` 条件渲染日志框
- [x] 5.4 日志框样式：ScrollView + monospace 字体，高度约 200pt，自动滚动到最新日志

## 6. iOS App 元数据模型

- [x] 6.1 在 `Domain/Entities/` 下创建 `ImportedRecording.swift`，定义与 Watch App RecordingSessionMetadata 相同 schema 的结构体
- [x] 6.2 确保序列化后的 JSON 格式与 Watch App 完全一致

## 7. 系统共享入口

- [x] 7.1 在 Info.plist 中注册 Document Types（音频: m4a/mp3/aac/wav，视频: mp4，文本: srt/txt/md）
- [x] 7.2 扩展 `onOpenURL` 处理逻辑，支持 `himory://import-audio` 和 `himory://import-subtitle`
- [x] 7.3 实现文件类型判断路由：音视频文件 → 导入录音 sheet，文本文件 → 导入字幕 sheet
- [x] 7.4 外部共享文件时自动填充文件信息，开始时间默认为当前时间取整
- [x] 7.5 处理 App 未在前台时的冷启动共享场景

## 8. 验证

- [x] 8.1 验证点击时间线空白区域弹出操作菜单
- [x] 8.2 验证点击日程块区域弹出 mock 提示
- [x] 8.3 验证导入录音完整流程：选择文件 → 转码（显示进度）→ 切分（显示 N/M）→ 元数据生成 → 时间线刷新
- [x] 8.4 验证从相册导入视频的完整流程
- [x] 8.5 验证导入字幕完整流程
- [x] 8.6 验证从其他 App 共享文件到 Hemory 的路由和自动填充
- [x] 8.7 验证生成的 JSON 元数据与 Watch App 格式一致
- [x] 8.8 验证 Debug 模式开关：侧边栏 Toggle 开启/关闭，导入时日志框正确显示/隐藏
- [x] 8.9 验证日志框内容：ffmpeg 命令、耗时、文件大小等详细信息正确输出
