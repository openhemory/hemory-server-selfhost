## Why

Watch App 已具备完整的录音能力（后台录音、会话分段、中断恢复、启动修复、上传），但 iPhone 端虽然已有 `AudioRecordingService` 基础录音服务，HomeView 的麦克风按钮却只是装饰性的（toggle 一个 bool，显示假波形和硬编码时长）。

用户在以下场景需要 iPhone 直接录音：
- 没有佩戴 Watch 时（充电、忘带）
- Watch 电量不足时作为备选
- 需要更高质量录音时（iPhone 麦克风阵列优于 Watch）
- 会议/课堂等场景下 iPhone 放桌上比 Watch 更自然

本提案将 Watch App 经过验证的录音架构移植到 iPhone，复用核心模式（ADTS 格式、会话分段、临时文件约定、中断恢复、启动修复），同时适配 iOS 平台特性（`AVAudioSession` 后台模式、无需 `ExtendedRuntimeSession`）。

## What Changes

### 1. 重构 AudioRecordingService → iPhoneRecordingViewModel

现有 `AudioRecordingService` 是一个简单的 actor，只有 start/stop/cancel，缺少：
- 会话分段（session + segments）
- ADTS 格式（当前用 M4A）
- 中断处理与自动恢复
- 启动时孤儿文件修复
- 录音时长计时与 UI 状态管理

新建 `iPhoneRecordingViewModel`（ObservableObject），对标 Watch 的 `RecordingViewModel`，包含：

- **录音生命周期**：start / pause / resume / stop，带重试机制（最多 3 次）
- **会话分段**：`sessionBaseFileName` + `sessionSegmentIndex`，30 分钟自动切分（`autoSplitRecording`）
- **ADTS 格式**：AAC-LC, 16kHz, mono, 48kbps，ADTS 容器（与 Watch 一致），天然抗崩溃
- **音频中断处理**：监听 `AVAudioSession.interruptionNotification`，区分中断类型，支持自动恢复（麦克风空闲检测 → 自动开始下一段）
- **启动修复**：App 启动时扫描临时目录，通过 `ADTSVerificationService` 恢复孤儿文件
- **电量检查**：低电量警告（15%），极低电量自动停止（1%）— 使用 `UIDevice.current.batteryLevel`
- **录音时长上限**：单段 30 分钟自动切分，无总时长限制

### 2. iOS 后台录音

iOS 后台录音不需要 `ExtendedRuntimeSession`，使用标准 `AVAudioSession` 后台模式：
- Info.plist 已声明 `UIBackgroundModes: audio`（已存在）
- 配置 `AVAudioSession.Category.playAndRecord` + `.allowBluetooth`
- 后台录音无时间限制（只要音频会话保持活跃）
- 无需 30 分钟自动切分来规避运行时限制（但保留切分逻辑以控制单文件大小，便于上传）

### 3. 文件存储与命名

复用 Watch App 的文件约定，存储在 iPhone 专属子目录：

```
Documents/Hemory/users/<hash>/audio/iphone/
  _20260227_143000.aac          ← 录音中（临时文件，下划线前缀）
  20260227_143000.aac           ← 完成的主文件（segment 0）
  20260227_143000_01.aac        ← 分段文件（segment 1）
  20260227_143000.json          ← 会话元数据（RecordingSessionMetadata）
```

- 临时文件以 `_` 前缀标记，完成后去掉前缀
- 文件名格式 `yyyyMMdd_HHmmss[_NN].aac`
- 元数据 JSON 复用 Watch 的 `RecordingSessionMetadata` 结构
- 现有 `audio/iphone/` 目录已被导入功能使用，录音文件与导入文件共存于同一目录（通过文件名前缀 `recording_` vs 时间戳格式区分）

> **注意**：现有 `AudioRecordingService` 生成的文件名是 `recording_yyyy-MM-dd_HH-mm-ss.m4a`，新方案改为 `yyyyMMdd_HHmmss.aac`（与 Watch 一致）。旧服务将被废弃。

### 4. 录音列表目录更名

现有 `iPhoneImportedFilesView`（"iPhone 导入"）将更名为 `iPhoneRecordingsView`（"iPhone 录音"），同时展示：
- iPhone 本机录音文件（新增）
- 导入的音频文件（已有）

列表按时间倒序排列，通过文件名格式区分来源（录音 vs 导入），UI 上用标签或图标区分。

### 5. HomeView 录音 UI 接入

将 HomeView 的麦克风按钮接入真实录音：
- 点击麦克风按钮 → 调用 `iPhoneRecordingViewModel.startRecording()`
- 录音中显示真实的录音卡片：实时时长、真实波形（音量电平驱动）、分段指示
- 点击停止 → `stopRecording()`，最短录音 10 秒（低于则丢弃并提示）
- 录音卡片显示：录音状态指示灯、实时时长、波形、暂停/停止按钮

### 6. 上传集成

录音完成后自动入队上传：
- 复用现有的 Vault 上传通道（iPhone 端需要实现或复用类似 Watch 的 `VaultUploader` 逻辑）
- 分块上传协议（init → chunk → complete）与 Watch 一致
- Wi-Fi Only 模式支持
- 上传状态在录音列表中可见

### 7. 复用 Watch App 的服务

以下服务可直接复用（已在 Watch App 中验证）：
- `ADTSVerificationService`：ADTS 帧解析与文件修复（需要从 Watch target 共享到 iOS target）
- `RecordingSessionMetadata`：会话元数据模型
- `Recording` 模型的文件名解析逻辑（`baseName`, `isSegment`, `segmentIndex`）

## Capabilities

### New Capabilities
- `local/iosapp/app_iphone-recording`: iPhone 录音核心服务 — iPhoneRecordingViewModel，包含录音生命周期、会话分段、ADTS 格式录音、中断处理与自动恢复、启动孤儿文件修复、电量监控
- `local/iosapp/ui_recording-card`: 录音卡片 UI — 实时时长显示、真实波形可视化、暂停/停止控制、分段指示器、最短录音提示
- `local/iosapp/app_recording-upload`: iPhone 录音上传服务 — 录音完成后自动入队、分块上传、Wi-Fi Only 支持、上传状态追踪

### Modified Capabilities
- `local/iosapp/ui_timeline`: HomeView 麦克风按钮接入真实录音，录音卡片替换为真实数据驱动
- `local/iosapp/inf_local-first`: `audio/iphone/` 目录同时存储录音和导入文件，FileSystemService 无需改动（目录已存在）

### Deprecated Capabilities
- `AudioRecordingService`（现有简单录音服务）：被 `iPhoneRecordingViewModel` 完全替代

## Impact

- **新增文件**：
  - `iPhoneRecordingViewModel.swift` — 核心录音 ViewModel（~600 行，对标 Watch RecordingViewModel 的 iOS 适配版）
  - `iPhoneRecordingsView.swift` — 重命名自 `iPhoneImportedFilesView.swift`，扩展为录音+导入混合列表

- **修改文件**：
  - `HomeView.swift` — 麦克风按钮接入 iPhoneRecordingViewModel，录音卡片改为真实数据驱动
  - `HemoryApp.swift` — 初始化 iPhoneRecordingViewModel，触发启动修复
  - `SidebarView.swift` — "iPhone 导入" 更名为 "iPhone 录音"

- **共享到 iOS target**：
  - `ADTSVerificationService.swift` — 从 Watch target 添加到 iOS target membership
  - `RecordingSessionMetadata` 相关模型 — 共享或提取到 Shared framework

- **废弃文件**：
  - `AudioRecordingService.swift` — 标记废弃，由 iPhoneRecordingViewModel 替代

- **无破坏性变更**：
  - 导入功能不受影响（AudioImportProcessor、AudioImportView 保持不变）
  - Watch App 录音流程不受影响
  - 文件目录结构兼容（新录音文件与导入文件共存）

## 建议与注意事项

1. **ADTS vs M4A**：强烈建议 iPhone 也使用 ADTS 格式，虽然 iOS 不像 watchOS 那样容易崩溃，但 ADTS 的流式特性让中断恢复变得简单可靠，且与 Watch 保持一致降低维护成本。

2. **后台录音稳定性**：iOS 的后台音频模式比 watchOS 的 ExtendedRuntimeSession 稳定得多，不需要复杂的运行时续期逻辑。但仍需处理来电、Siri、其他 App 音频等中断场景。

3. **设备优先级**：当 Watch 和 iPhone 同时录音时，需要考虑 `DevicePriorityService` 的协调逻辑。建议初期简单处理：两端独立录音，上传后由 Vault 端去重/合并。后续可通过 WatchConnectivity 协调。

4. **渐进式实现**：建议分两期：
   - **第一期**：核心录音（start/stop/pause）+ 会话分段 + 中断恢复 + 启动修复 + HomeView UI 接入
   - **第二期**：上传集成 + 录音列表合并 + 设备协调

5. **代码共享策略**：`ADTSVerificationService`、`RecordingSessionMetadata`、`Recording` 模型的文件名解析逻辑建议提取到 Shared framework 或通过 Xcode target membership 共享，避免代码重复。
