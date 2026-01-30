# Req 02: 强制中断录音文件的可靠恢复

## 需求描述

当 Watch App 在录音过程中被强制终止（用户滑动关闭、系统杀死进程、设备关机等），需要可靠地恢复录音文件。

## 当前问题

现有的 M4ARepairService 在某些边缘情况下仍然无法修复文件：

```
[M4ARepair] Atom '' has size=0, extending to EOF: 12843748 bytes
❌ Cannot repair (no valid mdat), removing: _20260130_114344.m4a

[M4ARepair] needsRepair: found 0 atoms: 
❌ Cannot repair (no valid mdat), removing: _20260130_122141.m4a
```

### 已知的文件损坏情况

| 情况 | 文件结构 | 当前状态 |
|------|----------|----------|
| 1 | ftyp + mdat(size=0) + 数据 | 部分支持 |
| 2 | ftyp + 原始数据（无 mdat header） | 部分支持 |
| 3 | 纯原始音频数据（无任何 atom） | 未验证 |
| 4 | ftyp 不完整 + 数据 | 未支持 |
| 5 | 空文件或极小文件 | 已处理（跳过） |

### 根本原因

1. **AAC 帧扫描不准确**：当前使用固定估算帧大小（~384 bytes），无法准确识别真实的 AAC 帧边界
2. **atom 解析过于严格**：要求 type 必须是有效 ASCII，但损坏文件可能有部分写入的 header
3. **缺少 AAC 帧同步**：M4A 中的 raw AAC 没有 ADTS header，难以定位帧边界

## 建议方案

### 方案 A：改用 CAF 格式录音（推荐）

CAF (Core Audio Format) 是 Apple 的流式音频格式，天然支持中断恢复。

**优点**：
- 即使中断也能恢复部分音频
- Apple 原生格式，兼容性好
- 无需复杂的修复逻辑

**缺点**：
- 文件体积略大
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

每 N 分钟自动停止并重新开始录音，确保每段都完整。

**优点**：
- 保持 M4A 格式
- 最多丢失最后 N 分钟

**缺点**：
- 分段之间可能有微小间隙
- 增加文件数量

**实现**：
```swift
// 缩短自动切分间隔
private let autoSplitThreshold: TimeInterval = 5 * 60  // 5 分钟
```

### 方案 C：改进 M4A 修复算法

1. **使用 FFmpeg/libav 解析**：更可靠的 AAC 帧检测
2. **ADTS 探测**：尝试在原始数据中寻找 ADTS sync word (0xFFF)
3. **参考帧大小**：使用已知的录音参数计算期望帧大小范围
4. **二进制模式匹配**：识别 AAC 帧的特征模式

### 方案 D：混合方案

1. 正常录音使用 M4A（体积小）
2. 检测到强制中断后，下次录音自动切换为 CAF
3. 成功完成录音后切回 M4A

## 相关文件

- `Hemory Watch App/Services/M4ARepairService.swift`
- `Hemory Watch App/ViewModels/RecordingViewModel.swift` (fixOrphanedRecordings)
- `docs/watchapp_bug_01.md`

## 优先级

中 - 影响用户体验，但不阻塞核心功能

## 状态

待实现

## 参考资料

- [Apple CAF Specification](https://developer.apple.com/library/archive/documentation/MusicAudio/Reference/CAFSpec/)
- [ISO 14496-3 AAC](https://www.iso.org/standard/53943.html)
- [ADTS Header Format](https://wiki.multimedia.cx/index.php/ADTS)
