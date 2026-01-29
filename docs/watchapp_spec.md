# Hemory Watch App 技术规格

> 版本: 4.0 (Breathing Aura)  
> 更新: 2026-01-29  
> 平台: watchOS 10.0+

---

## 1. 概述

### 1.1 产品定位
Apple Watch 端独立录音应用，支持后台录制、自动同步至 iPhone。

### 1.2 核心能力
- 一键录音，"呼吸光环"视觉界面
- 后台录音（WKExtendedRuntimeSession）
- 自动同步至 iPhone（WCSession.transferFile）
- 55 分钟自动切分
- 表盘 Complication + Action Button 快捷启动
- 离线优先，本地存储

---

## 2. 架构

### 2.1 目录结构

```
Hemory Watch App/
├── HemoryWatchApp.swift          # 入口
├── Models/
│   ├── Recording.swift           # 录音模型
│   └── SyncQueue.swift           # 同步队列
├── ViewModels/
│   └── RecordingViewModel.swift  # 录音逻辑
├── Views/
│   ├── WatchMainView.swift       # 导航容器
│   ├── BreathingAuraView.swift   # 录音界面
│   ├── MemoriesListView.swift    # 录音列表
│   ├── AuraPlaybackDetailView.swift  # 播放详情
│   └── AuraSettingsView.swift    # 设置
├── Services/
│   ├── ExtendedRuntimeManager.swift  # 后台会话
│   ├── WatchSessionManager.swift     # 同步管理
│   ├── StorageManager.swift          # 文件存储
│   ├── AudioRecorder.swift           # 录音服务
│   ├── AuraAudioPlayer.swift         # 播放服务
│   └── SyncLogger.swift              # 日志
├── Intents/
│   ├── StartRecordingIntent.swift    # App Intent
│   └── HemoryShortcuts.swift         # 快捷指令
└── Utils/
    └── CRC32.swift               # 校验和
```

### 2.2 依赖关系

```
RecordingViewModel
    ├── RecordingManager    → 录音 CRUD
    ├── WatchSessionManager → 同步
    ├── StorageManager      → 文件
    └── ExtendedRuntimeManager → 后台

WatchSessionManager
    ├── SyncQueueManager
    ├── RecordingManager
    └── StorageManager
```

---

## 3. 数据模型

### 3.1 Recording

| 字段 | 类型 | 说明 |
|------|------|------|
| id | UUID | 唯一标识 |
| fileName | String | 文件名 |
| createdAt | Date | 创建时间 |
| duration | TimeInterval | 时长（秒） |
| sampleRate | Int | 采样率 16000 Hz |
| bitRate | Int | 码率 48000 bps |
| codec | String | 编码 aac-lc |
| channels | Int | 声道 1 |
| fileSize | Int64 | 文件大小 |
| crc32 | UInt32 | 校验值 |
| syncStatus | SyncStatus | 同步状态 |

### 3.2 文件命名

| 类型 | 格式 | 示例 |
|------|------|------|
| 主文件 | yyyyMMdd_HHmmss.m4a | 20260129_143000.m4a |
| 分段 1 | yyyyMMdd_HHmmss_01.m4a | 20260129_143000_01.m4a |
| 分段 2 | yyyyMMdd_HHmmss_02.m4a | 20260129_143000_02.m4a |
| 临时文件 | _yyyyMMdd_HHmmss.m4a | _20260129_143000.m4a |

### 3.3 同步状态

| 状态 | 说明 |
|------|------|
| pending | 等待同步 |
| queued | 已入队 |
| transferring | 传输中 |
| waitingAck | 等待确认 |
| synced | 已完成 |
| failed | 临时失败（可重试） |
| permanentFailure | 永久失败 |

---

## 4. 录音

### 4.1 音频参数

| 参数 | 值 |
|------|------|
| 格式 | M4A (AAC-LC) |
| 采样率 | 16,000 Hz |
| 声道 | 单声道 |
| 码率 | 48 kbps VBR |
| 文件大小 | ~360 KB/分钟 |

### 4.2 录音流程

```
点击 Aura → startRecording()
    ├── 检查存储配额
    ├── 生成文件名
    ├── 创建临时文件
    ├── 配置 AVAudioRecorder
    ├── 激活 AVAudioSession
    ├── 启动 ExtendedRuntimeSession
    └── 开始录音

录音中
    ├── 每秒更新时长
    ├── 每 5 秒检查安全条件
    └── 55 分钟 → 自动切分

长按 2 秒 → stopRecording()
    ├── 停止录音
    ├── 重命名为正式文件
    ├── 计算 CRC32
    ├── 创建 Recording
    ├── 加入同步队列
    └── 停止后台会话
```

### 4.3 自动切分

录音达到 55 分钟时：
1. 保存当前段时长到 `previousSegmentsDuration`
2. 停止当前录音（生成 segment N）
3. 启动新录音（后缀 `_01`, `_02`...）
4. 保持会话状态（`sessionBaseFileName`, `sessionSegmentIndex`）

### 4.4 后台执行

- 使用 `WKExtendedRuntimeSession` + Physical Therapy 类型
- **后台运行**，用户可切换其他应用
- **1 小时限制**，会话到期自动触发切分
- Info.plist 配置：`WKBackgroundModes = [physical-therapy, audio]`

### 4.5 安全监控

| 条件 | 处理 |
|------|------|
| 电量 < 5% | 停止录音，保存文件 |
| 电量 < 15% | 显示警告 |
| 存储 < 10MB | 显示警告 |
| 音频中断 | 停止录音，保存文件 |
| 时长 < 10秒 | 丢弃文件 |

---

## 5. 同步

### 5.1 同步流程

```
录音完成
    ↓
SyncQueueManager.enqueue()
    ↓
WatchSessionManager.processNextInQueue()
    ↓
WCSession.transferFile(file, metadata)
    ↓
iPhone 接收文件
    ↓
iPhone 发送 ACK
    ↓
标记 synced
```

### 5.2 传输元数据

```json
{
  "recordingID": "UUID",
  "fileName": "20260129_143000.m4a",
  "fileSize": 1234567,
  "crc32": 3456789012,
  "createdAt": 1738136400.0,
  "duration": 924.5,
  "sampleRate": 16000,
  "bitRate": 48000,
  "codec": "aac-lc",
  "schemaVersion": 1
}
```

### 5.3 重试策略

| 次数 | 等待时间 |
|------|----------|
| 1 | 1 分钟 |
| 2 | 2 分钟 |
| 3 | 4 分钟 |
| 4 | 8 分钟 |
| 5 | 15 分钟 |
| 超过 5 次 | 永久失败 |

### 5.4 同步条件

| 条件 | 行为 |
|------|------|
| 电量 < 10%（未充电） | 暂停同步 |
| 大文件 > 10MB | 仅充电时同步 |
| iPhone 不可达 | 入队待重试 |

---

## 6. 存储

### 6.1 目录结构

```
Library/Application Support/Hemory/
├── recordings/
│   ├── 20260129_143000.m4a
│   ├── 20260129_143000_01.m4a
│   └── _20260129_150000.m4a  (临时)
├── recordings.json   (录音列表)
├── sync_queue.json   (同步队列)
└── sync_log.json     (日志)
```

### 6.2 配额

| 参数 | 值 |
|------|------|
| 总配额 | 200 MB |
| 大文件阈值 | 10 MB |
| 预估码率 | ~360 KB/分钟 |
| 单次录音上限 | ~55 分钟 ≈ 20 MB |

### 6.3 文件处理

- 排除 iCloud 备份（`isExcludedFromBackup = true`）
- JSON 原子写入（先写 .tmp，再重命名）
- 启动时恢复孤立文件

---

## 7. 界面

### 7.1 导航结构

```
WatchMainView
    ├── BreathingAuraView（录音主界面）
    │   └── 上滑 → MemoriesListView
    └── MemoriesListView（录音列表）
        ├── 下滑 → 返回
        ├── 点击录音 → AuraPlaybackDetailView
        └── 点击设置 → AuraSettingsView
```

### 7.2 录音界面交互

| 状态 | 视觉 |
|------|------|
| 待机 | 暗色月球，底部淡蓝光晕 |
| 录音中 | 蓝色光晕旋转 |
| 长按停止 | 光晕扩展为完整圆环 |

| 手势 | 动作 |
|------|------|
| 点击（待机） | 开始录音 |
| 点击（录音中） | 显示时长和提示 |
| 长按 2 秒 | 停止录音 |
| 上滑 | 显示录音列表 |
| 数字表冠 | 加速光晕旋转 |

### 7.3 播放界面

| 功能 | 说明 |
|------|------|
| 分段导航 | 上一段/下一段按钮 |
| 进度环 | 显示播放进度 |
| 时间显示 | 当前/总时长 + 分段信息 |
| 自动连播 | 播放完自动切下一段 |
| 同步按钮 | 手动触发同步 |
| 删除按钮 | 删除录音 |

### 7.4 设计主题

| 颜色 | 色值 | 用途 |
|------|------|------|
| Deep Blue | #1C1C3C | 背景 |
| Mid Blue | #2D2D4A | 背景渐变 |
| Lavender | #9B8AA5 | 次要文字、控件 |
| Amber | #D4A574 | 主色调、时间 |
| Soft Green | #78B478 | 同步完成、成功 |

---

## 8. 入口

### 8.1 Deep Link

```
himory://record
```
打开应用并自动开始录音。

### 8.2 App Intent

```swift
struct StartRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Recording"
    
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .startRecordingFromIntent, object: nil)
        return .result()
    }
}
```

### 8.3 Complication

启动应用并通过 Deep Link 开始录音。

---

## 9. Watch ↔ iPhone 通信

### 9.1 Watch → iPhone

通过 `transferFile` 的 metadata 携带录音信息。

### 9.2 iPhone → Watch

| 动作 | 说明 |
|------|------|
| syncAck | 同步确认 |
| syncComplete | 同步完成 |
| requestFileList | 请求文件列表 |
| requestFile | 请求特定文件 |
| wakeUp | 唤醒 Watch |
| startRecording | 远程开始录音 |
| stopRecording | 远程停止录音 |

---

## 10. 错误处理

### 10.1 中断类型

| 类型 | 标题 | 可恢复 | 已保存 |
|------|------|--------|--------|
| audioInterrupted | 录音中断 | 是 | 是 |
| lowBattery | 电量不足 | 否 | 是 |
| lowStorage | 存储已满 | 否 | 是 |
| encodeError | 编码错误 | 是 | 是 |
| tooShort | 时长过短 | 否 | 否 |

### 10.2 录音错误

| 错误 | 说明 |
|------|------|
| alreadyRecording | 正在录音中 |
| notRecording | 无活跃录音 |
| permissionDenied | 麦克风权限被拒 |
| quotaExceeded | 存储配额已满 |
| prepareFailed | 准备失败 |
| startFailed | 启动失败 |
| fileNotFound | 文件未找到 |
| checksumFailed | 校验失败 |

---

## 11. 配置

### 11.1 Info.plist

| 键 | 值 |
|-----|------|
| WKApplication | true |
| WKCompanionAppBundleIdentifier | com.hemory.app |
| WKWatchOnly | false |
| WKBackgroundModes | [physical-therapy, audio] |
| NSMicrophoneUsageDescription | Hemory 需要访问麦克风来录制音频 |
| CFBundleURLSchemes | [himory] |

### 11.2 UserDefaults

| 键 | 类型 | 默认 | 说明 |
|-----|------|------|------|
| autoResumeAfterInterruption | Bool | true | 中断后自动恢复 |

---

## 12. 限制

### 12.1 后台录音

- Physical Therapy 类型，1 小时后台限制
- 55 分钟自动切分，避免触及限制

### 12.2 同步

- 需安装 iPhone 伴侣应用
- 大文件仅充电时同步
- 不保证传输顺序

### 12.3 存储

- 200 MB 配额硬编码
- 旧录音不自动删除

---

## 13. 待改进

- [ ] HKWorkoutSession 无限后台录音（需 HealthKit 权限）
- [ ] 自动清理已同步旧录音
- [ ] 语音活动检测（VAD）
- [ ] iCloud 备份（可选）
- [ ] 实时转写预览
