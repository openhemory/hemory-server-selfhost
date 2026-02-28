## 1. 代码共享准备

- [x] 1.1 将 `ADTSVerificationService.swift` 添加到 iOS target membership（Xcode project.pbxproj），确保 iOS App 可编译该文件
- [x] 1.2 将 `Recording.swift`（Recording 模型、RecordingSessionMetadata、RecordingManager、文件名解析逻辑）添加到 iOS target membership
- [x] 1.3 检查共享文件中是否有 WatchKit 依赖（`import WatchKit`、`WKInterfaceDevice` 等），如有则用 `#if os(watchOS)` 条件编译隔离

## 2. iPhoneRecordingViewModel 核心录音

- [x] 2.1 新建 `app/Hemory/Data/Services/iPhoneRecordingViewModel.swift`，声明为 `class iPhoneRecordingViewModel: NSObject, ObservableObject, AVAudioRecorderDelegate`，定义所有 `@Published` 状态属性（isRecording、isPaused、elapsedSeconds、isPreparing、showInterruptionWarning、showLowBatteryWarning、showTooShortHint、currentSegmentIndex 等）
- [x] 2.2 实现 `startRecording(retryCount:)` — 请求麦克风权限、配置 AVAudioSession（playAndRecord）、创建 ADTS 格式 AVAudioRecorder（AAC-LC, 16kHz, mono, 48kbps, kAudioFileAAC_ADTSType）、临时文件 `_` 前缀命名、启动计时器和电量检查定时器、写入 RecordingSessionMetadata JSON、失败重试（最多 3 次，递增延迟）
- [x] 2.3 实现 `pauseRecording()` / `resumeRecording()` — 暂停/恢复 AVAudioRecorder，管理 pausedDuration
- [x] 2.4 实现 `stopRecording()` + `finalizeRecording()` — 停止录音、delegate 回调中检查最短时长（10 秒）、移除 `_` 前缀、后台线程计算 CRC32、入队上传、主线程立即重置 UI 状态
- [x] 2.5 实现 `cancelRecording()` — 停止录音、删除临时文件、重置状态

## 3. 会话分段

- [x] 3.1 实现会话状态管理 — `sessionBaseFileName`、`sessionSegmentIndex`、`previousSegmentsDuration`、`sessionStartTime`、`totalSessionElapsedSeconds` 计算属性
- [x] 3.2 实现文件命名逻辑 — segment 0: `yyyyMMdd_HHmmss.aac`，segment 1+: `yyyyMMdd_HHmmss_NN.aac`，临时文件加 `_` 前缀
- [x] 3.3 实现 `autoSplitRecording()` — 30 分钟触发、`isSplittingSegment` 防重入、停止当前段并入队上传、`splitCompletionHandler` + 3 秒超时、1 秒延迟后递增 segmentIndex 并 startRecording()、不 deactivate 音频会话
- [x] 3.4 实现 RecordingSessionMetadata 写入与更新 — 会话开始时创建 JSON，每段完成时更新 segment 状态（recording → completed / interrupted）

## 4. 中断恢复

- [x] 4.1 注册 `AVAudioSession.interruptionNotification` 监听，实现 `handleAudioInterruption()` — 区分 `.began` / `.ended`，中断开始时保存当前段并保留会话状态
- [x] 4.2 实现麦克风可用性检测 — `micCheckTimer`（每秒轮询）、检查 `isOtherAudioPlaying` 和 `secondaryAudioShouldBeSilencedHint`、持续空闲 5 秒后尝试激活音频会话
- [x] 4.3 实现 iOS `.ended` + `.shouldResume` 快速恢复路径 — 收到 `.ended` 且 options 包含 `.shouldResume` 时立即恢复，无需等待 5 秒空闲检测
- [x] 4.4 实现 `dismissWarningAndResume()` — 停止 micCheckTimer、隐藏警告、递增 segmentIndex、startRecording() 新建子录音
- [x] 4.5 实现自动恢复失败重试 — 最多 30 次，超过后发送本地通知提醒用户手动恢复
- [x] 4.6 实现用户手动恢复/放弃 — 恢复按钮调用 dismissWarningAndResume()，停止按钮重置会话状态并触发已保存分段的上传

## 5. 启动修复

- [x] 5.1 实现 `fixOrphanedRecordings()` — App 启动后延迟 3 秒执行，扫描 `audio/iphone/` 目录下 `_*.aac` 文件，排除当前活跃录音，调用 ADTSVerificationService.recoverADTSFile() 恢复或删除
- [x] 5.2 恢复成功的文件移除 `_` 前缀并入队上传，设置 `isInitialized = true`

## 6. 电量监控

- [x] 6.1 实现电量检查定时器（每 30 秒）— 启用 `UIDevice.current.isBatteryMonitoringEnabled`，读取 `batteryLevel`
- [x] 6.2 电量 ≤ 15% 设置 `showLowBatteryWarning = true`，电量 ≤ 1% 自动停止录音并保存

## 7. 录音卡片 UI

- [x] 7.1 新建 `app/Hemory/Presentation/Views/RecordingCardView.swift` — 接收 `iPhoneRecordingViewModel` 作为 ObservedObject
- [x] 7.2 实现实时时长显示 — 格式 `MM:SS` / `H:MM:SS`，数据源 `totalSessionElapsedSeconds`
- [x] 7.3 实现真实波形可视化 — 每 100ms 调用 `updateMeters()`，归一化 `averagePower(forChannel: 0)` 到 0~1，滚动波形条
- [x] 7.4 实现暂停/恢复按钮和停止按钮
- [x] 7.5 实现分段指示（`currentSegmentIndex > 0` 时显示"第 N 段"）
- [x] 7.6 实现中断警告覆盖层 — 显示中断原因、"恢复录音"/"停止录音"按钮、自动恢复中显示加载指示器
- [x] 7.7 实现低电量警告条和录音过短 toast 提示

## 8. HomeView 接入

- [x] 8.1 在 `HemoryApp.swift` 中初始化 `iPhoneRecordingViewModel` 并注入为 `@EnvironmentObject`，触发启动修复
- [x] 8.2 修改 `HomeView.swift` 麦克风按钮 — 移除 `isRecording.toggle()` mock 逻辑，接入 `iPhoneRecordingViewModel.startRecording()` / `stopRecording()`
- [x] 8.3 替换 HomeView 中的 mock 录音卡片为 `RecordingCardView`，由 `iPhoneRecordingViewModel.isRecording` 控制显示

## 9. 上传服务

- [x] 9.1 新建 `app/Hemory/Data/Services/iPhoneVaultUploader.swift` — 从 Watch VaultUploader 复制核心上传逻辑（init → chunk → complete 三步协议、256KB 分块、CRC32 校验）
- [x] 9.2 适配 iOS 认证层 — 替换 WatchAuthManager 为 iOS 端的 token 获取方式
- [ ] 9.3 实现 LAN 优先端点发现 — 从 Router 获取端点、LAN 探测（2 秒超时）、tunnel 回退、5 分钟缓存
- [x] 9.4 实现上传队列持久化 — `pending_uploads.json`，App 重启后自动恢复
- [ ] 9.5 实现 Wi-Fi Only 模式 — NWPathMonitor 监控、蜂窝暂停、`allowCellularOnce` 手动覆盖
- [x] 9.6 实现重试与错误处理 — 指数退避最多 10 次、401 触发 token 刷新、网络恢复重置重试计数
- [ ] 9.7 实现 `syncUploadStatus()` — 与服务端对账，标记已上传/重新入队缺失文件
- [ ] 9.8 实现会话终结 — 用户放弃恢复时调用 `POST /ingest/audio/{userId}/{baseName}/finalize`

## 10. 录音列表统一与扩展

- [x] 10.1 新建 `iPhoneRecordingsView.swift` 统一列表，同时加载录制和导入的会话，按时间倒序混合排列
- [x] 10.2 使用 `UnifiedSession` / `UnifiedSegment` 模型抽象两种来源，通过 JSON `source` 字段区分（`"recorded"` / `"imported"`），兼容旧数据回退到 `originalFileName`/`processingStatus` 检测
- [x] 10.3 列表项 UI 区分来源：红色麦克风图标 + "录制" 标签 / 蓝色下载图标 + "导入" 标签
- [x] 10.4 多段会话可展开查看子段，每段支持点击播放（通过 `AudioPlayerService`）
- [x] 10.5 修改 `SidebarView.swift` — 将 `iPhoneImportedFilesView` 引用替换为 `iPhoneRecordingsView`
- [x] 10.6 删除交互改为左滑删除（`swipeActions`），仅显示垃圾桶图标，无文字，行背景无圆角
- [x] 10.7 删除前先停止 `AudioPlayerService` 播放，再删除文件
- [x] 10.8 移除 `...` 菜单按钮，删除操作完全由左滑手势承担
- [x] 10.9 列表从 `ScrollView` + `LazyVStack` 改为 `List`（透明样式），以支持原生 swipeActions

## 11. 清理与废弃

- [x] 11.1 标记 `AudioRecordingService.swift` 为 `@available(*, deprecated, message: "Use iPhoneRecordingViewModel instead")`
- [x] 11.2 移除 HomeView 中对 `AudioRecordingService` 的引用（如有）

## 12. 录音卡片全局置顶重构

- [x] 12.1 将 `RecordingCardView` 从 ScrollView 内移到 VStack 中 headerView/GlobalStatusBar 之后、ScrollView 之前，从顶部按钮下方展开
- [x] 12.2 重写 `RecordingCardView` 为紧凑单行布局（~46pt 高度）：脉冲指示灯 + 时间 | Canvas 波形 | 暂停/停止按钮
- [x] 12.3 实现 `LiveWaveformView`（Canvas 绘制）— DAW 风格滚动波形，60 根直角柱子，dB 归一化，中心对称，青蓝到亮紫渐变色
- [x] 12.4 实现 `PulseModifier` — 录音中红色指示灯 0.8 秒脉冲动画
- [x] 12.5 背景使用纯色 `Color.hemoryCard.opacity(0.95)` + 阴影

## 13. source 字段标识

- [x] 13.1 在 `iPhoneRecordingSessionMetadata` 中添加 `source: String?` 字段，默认 `"recorded"`
- [x] 13.2 在 `ImportedSessionMetadata` 中添加 `source: String?` 字段，默认 `"imported"`
- [x] 13.3 更新 `iPhoneRecordingsView` 加载逻辑：优先使用 `source` 字段判断来源，兼容旧数据回退

## 14. 麦克风按钮录音中状态

- [x] 14.1 录音中时顶部麦克风按钮变为纯状态指示（红色背景 + 脉冲动画），不可点击，防止误触停止
- [x] 14.2 暂停时指示灯降低透明度且停止脉冲
- [x] 14.3 仅未录音时按钮可点击启动录音

## 15. 录音波形性能优化

- [x] 15.1 新建 `AudioMeter` 类（`CurrentValueSubject<Float, Never>`），将高频音频电平更新与 ViewModel 的 `objectWillChange` 完全隔离
- [x] 15.2 `iPhoneRecordingViewModel` 新增独立的 250ms metering timer，驱动 `AudioMeter.level`，暂停/停止时清理
- [x] 15.3 `RecordingCardView` 改用 `viewModel.audioMeter` 传递给波形视图，不再在 body 中调用 `getCurrentLevel()`
- [x] 15.4 `LiveWaveformView` 通过 Combine `.throttle(250ms)` 订阅 `AudioMeter.subject`，仅在有新采样时触发重绘（~4Hz）
- [x] 15.5 波形柱子从 `roundedRect` 改为 `CGRect` 直接填充，减少路径计算开销
- [x] 15.6 波形颜色从固定 `hemoryBlue` 改为随振幅从青蓝渐变到亮紫（hue 0.55~0.67）
- [x] 15.7 录音卡片背景从 `.ultraThinMaterial`（实时高斯模糊）改为纯色 `Color.hemoryCard.opacity(0.95)`
