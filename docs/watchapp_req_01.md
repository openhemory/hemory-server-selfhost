# Req 01: 麦克风中断后自动恢复录音

## 需求描述

当录音因麦克风被占用（如 Siri 激活、电话等）而中断后：
1. 显示中断警告界面
2. 后台自动监听麦克风可用状态
3. 一旦麦克风持续空闲 5 秒，自动关闭警告并恢复录音（无需用户手动点击）
4. 恢复的录音作为原录音的子录音（segment）继续
5. 提供设置项控制此行为，默认开启

## 中断类型分析

### Apple 官方 AVAudioSession.InterruptionReason（iOS 26/watchOS 13）

根据 Apple 官方文档，`AVAudioSession.InterruptionReason` 只有以下几个值：

| rawValue | Case | 说明 | 平台 |
|----------|------|------|------|
| 0 | `default` | 系统激活另一个音频会话（**Siri、电话、闹钟、音乐等都是这个**） | iOS/watchOS |
| 1 | `builtInMicMuted` | 内置麦克风被静音（如 iPad Smart Folio 盖上） | iOS/watchOS |
| 2 | `routeDisconnected` | 音频路由断开 | iOS 17+/watchOS 10+ |
| 3 | `sceneWasBackgrounded` | 场景进入后台 | visionOS only |
| - | `appWasSuspended` | App 被挂起（已废弃，用 `wasSuspendedKey` 代替） | - |

**重要发现**：Apple 不区分 Siri、电话、闹钟等具体原因，它们都返回 `default` (0)！

### 中断原因与恢复策略

| 原因 | rawValue | 可自动恢复 | 说明 |
|------|----------|-----------|------|
| `default` | 0 | ✅ | Siri/电话/闹钟/其他App音频，结束后通常可恢复 |
| `unknown` | nil | ✅ | 未提供原因，尝试恢复 |
| `builtInMicMuted` | 1 | ❌ | 需要用户物理操作（打开盖子） |
| `routeDisconnected` | 2 | ❌ | 音频设备断开，无法录音 |
| `sceneWasBackgrounded` | 3 | ❌ | visionOS 专用 |
| `appWasSuspended` | - | ❌ | App 被挂起，难以恢复 |

### 其他中断类型（非音频中断）

| 类型 | 可自动恢复 | 说明 |
|------|-----------|------|
| `lowBattery` | ❌ | 电量过低，保护设备 |
| `lowStorage` | ❌ | 存储空间满，无法录音 |
| `encodeError` | ❌ | 编码错误，可能反复失败 |
| `tooShort` | ❌ | 录音太短，不需要恢复 |
| `forceKilled` | ❌ | App 被强制关闭 |
| `systemTerminated` | ❌ | 系统终止 |
| `devicePoweredOff` | ❌ | 设备关机 |

## 技术限制分析 (2026-01-30)

### 错误码 560557684 = `AVAudioSessionErrorCodeCannotInterruptOthers`

根据 Apple 官方文档和开发者论坛的研究，watchOS 存在以下限制：

### 1. 音频会话优先级

- watchOS 音频会话是**非混合的（non-mixable）**
- 当 Siri 或系统服务占用音频时，App 无法强制抢占
- 即使 Siri 结束，系统可能还没有完全释放音频会话

### 2. 中断通知的不可靠性

Apple 明确表示：
- **不保证会收到 "interruption ended" 通知**
- 即使收到，`shouldResume` 选项也可能为 false
- 在后台时，即使 `shouldResume` 为 true，激活也可能失败

### 3. 后台音频会话限制

- 从后台激活音频会话时，如果前台有其他 App 使用音频，会失败
- watchOS 不允许后台 App 中断前台 App 的音频
- 错误码 560557684 正是这个限制的体现

### 4. 可恢复性矩阵

| 场景 | 能否自动恢复 |
|------|-------------|
| App 在前台，中断结束 | ✅ 可以 |
| App 在后台，中断结束，无其他音频 | ⚠️ 可能 |
| App 在后台，中断结束，有其他音频 | ❌ 不行 |
| App 被挂起后恢复 | ❌ 需要用户交互 |

### 结论

**无法 100% 可靠实现自动恢复**，这是 watchOS 的系统级限制，不是代码问题。

## 当前实现（尽力而为 + 通知回退）

### 1. 新增设置项

在 `AuraSettingsView` 中添加 "Auto Resume on Mic Available" 开关：
- Key: `autoResumeOnMicAvailable`
- 默认值: `true`
- 说明: "Auto-resume when mic becomes available"

### 2. 麦克风可用性监听

- 使用 Timer 每秒检查麦克风状态
- 检查 `isOtherAudioPlaying` 和 `secondaryAudioShouldBeSilencedHint`
- 需要持续空闲 5 秒才认为可用（避免抢占）
- 保持 ExtendedRuntimeSession 运行以支持后台 Timer

### 3. 重试机制

- `startRecording` 失败时（错误码 560557684）自动重试
- 最多重试 3 次，每次间隔 1 秒
- 超过重试次数后发送本地通知

### 4. 本地通知回退

当自动恢复失败时，发送本地通知让用户手动恢复：

```
┌─────────────────────────────────────┐
│  Recording Interrupted              │
│  Tap to resume recording            │
│                          [Resume]   │
└─────────────────────────────────────┘
```

- 用户点击通知 → App 被带到前台
- App 在前台时 → 音频会话激活成功率大大提高
- 自动开始新录音（作为子录音）

### 5. 子录音恢复

- 中断时调用 `stopRecordingForInterruption()` 保留会话状态
- 恢复时 `sessionBaseFileName` 不变，`sessionSegmentIndex` 递增
- 恢复的录音文件名格式：`{baseName}_001.m4a`, `{baseName}_002.m4a`

### 6. 后台运行支持

- `startMicAvailabilityCheck()` 中启动 ExtendedRuntimeSession
- `stopMicAvailabilityCheck()` 中，如果不在录音则停止 session

## 修改文件

1. `Hemory Watch App/HemoryWatchApp.swift`
   - 添加 `UserNotifications` import
   - 添加 `NotificationDelegate` 类处理通知响应
   - 添加 `NotificationHelper` 结构体管理通知
   - 在 `onAppear` 中请求通知权限和配置 categories
   - 在 `scenePhase` 变为 `.active` 时检查是否需要恢复录音

2. `Hemory Watch App/ViewModels/RecordingViewModel.swift`
   - 添加 `autoResumeOnMicAvailable` 设置
   - 添加 `micCheckTimer`、`micIdleStartTime`、`wasInterrupted`
   - 添加 `stopRecordingForInterruption()` 保留会话状态
   - 修改 `canAutoResume` 逻辑，仅特定中断类型返回 true
   - 添加麦克风可用性监听逻辑
   - 添加 `startRecording` 重试机制
   - 重试失败后调用 `NotificationHelper.sendResumeNotification()`
   - 在检查期间保持 ExtendedRuntimeSession 运行

3. `Hemory Watch App/Views/AuraSettingsView.swift`
   - 添加 "Auto Resume on Mic" 开关

## 用户体验流程

### 最佳情况（App 在前台，自动恢复成功）
1. 用户正在录音 `recording_20260130_1200.m4a`
2. Siri 被激活，麦克风被占用
3. 录音自动保存，显示中断警告
4. 用户完成 Siri 交互
5. 麦克风持续空闲 5 秒后
6. 自动关闭警告，开始子录音 `recording_20260130_1200_001.m4a` ✅

### 次佳情况（自动恢复失败，通知回退）
1-4 同上
5. 自动恢复尝试 3 次均失败
6. 发送本地通知 "Recording Interrupted - Tap to resume"
7. 用户点击通知 → App 到前台
8. 自动开始子录音 `recording_20260130_1200_001.m4a` ✅

### 最差情况（用户忽略通知）
1-6 同上
7. 用户忽略或关闭通知
8. 用户需要手动打开 App 并点击恢复 ⚠️

## 状态

已实现（包含通知回退机制 + 子录音恢复）

## 参考资料

- [Handling audio interruptions | Apple Developer Documentation](https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions)
- [AVAudioSession.ErrorCode.cannotInterruptOthers](https://developer.apple.com/documentation/coreaudiotypes/avaudiosession/errorcode/cannotinterruptothers)
- [Apple Developer Forums - AVAudioSession](https://developer.apple.com/forums/tags/avaudiosession)
