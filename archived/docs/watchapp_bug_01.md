# Bug #01: 强制终止导致录音文件损坏无法播放

> 状态: **暂缓** (详见 req_02)  
> 优先级: 中  
> 发现日期: 2026-01-29  
> 影响版本: watchos_spec_4.0  
> 修复方案: E - 启动时 M4A 修复（部分有效）

---

## 最新状态 (2026-01-30)

当前 M4ARepairService 在某些边缘情况下仍无法修复文件。已创建 `docs/watchapp_req_02.md` 描述更可靠的解决方案（如改用 CAF 格式）。

### 已尝试的修复

1. 增加 atom type 有效性验证
2. 支持无 mdat header 的情况
3. 支持无 ftyp 的纯原始音频
4. 创建默认 ftyp atom

### 仍存在的问题

- AAC 帧扫描不准确（使用固定估算帧大小）
- 某些损坏模式无法识别
- 修复后文件仍不可播放

---

## 问题描述

当 watchOS 应用在录音过程中被强制终止（用户滑动关闭或系统杀死进程），保存的录音文件无法播放。

### 错误信息

```
❌ [AuraAudioPlayer] Error playing audio: Error Domain=NSOSStatusErrorDomain Code=1685348671 "(null)"
      AudioFileObject.cpp:105    OpenFromDataSource failed
      AudioFileObject.cpp:80     Open failed
```

### 错误码解析

- **1685348671** = `0x6474793F`
- 含义：M4A 容器结构损坏，音频数据无法解析

---

## 复现步骤

1. 启动 Watch App，开始录音
2. 录音进行中（任意时长）
3. 在表盘上滑动关闭应用（force-kill）
4. 重新打开应用
5. 尝试播放刚才的录音 → **播放失败**

---

## 根本原因

### M4A/AAC 容器格式限制

M4A 文件结构要求：

```
┌─────────────────────────────┐
│  ftyp atom (文件类型)        │
├─────────────────────────────┤
│  mdat atom (音频数据)        │  ← 录音时持续写入
├─────────────────────────────┤
│  moov atom (元数据/索引)     │  ← 必须在 stop() 时写入
└─────────────────────────────┘
```

- `moov` atom 包含音频流的采样率、时长、帧索引等关键元数据
- **只有调用 `AVAudioRecorder.stop()` 时才会写入 `moov` atom**
- 没有 `moov` atom，播放器无法定位和解码音频数据

### 当前代码流程

**正常停止（工作正常）：**
```
用户长按 → stopRecording() → audioRecorder.stop() → finalizeRecording()
                                    ↑
                               写入 moov atom
                               容器结构完整
```

**强制终止（问题场景）：**
```
用户滑动关闭 App → 进程立即被杀死 → 无任何回调
                                    ↓
                         临时文件 _yyyyMMdd_HHmmss.m4a 存在
                         但缺少 moov atom，容器不完整
                                    ↓
                         下次启动 → fixOrphanedRecordings()
                                    ↓
                         只是把损坏的文件移动到正式目录
                         文件仍然无法播放
```

### 为什么 scene phase 无法解决

- `scenePhase` 变为 `.background` 时录音仍在继续（这是预期行为）
- **force-kill 不会触发任何回调**，包括 `.inactive` 或 `willTerminate`
- watchOS 没有提供进程即将被杀死的通知

---

## 相关代码

### 临时文件命名
```swift
// StorageManager.swift
func tempRecordingURL(for fileName: String) -> URL {
    return tempDirectory.appendingPathComponent("_\(fileName)")
}
```

### 孤立文件恢复
```swift
// RecordingViewModel.swift - fixOrphanedRecordings()
// 只是移动文件，无法修复损坏的容器
try self.storage.finalizeRecording(fileName: fileName)
```

### 录音设置
```swift
let settings: [String: Any] = [
    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),  // M4A 格式
    AVSampleRateKey: 16000,
    AVNumberOfChannelsKey: 1,
    AVEncoderBitRateKey: 48000,
    // ...
]
```

---

## 解决方案

### 方案 A：使用 CAF 格式录音（推荐）

**原理**：CAF (Core Audio Format) 是 Apple 的流式音频格式，支持中断恢复。

**优点**：
- 即使中断也能恢复部分音频数据
- Apple 原生格式，兼容性好

**缺点**：
- 文件体积略大（无压缩或使用 ALAC）
- 需要在同步前转换为 M4A（可选）

**实现**：
```swift
let settings: [String: Any] = [
    AVFormatIDKey: Int(kAudioFormatAppleLossless),  // 或 kAudioFormatLinearPCM
    AVSampleRateKey: 16000,
    AVNumberOfChannelsKey: 1,
]
// 文件扩展名改为 .caf
```

### 方案 B：定期分段保存

**原理**：每 N 分钟自动停止并重新开始录音，确保每段都完整。

**优点**：
- 保持 M4A 格式
- 最多丢失最后 N 分钟

**缺点**：
- 分段之间可能有微小间隙
- 增加文件数量

**实现**：
```swift
// 已有 55 分钟切分逻辑，可缩短为 5-10 分钟
private let autoSplitThreshold: TimeInterval = 5 * 60  // 5 分钟
```

### 方案 C：标记损坏文件

**原理**：检测文件是否可播放，标记损坏文件提示用户。

**优点**：
- 实现简单
- 用户知情

**缺点**：
- 数据仍然丢失
- 用户体验不佳

**实现**：
```swift
func isPlayable(url: URL) -> Bool {
    do {
        let player = try AVAudioPlayer(contentsOf: url)
        return player.duration > 0
    } catch {
        return false
    }
}
```

### 方案 D：后台定期 flush（不可行）

`AVAudioRecorder` 不提供手动 flush 方法，无法在不停止的情况下写入 moov atom。

### 方案 E：启动时 M4A 修复（采用）

**原理**：M4A 文件的音频数据（mdat）已写入，只缺少元数据（moov）。由于录音参数固定，可以在启动时重建 moov atom。

**优点**：
- 保持 55 分钟单文件，无间隙
- 可恢复 force-kill 的录音
- 不改变现有录音流程

**缺点**：
- 需要实现 M4A 解析和重建逻辑
- 文件末尾可能有少量数据丢失（最后一个不完整的 AAC 帧）

**修复流程**：

```
App 启动
    ↓
扫描临时目录 _*.m4a 文件
    ↓
检测文件是否可播放（AVAudioPlayer）
    ↓
[可播放] → 正常移动到正式目录
[不可播放] → 执行修复流程
    │
    ├── 1. 解析文件结构
    │       - 定位 ftyp atom（文件类型）
    │       - 定位 mdat atom（音频数据）
    │       - 确认缺少 moov atom
    │
    ├── 2. 扫描 AAC 帧
    │       - 遍历 mdat 数据
    │       - 识别 AAC 帧边界（ADTS sync word 或帧长度）
    │       - 记录每帧大小和位置
    │
    ├── 3. 计算音频参数
    │       - 采样率：16000 Hz（已知固定值）
    │       - 声道数：1（已知固定值）
    │       - 总帧数：扫描得出
    │       - 时长 = 帧数 × 1024 / 16000
    │
    ├── 4. 构建 moov atom
    │       - mvhd：影片头（时长、时间刻度）
    │       - trak：音频轨道
    │       - mdia：媒体信息（采样率、声道）
    │       - stbl：采样表
    │           - stsd：AAC 编码描述
    │           - stts：时间-采样映射（每帧 1024 samples）
    │           - stsz：每帧大小列表
    │           - stco：数据偏移（mdat 位置）
    │
    ├── 5. 写入修复文件
    │       - 复制 ftyp
    │       - 复制 mdat
    │       - 追加新生成的 moov
    │
    └── 6. 验证并替换
            - 尝试用 AVAudioPlayer 打开
            - 成功 → 替换原文件，创建 Recording
            - 失败 → 删除临时文件，记录日志
```

**实现文件**：

```
Services/
├── M4ARepairService.swift      # 修复入口
│   ├── repair(url:) -> URL?    # 主方法
│   ├── isPlayable(url:) -> Bool
│   └── needsRepair(url:) -> Bool
│
├── M4AAtomParser.swift         # 解析 M4A 结构
│   ├── parseAtoms(data:) -> [Atom]
│   ├── findAtom(type:) -> Atom?
│   └── extractMdatData() -> Data?
│
└── M4AMoovBuilder.swift        # 构建 moov atom
    ├── build(params:frameSizes:) -> Data
    ├── buildMvhd() -> Data
    ├── buildTrak() -> Data
    └── buildStbl() -> Data
```

**关键数据结构**：

```swift
struct M4AAtom {
    let type: String      // "ftyp", "mdat", "moov"
    let offset: UInt64    // 文件中的偏移
    let size: UInt64      // atom 总大小
    let dataOffset: UInt64 // 数据开始位置（跳过 header）
}

struct M4ARepairParams {
    let sampleRate: UInt32 = 16000
    let channels: UInt32 = 1
    let bitsPerSample: UInt32 = 16
    let codecProfile: UInt8 = 2  // AAC-LC
    let samplesPerFrame: UInt32 = 1024
}
```

**moov atom 结构**：

```
moov
├── mvhd (24 bytes + variable)
│   ├── version: 0
│   ├── flags: 0
│   ├── creation_time: now
│   ├── modification_time: now
│   ├── timescale: 16000
│   ├── duration: 帧数 × 1024
│   └── next_track_id: 2
│
└── trak
    ├── tkhd (track header)
    │   ├── track_id: 1
    │   ├── duration: 同上
    │   └── volume: 1.0
    │
    └── mdia
        ├── mdhd (media header)
        │   ├── timescale: 16000
        │   └── duration: 帧数 × 1024
        │
        ├── hdlr (handler)
        │   └── handler_type: "soun"
        │
        └── minf
            ├── smhd (sound media header)
            │
            └── stbl (sample table)
                ├── stsd (sample description)
                │   └── mp4a
                │       ├── data_reference_index: 1
                │       ├── channel_count: 1
                │       ├── sample_size: 16
                │       ├── sample_rate: 16000
                │       └── esds (ES Descriptor)
                │           ├── ES_ID: 0
                │           ├── objectTypeId: 0x40 (AAC)
                │           ├── streamType: 0x05 (audio)
                │           └── audioSpecificConfig: 0x1408 (AAC-LC, 16kHz, mono)
                │
                ├── stts (time-to-sample)
                │   └── entries: [{count: 帧数, delta: 1024}]
                │
                ├── stsc (sample-to-chunk)
                │   └── entries: [{first_chunk: 1, samples_per_chunk: 帧数, description_index: 1}]
                │
                ├── stsz (sample sizes)
                │   └── entries: [帧1大小, 帧2大小, ...]
                │
                └── stco (chunk offsets)
                    └── entries: [mdat数据偏移]
```

---

## 采用方案

**方案 E：启动时 M4A 修复**

- 保持 55 分钟单文件，无间隙
- App 启动时自动检测并修复损坏文件
- 录音参数固定，可准确重建 moov atom

---

## 测试要点

修复后需验证：

- [ ] 正常停止录音 → 文件可播放
- [ ] 强制终止 App → 文件可播放（或正确标记为损坏）
- [ ] 55 分钟自动切分 → 所有分段可播放
- [ ] 低电量自动停止 → 文件可播放
- [ ] 同步到 iPhone → 文件可播放

---

## 参考资料

- [Apple: AVAudioRecorder](https://developer.apple.com/documentation/avfaudio/avaudiorecorder)
- [Core Audio Format Specification](https://developer.apple.com/library/archive/documentation/MusicAudio/Reference/CAFSpec/)
- [M4A/MP4 Container Structure](https://developer.apple.com/library/archive/documentation/QuickTime/QTFF/)
