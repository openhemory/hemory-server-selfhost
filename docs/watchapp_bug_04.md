# Bug #04: 长时间录音（约9小时）后频繁中断

> 状态: **待分析**  
> 优先级: 高  
> 发现日期: 2026-02-02  
> 影响版本: watchos_spec_4.0

---

## 问题描述

当录音持续约 9 小时后，录音开始频繁被中断。系统提示"有其他应用占用麦克风"，但实际上并没有其他应用在使用。

### 关键观察

1. 录音约 9 小时后开始出现问题
2. 中断原因显示为"其他应用占用"（`AVAudioSession.InterruptionReason.default`）
3. **删除历史录音腾出存储空间后，可以继续录音**
4. 怀疑与 200MB 存储配额限制有关

---

## 复现步骤

1. 启动 Watch App，开始录音
2. 持续录音约 9 小时
3. 观察到录音被频繁中断
4. 删除部分历史录音
5. 录音恢复正常

---

## 初步分析

### 存储配额设置

```swift
// StorageManager.swift
let storageQuotaMB: Double = 200  // Watch 端存储配额 200 MB
```

### 9 小时录音的预估大小

- 编码参数：AAC-LC, 48kbps, 16kHz, 单声道
- 每分钟约 360KB（48000 bits/s ÷ 8 × 60s = 360KB）
- 9 小时 = 540 分钟
- 预估大小：540 × 0.36 MB ≈ **194.4 MB**

**结论**：9 小时录音接近 200MB 配额上限！

### 当前配额检查逻辑

```swift
// AudioRecorder.swift - startRecording()
guard !storage.isQuotaExceeded() else {
    throw RecordingError.quotaExceeded
}

// StorageManager.swift
func isQuotaExceeded() -> Bool {
    return usedStorageMB() >= storageQuotaMB  // >= 200MB 时返回 true
}
```

### 问题假设

1. **配额检查时机问题**：只在 `startRecording()` 时检查配额，录音过程中不检查
2. **系统行为**：当 App 存储空间接近或超过限制时，watchOS 可能会：
   - 触发音频会话中断（表现为"其他应用占用"）
   - 限制文件写入能力
3. **错误信息误导**：系统返回的中断原因是 `.default`（另一个音频会话激活），但实际原因可能是存储空间不足

---

## 相关代码

### 配额检查（仅在开始时）

```swift
// RecordingViewModel.swift - startRecording()
if storage.isQuotaExceeded() {
    showStorageFullWarning()
    return
}
```

### 中断处理

```swift
// RecordingViewModel.swift - handleAudioInterruption()
if type == .began && isRecording {
    let reasonValue = userInfo[AVAudioSessionInterruptionReasonKey] as? UInt
    let reason = AudioInterruptionReason(from: reasonValue)
    // reason 可能是 .default，但实际原因是存储空间不足
}
```

### 存储使用计算

```swift
// StorageManager.swift
func usedStorageMB() -> Double {
    // 遍历 recordingsDirectory 计算总大小
    // 包括所有 .m4a 文件
}
```

---

## 可能的根本原因

### 假设 1：watchOS 存储压力触发中断

当 App 存储接近配额时，watchOS 可能主动中断音频会话以防止存储溢出。系统返回的中断原因是通用的 `.default`，而非明确的"存储不足"。

### 假设 2：文件系统写入失败

当存储空间不足时，`AVAudioRecorder` 无法继续写入数据，导致录音失败。系统将此表现为音频会话中断。

### 假设 3：临时文件 + 正式文件双重占用

- 录音中的临时文件：`_yyyyMMdd_HHmmss.m4a`
- 已完成的正式文件：`yyyyMMdd_HHmmss.m4a`
- 如果有多个分段，可能同时存在多个文件

---

## 建议修复方案

### 方案 A：录音中定期检查存储空间

```swift
// 在 progressTimer 中添加存储检查
private func checkStorageDuringRecording() {
    let availableMB = storage.availableQuotaMB()
    if availableMB < 10 {  // 剩余不足 10MB
        print("⚠️ [RecordingVM] Low storage during recording: \(availableMB)MB")
        interruptionType = .lowStorage
        showInterruptionWarning = true
        stopRecording()
    }
}
```

### 方案 B：提前预警

```swift
// 在开始录音时检查是否有足够空间录制预期时长
func hasSpaceForRecording(durationMinutes: Int) -> Bool {
    let estimatedSizeMB = Double(durationMinutes) * 0.36
    return availableQuotaMB() >= estimatedSizeMB
}
```

### 方案 C：增加配额或优化存储

1. 增加配额上限（如 300MB）
2. 自动清理已同步的录音
3. 压缩或优化录音参数

### 方案 D：改进中断原因识别

```swift
// 在中断处理中检查存储状态
if type == .began && isRecording {
    // 先检查是否是存储问题
    if storage.availableQuotaMB() < 5 {
        interruptionType = .lowStorage
    } else {
        // 其他中断原因处理
    }
}
```

---

## 待验证

- [ ] 确认 9 小时录音时的实际存储使用量
- [ ] 确认中断时的 `AVAudioSession.InterruptionReason` 具体值
- [ ] 测试删除录音后是否立即恢复
- [ ] 检查 watchOS 是否有存储相关的系统日志

---

## 相关文件

- `app/Hemory Watch App/Services/StorageManager.swift` - 存储配额管理
- `app/Hemory Watch App/Services/AudioRecorder.swift` - 录音服务
- `app/Hemory Watch App/ViewModels/RecordingViewModel.swift` - 录音控制和中断处理

---

## 参考

- 存储配额：200 MB（`StorageManager.storageQuotaMB`）
- 录音参数：AAC-LC, 48kbps, 16kHz, mono
- 预估码率：约 360 KB/分钟
