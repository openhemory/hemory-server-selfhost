# Watch App 录音数据同步设计文档 V2

## 版本信息
- 版本: 2.0
- 日期: 2026-01-27
- 状态: 待实施

---

## 1. 设计决策清单

| # | 决策项 | 决策内容 |
|---|--------|----------|
| 1 | 音频容器与编码 | m4a 容器 + AAC-LC（默认），低码率场景可选 HE-AAC |
| 2 | 采样与声道 | 单声道，采样率 16 kHz |
| 3 | 码率与策略 | 目标 48 kbps（范围 32-64 kbps），constrainedVBR |
| 4 | 录制方式 | Watch 端边录边编码 AAC，不走 WAV→转码 |
| 5 | 文件命名 | 以 recordingID(UUID) 命名：`<id>.m4a` |
| 6 | 元数据字段 | recordingID, fileSize, crc32, createdAt, duration, sampleRate, bitRate, codec, schemaVersion |
| 7 | 校验与 ACK | Watch 发送 fileSize+CRC32，iPhone 计算 SHA-256 回 ACK |   # 可能有文件传输不完整。做一下简要的校验，无需太复杂
| 8 | 幂等主键 | recordingID 为唯一主键 |
| 9 | 并发与触发 | 单并发(=1)，事件驱动，基于 WCSession 状态与回调 |
| 10 | 重试与退避 | 指数退避 1m→2m→4m→8m→15m，最多 5 次 |
| 11 | 失败上限处理 | 保留源文件，UI 提示"重试/删除/导出"，不自动删除 |
| 12 | 队列持久化 | JSON 文件 + 原子写（tmp+rename），含 schemaVersion |
| 13 | 低电与充电策略 | 电量 <10% 且未充电暂停；充电且屏幕熄灭时优先同步 |
| 14 | 大文件策略 | >10 MB 进入"充电优先"队列 |
| 15 | 存储路径与配额 | Library/Application Support，NSURLIsExcludedFromBackupKey，Watch 配额 200 MB |
| 16 | iPhone 后台 | BGProcessingTask 处理后续重活，UIBackgroundTask 兜底快速落盘 |
| 17 | 确认通道 | 先 sendMessage，不可达则 transferUserInfo；ACK 幂等可重复 |
| 18 | 手动拉取模式 | 保留作为补漏/恢复手段，与自动推送幂等合流 |
| 19 | 安全属性 | iPhone 端 NSFileProtectionCompleteUntilFirstUserAuthentication |
| 20 | 日志与可观测 | recordingID 关联端到端日志，采集传输时延/失败码/退避层级 |

---

## 2. 系统架构

### 2.1 整体架构图

```
┌─────────────────────────────────────────────────────────────┐
│                      Apple Watch                             │
│                                                              │
│  ┌──────────────┐    ┌──────────────┐    ┌──────────────┐  │
│  │ AudioRecorder │───►│ RecordingV2  │───►│ StorageManager│  │
│  │ (AAC/m4a)    │    │   Model      │    │              │  │
│  └──────────────┘    └──────────────┘    └──────┬───────┘  │
│                                                  │          │
│  ┌──────────────────────────────────────────────▼───────┐  │
│  │                  SyncQueueManager                     │  │
│  │  ┌─────────┐  ┌─────────┐  ┌─────────┐              │  │
│  │  │ Normal  │  │ Charging│  │ Failed  │              │  │
│  │  │ Queue   │  │ Priority│  │ Queue   │              │  │
│  │  └─────────┘  └─────────┘  └─────────┘              │  │
│  │  - JSON 持久化 (原子写入)                            │  │
│  │  - schemaVersion 校验                                │  │
│  │  - 指数退避重试                                      │  │
│  └──────────────────────────────────────────────────────┘  │
│                              │                              │
│  ┌───────────────────────▼──────────────────────────┐  │
│  │              WatchSessionManager                      │  │
│  │  - 单并发传输                                         │  │
│  │  - 事件驱动 (WCSession 回调)                          │  │
│  │  - 电量/充电状态检测                                  │  │
│  │  - CRC32 计算与发送                                   │  │
│  └───────────────────────────┬──────────────────────────┘  │
│                              │                              │
└──────────────────────────────┼──────────────────────────────┘
                               │
                    WCSession.transferFile
                    metadata: {recordingID, fileSize, crc32, ...}
                               │
                               ▼
┌──────────────────────────────────────────────────────────────┐
│                         iPhone                                │
│                                                               │
│  ┌───────────────────────────────────────────────────────┐  │
│  │              WatchConnectivityService                  │  │
│  │  - 接收文件                                            │  │
│  │  - SHA-256 计算                                        │  │
│  │  - 幂等 ACK (sendMessage / transferUserInfo)          │  │
│  └───────────────────────────┬───────────────────────────┘  │
│                              │                               │
│  ┌───────────────────────────▼───────────────────────────┐  │
│  │                  StorageManager                        │  │
│  │  - Library/Application Support/Hemory/iWatch/         │  │
│  │  - NSFileProtectionCompleteUntilFirstUserAuthentication│  │
│  │  - NSURLIsExcludedFromBackupKey                        │  │
│  └───────────────────────────┬───────────────────────────┘  │
│                           │                               │
│  ┌───────────────────────────▼───────────────────────────┐  │
│  │              BackgroundTaskManager                     │  │
│  │  - BGProcessingTask (云上传/整理)                      │  │
│  │  - UIBackgroundTask (快速落盘)                         │  │
│  └───────────────────────────────────────────────────────┘  │
│                                                               │
└───────────────────────────────────────────────────────────────┘
```

### 2.2 数据流

```
录音开始
    │
    ▼
┌─────────────────────────────────────┐
│ AVAudioRecorder (AAC-LC, 16kHz)     接输出 m4a            │
└─────────────────┬───────────────────┘
                  │
                  ▼
┌─────────────────────────────────────┐
│ 录音完成                             │
│ 1. 生成 recordingID (UUID)          │
│ 2. 计算 CRC32                        │
│ 3. 创建 RecordingV2 模型             │
│ 4. 保存到 Library/Application Support│
└─────────────────┬───────────────────┘
                  │
                  ▼
┌─────────────────────────────────────┐
│ SyncQueueManager.enqueue()          │
│ - 幂等检查 (recordingID)            │
│ - 大文件检测 (>10MB → 充电优先)     │
│ - 持久化到 JSON                      │
└─────────────────┬───────────────────┘
                  │
                  ▼
┌─────────────────────────────────────┐
│ 触发条件检查                         │
│ - 电量 >= 10% 或正在充电            │
│ - 未超过并发限制 (=1)               │
│ - 大文件需要充电状态                 │
└─────────────────┬───────────────────┘
                  │
                  ▼
┌─────────────────────────────────────┐
│ WCSession.transferFile()            │
│ metadata: {                         │
│   recordingID, fileSize, crc32,     │
│   createdAt, duration, sampleRate,  │
│   bitRate, codec, schemaVersion     │
│ }                              │
└─────────────────┬───────────────────┘
                  │
                  ▼ (系统后台传输)
                  │
┌─────────────────────────────────────┐
│ iPhone: didReceive file             │
│ 1. 保存到 Library/Application Support│
│ 2. 设置文件保护属性                  │
│ 3. 计算 SHA-256                      │
│ 4. 发送 ACK                          │
└─────────────────┬───────────────────┘
                  │
                  ▼
┌─────────────────────────────────────┐
│ Watch: 收到 ACK                      │
│ 1. 验证 recordingID + fileSize      │
│ 2. 标记 syncStatus = .synced        │
│ 3. 可选：清理源文件                  │
└─────────────────────────────────────┘
```

---

## 3. 数据模型

### 3.1 RecordingV2 模型

```swift
struct RecordingV2: Identifiable, Codable {
    // MARK: - 核心标识
    let id: UUID                    // recordingID - 唯一主键
    let createdAt: Date             // 录音创建时间
    
    // MARK: - 音频属性
    let duration: TimeInterval      // 时长（秒）
    let sampleRate: Int             // 采样率 (16000)
    let bitRate: Int                // 码率 (48000 bps)
    let codec: String               // 编码器 ("aac-lc" | "he-aac")
    let channels: Int               // 声道数 (1)
    
    // MARK: - 文件属性
    let fileSize: Int64             // 文件大小（字节）
    let crc32: UInt32               // CRC32 校验值
    
    // MARK: - 同步状态
    var syncStatus: SyncStatus      // 同步状态
    var lastSyncAttempt: Date?      // 上次同步尝试时间
    var syncRetryCount: Int         // 同步重试次数
    var syncError: String?          // 同步错误信息
    
    // MARK: - Schema
    let schemaVersion: Int          // 元数据版本 (当前: 1)
    
    // MARK: - 计算属性
    var fileName: String { "\(id.uuidString).m4a" }
    var isLargeFile: Bool { fileSize > 10 * 1024 * 1024 }
    var canRetrySync: Bool { syncRetryCount < 5 && syncStatus != .permanentFailure }
}
```

### 3.2 SyncStatus 枚举

```swift
enum SyncStatus: String, Codable {
    case pending            // 等待同步
    case queued             // 已加入队列
    case transferring       // 传输中
    case waitingAck         // 等待确认
    case synced             // 已同步
    case failed             // 临时失败（可重试）
    case permanentFailure   // 永久失败（文件缺失/多次校验失败）
}
```

### 3.3 SyncQueueItem 模型

```swift
struct SyncQueueItem: Codable, Identifiable {
    let id: UUID                    // recordingID
    let file: String            // <recordingID>.m4a
    let fileSize: Int64             // 文件大小
    let crc32: UInt32               // CRC32 校验值
    let createdAt: Date             // 录音创建时间
    let isLargeFile: Bool           // 是否大文件 (>10MB)
    
    var status: SyncItemStatus      // 队列状态
    var retryCount: Int             // 重试次数
    var lastAttemptAt: Date?        // 上次尝试时间
    var errorMessage: String?       // 错误信息
    var errorCode: String?          // 错误码（用于日志）
    
    let addedAt: Date               // 加入队列时间
    let schemaVersion: Int          // Schema 版本
    
    // 退避策略
    static let maxRetries = 5
    static let retryIntervals: [terval] = [60, 120, 240, 480, 900] // 1m, 2m, 4m, 8m, 15m
    
    var nextRetryInterval: TimeInterval {
        let index = min(retryCount, Self.retryIntervals.count - 1)
        return Self.retryIntervals[index]
    }
    
    var shouldRetryNow: Bool {
        guard retryCount < Self.maxRetries else { return false }
        guard let lastAttempt = lastAttemptAt else { return true }
        return Date().timeIntervalSince(lastAttempt) >= nextRetryInterval
    }
}
```

### 3.4 SyncAckResponse 模型

```swift
struct SyncAckResponse: Codable {
    let recordingID: Stg         // UUID 字符串
    let sha256: String              // iPhone 计算的 SHA-256
    let fileSize: Int64             // iPhone 接收的文件大小
    let success: Bool               // 是否成功
    let errorMessage: String?       // 错误信息
}
```

### 3.5 传输元数据 (transferFile.metadata)

```swift
let metadata: [String: Any] = [
    "recordingID": recording.id.uuidString,
    "fileSize": recording.fileSize,
    "crc32": recording.crc32,
    "createdAt": recording.createdAt.timeIntervalSince1970,
    "duration": recording.duration,
    "sampleRate": recording.sampleRate,
    "bitRate": recording.bitRate,
    "codec": recording.codec,
    "schemaVersion": recording.schemaVersion
]
```

---

## 4. 存储设计

### 4.1 Watch 端存储路径

```
Library/
└── Application Support/
    └── Hemory/
        ├── recordings/                    # 录音文件目录
        │   ├── <recordingID-1>.m4a
        │   ├── <recordingID-2>.m4a
        │   └── ...
        ├── recordings.json                # 录音列表 (原子写入)
        ├── sync_queue.json                # 同步队列 (原子写入)
        └── sync_log.json                  # 同步日志 (滚动)
```

### 4.2 iPhone 端存储路径

```
Library/
└── Application Support/
    └── Hemory/
        └── iWatch/                        # Watch 同步文件目录
            ├── <recordingID-1>.m4a
            ├── <recordingID-2>.m4a
            └── ...
```

### 4.3 存储配额

| 端 | 配额 | 说明 |
|----|------|------|
| Watch | 200 MB | 达到上限暂停录音并提示 |
| iPhone | 无硬性限制 | 依赖系统存储管理 |

### 4.4 文件属性

```swift
// Watch 端
try url.setResourceValue(true, forKey: .isExcludedFromBackupKey)

// iPhone 端
try FileManager.default.setAttributes(
    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
    ofItemAtPath: url.path
)
try url.setResourceValue(true, forKey: .isExcludedFroy)
```

---

## 5. 同步流程

### 5.1 状态机

```
                    ┌─────────────────────────────────────────┐
                    │                                         │
                    ▼                                         │
┌─────────┐  enqueue   ┌─────────┐  开始传输  ┌─────────────┐ │
│ pending │──────────►│ queued  │──────────►│ transferring │ │
└─────────┘           └─────────┘           └──────┬───────┘ │
                           ▲                       │         │
                           │                       ▼         │
                           │               ┌─────────────┐   │
                           │               │ waitingAck  │   │
                           │               └──────┬──────┘   │
                           │                      │          │
                           │         ┌────────────┼──────────┤
                           │         │            │          │
                           │    ACK 成功     ACK 失败    传输失败
                           │         │            │          │
                           │         ▼            ▼          │
                           │   ┌─────────┐  ┌─────────┐      │
                           │   │ synced  │  │ failed  │──────┘
                           │   └─────────┘  └────┬────┘  (重试<5次)
                           │                     │
                           │                     │ (重试>=5次)
                           │                     ▼
                           │            ┌───────────────────┐
                           │            │ permanentFailure  │
                           │            │ (UI提示用户处理)   │
                           │            └───────────────────┘
                           │
                           └──── 用户手动重试
```

### 5.2 触发条件

| 条件 | 普通文件 | 大文件 (>10MB) |
|------|----------|---------------| 电量 >= 10% | ✓ 可同步 | ✗ 等待充电 |
| 电量 < 10% 且未充电 | ✗ 暂停 | ✗ 暂停 |
| 正在充电 | ✓ 优先同步 | ✓ 可同步 |
| 充电且屏幕熄灭 | ✓ 最优先 | ✓ 最优先 |

### 5.3 重试策略

```
重试次数    等待时间    累计等待
   0          -           -
   1         1m          1m
   2         2m          3m
   3         4m          7m
   4         8m         15m
   5        15m         30m
  >5     永久失败，等待用户处理
```

### 5.4 永久失败条件

- 重试次数 >= 5
- 源文件不存在
- 多次校验失败（CRC32/SHA256 不匹配）

---

## 6. 录音配置

### 6.1 AVAudioRecorder 设置

```swift
let settings: [String: Any] = [
    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
    AVSampleRateKey: 16000,
    AVNumberOfChannelsKey: 1,
    AVEncoderBitRateKey: 48000,
    AVEncoderBitRateStrategyKey: AVAudioBitRateriableConstrained,
    AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
]
```

### 6.2 文件大小估算

| 时长 | 预估大小 (48kbps) |
|------|-------------------|
| 1 分钟 | ~360 KB |
| 5 分钟 | ~1.8 MB |
| 30 分钟 | ~10.8 MB |
| 60 分钟 | ~21.6 MB |

### 6.3 与旧格式对比

| 属性 | 旧格式 (WAV) | 新格式 (AAC) |
|------|--------------|--------------|
| 容器 | WAV | m4a |
| 编码 | PCM | AAC-LC |
| 采样率 | 8 kHz | 16 kHz |
| 码率 | ~128 kbps | 48 kbps |
| 1分钟大小 | ~960 KB | ~360 KB |
| 压缩比 | 1:1 | ~2.7:1 |

---

## 7. 校验机制

### 7.1 Watch 端 (发送方)

```swift
// CRC32 计算
func calculateCRC32(at url: URL) -> UInt32? {
    guard let data = try? Data(contentsOf: url) else { return n }
    return data.crc32()
}

// 发送时携带
metadata["crc32"] = recording.crc32
metadata["fileSize"] = recording.fileSize
```

### 7.2 iPhone 端 (接收方)

```swift
// SHA-256 计算
func calculateSHA256(at url: URL) -> String? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    let hash = SHA256.hash(data: data)
    return hash.compactMap { String(format: "%02x", $0) }.joined()
}

// ACK 响应
let ack = SyncAckResponse(
    recordingID: metadata.recordingID,
    sha256: calculateSHA256(at: savedURL),
    fileSize: savedFileSize,
    success: true,
    errorMessage: nil
)
```

### 7.3 ACK 发送策略

```swift
// 优先使用 sendMessage
if session.isReachable {
    session.sendMessage(["action": "syncAck", "ack": ackData], ...)
} else {
    // 降级使用 transferUserInfo (保证送达)
    session.transferUserInfo(["action": "syncAck", "ack": ackData])
}
```

---

## 8. 日志设计

### 8.1 日志字段

```swift
struct SyncLogEntry: Codable {
    let timestamp: Date
    let recordingID: String
    let event: String               // "enqueue", "start", "progress", "complete", "fail", "ack"
    let details: [String: String]   // 附加信息
}
```

### 8.2 关键埋点

| 事件 | 字段 |
|------|------|
| enqueue | recordingID, fileSize, isLargeFile |
| start | recordingID, batteryLevel, isCharging |
| progress | recordingID, progress, bytesTransferred |
| complete | recordingID, duration, success |
| fail | recordingID, errorCode, retryCount, nextRetryIn |
| ack | recordingID, sha256Match, fileSizeMatch |

### 8.3 日志滚动

- 最大保留 1000 条
- 超过时删除最旧的 200 条

---

## 9. 文件清单

### 9.1 新增文件

| 文件 | 位置 | 说明 |
|------|------|------|
| `RecordingV2.swift` | Watch App/Models/ | 新录音模型 |
| `SyncQueueV2.swift` | Watch App/Models/ | 新同步队列 |
| `StorageManager.swift` | Watch App/Services/ | 存储管理 |
| `CRC32.swift` | Watch App/Utils/ | CRC32 计算 |
| `SyncLogger.swift` | Watch App/Services/ | 同步日志 |

### 9.2 修改文件

| 文件 | 修改内容 |
|------|----------|
| `RecordingViewModel.swift` | 录音格式改为 AAC，使用新模型 |
| `WatchSessionManager.swift` | 使用新队列，新元数据格式 |
| `WatchConnectivityService.swift` | SHA-256 ACK，BGProcessingTask |

### 9.3 废弃文件

| 文件 | 处理 |
|------|------|
| `Recording.swift` | 保留用于迁移，后续删除 |
| `SyncQueue.swift` | 保留用于迁移，后续删除 |

---

## 10. 迁移计划

### 10.1 数据迁移

1. 检测旧格式录音 (`.wav` 文件)
2. 为每个旧录音生成 `recordingID`
3. 创建 `RecordingV2` 记录
4. 保留原文件，不做格式转换
5. 新录音使用新格式

### 10.2 兼容性

- 旧 `.wav` 文件继续支持同步
- iPhone 端同时支持接收 `.wav` 和 `.m4a`
- 元数据中通过 `schemaVersion` 区分

---

## 11. 实施步骤

### Phase 1: 基础设施
1. 创建 `CRC32.swift` 工具类
2. 创建 `StorageManager.swift`
3. 创建 `SyncLogger.swift`

### Phase 2: 数据模型
4. 创建 `RecordingV2.swift`
5. 创建 `SyncQueueV2.swift`

### Phase 3: 录音服务
6. 修改 `RecordingViewModel.swift` 支持 AAC 录音

### Phase 4: 同步服务
7. 重构 `WatchSessionManager.swift`
8. 修改 `WatchConnectivityService.swift`

### Phase 5: 迁移与测试
9. 实现数据迁移逻辑
10. 端到端测试

---

## 12. 测试清单

### 12.1 录音测试
- [ ] AAC 录音质量验证
- [ ] 文件大小符合预期
- [ ] CRC32 计算正确

### 12.2 同步测试
- [ ] 正常同步流程
- [ ] 大文件充电优先
- [ ] 低电量暂停
- [ ] 重试与退避
- [ ] ACK 校验

### 12.3 边界测试
- [ ] 配额达到上限
- [ ] 网络中断恢复
- [ ] 应用崩溃恢复
- [ ] 永久失败处理

### 12.4 兼容性测试
- [ ] 旧格式文件迁移
- [ ] 混合格式同步




#问题
可能有坑

要求，先写出哪些是苹果协议里要求的，做这个设计的依据。
区分清楚 iwatch 约束的边界。
