## Why

迭代 Timeline 主界面交互上的新功能：让用户可以点击时间线上的不同区域触发对应操作，并支持手动导入外部录音和对话字幕到指定时间段，补充 Watch 自动录音之外的内容来源。

## What Changes

- Timeline 增加点击命中检测，按图层优先级响应不同类型的块
- 点击日程块（CalendarEvent）弹出 mock 菜单（占位，未来扩展）
- 点击空白时间区域弹出操作菜单：导入录音 / 导入对话字幕
- 新增导入录音功能：选择文件或相册视频 → 点击开始导入 → 界面显示导入进度和当前处理任务 → ffmpeg 一步完成转码+切分（流式处理，无需中间大文件） → 生成对应描述 JSON
- 导入过程中实时显示进度条（基于已完成段数和当前段文件写入大小驱动，反映真实处理进度）、当前步骤和完成比例；完成后显示结果摘要，用户确认后关闭
- 新增全局 Debug 模式：在侧边栏菜单中提供快捷开关，开启后导入界面显示实时日志框，输出 ffmpeg 命令、处理耗时等详细日志
- 新增导入字幕功能：选择 srt/txt/md 文件导入
- 支持 iOS 系统级文件共享（其他 App 通过"共享"或"打开方式"发送文件到 Hemory）
- 音频统一规格：AAC-LC, 16kHz, mono, 48kbps，M4A 容器，与 Watch App 编码参数一致
- 文件命名和元数据结构复用 Watch App 的 `RecordingSessionMetadata` 规范

## Capabilities

### New Capabilities
- `local/iosapp/ui_timeline-tap-interaction`: Timeline 点击命中检测与响应逻辑 — 按图层优先级（对话块 > 日程块 > 时间块）判断命中，健康数据块和录音块不响应
- `local/iosapp/ui_audio-import`: 导入录音 sheet UI — 开始/结束时间选择、文件选择器（音视频格式）、相册视频选择器
- `local/iosapp/ui_subtitle-import`: 导入对话字幕 sheet UI — 开始/结束时间选择、文件选择器（srt/txt/md）
- `local/iosapp/app_audio-import-processor`: 音频导入处理服务 — ffmpeg 转码、30 分钟切分、元数据 JSON 生成、文件存储到 /audio 目录，支持进度回调和步骤状态上报
- `local/iosapp/ui_import-progress`: 导入进度 UI — 进度条、当前步骤文字、已完成/总计信息；Debug 模式下额外显示实时日志框
- `local/iosapp/app_debug-mode`: 全局 Debug 模式 — UserDefaults 持久化开关，侧边栏菜单快捷切换，控制日志框等调试 UI 的显示
- `local/iosapp/inf_share-extension`: 系统共享入口 — 注册 Document Types、响应外部 App 共享文件、自动跳转到对应导入页面

### Modified Capabilities
- `local/iosapp/ui_timeline`: 时间线视图需要移除部分图层的 `allowsHitTesting(false)`，增加点击手势和命中检测逻辑

## Impact

- **iOS App 代码**：HomeView.swift 需要增加手势识别和命中检测逻辑；新增 3 个 View（交互菜单、录音导入 sheet、字幕导入 sheet）；新增音频处理 Service；导入界面增加进度显示和日志框组件
- **SidebarView.swift**：菜单区新增 Debug 模式开关（Toggle），控制全局 `DebugModeManager.shared.isEnabled`
- **第三方依赖**：需要集成 `ffmpeg-kit-ios`（或 `mobile-ffmpeg`）用于设备端音频转码和拆分
- **Info.plist**：需要注册新的 Document Types（音频、视频、文本格式）用于系统共享
- **存储**：导入的音频文件存储在 App 沙盒 `/audio/` 目录，元数据 JSON 与音频文件同目录
- **现有功能无破坏性变更**：录音块和健康数据块保持 `allowsHitTesting(false)` 不变
