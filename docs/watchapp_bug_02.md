# watchapp_bug_02: 首次录音启动延迟

## 问题描述

用户首次点击录音按钮时，会经历明显的等待时间（约1-3秒），之后才开始录音。后续录音启动则相对较快。

## 错误表现

- 点击录音按钮后无立即响应
- UI 无loading状态反馈
- 用户可能重复点击导致异常
- 影响用户体验

## 根本原因分析

### 1. 音频会话激活开销

```swift
// RecordingViewModel.swift - startRecording()
let audioSession = AVAudioSession.sharedInstance()
try audioSession.setCategory(.playAndRecord, mode: .default, options: [])
try audioSession.setActive(true, options: [])
```

**问题**：
- `setActive(true)` 首次调用时需要系统分配音频硬件资源
- watchOS 音频子系统冷启动耗时较长
- 每次录音都重新设置 category（冗余操作）

### 2. AVAudioRecorder 初始化

```swift
let recorder = try AVAudioRecorder(url: fileURL, settings: settings)
recorder.prepareToRecord()
```

**问题**：
- `AVAudioRecorder` 初始化需要创建编码器实例
- AAC 编码器首次加载需要时间
- `prepareToRecord()` 分配缓冲区、打开文件句柄

### 3. 麦克风权限检查

```swift
// AudioRecorder.swift
let hasPermission = await checkMicrophonePermission()
```

**问题**：
- 权限检查是异步操作
- 首次可能触发系统权限对话框
- 已授权时仍有系统调用开销

### 4. ExtendedRuntimeSession 启动

```swift
extendedRuntimeManager.startSession()
```

**问题**：
- Physical Therapy 类型会话需要系统验证
- 首次启动有额外初始化开销

### 5. fixOrphanedRecordings 竞争

```swift
// init() 中延迟1秒执行
DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
    self?.fixOrphanedRecordings()
}
```

**问题**：
- M4A 修复服务可能与录音启动竞争 I/O 资源
- 如果用户在1秒内点击录音，可能产生冲突

## 时间线分析

```
用户点击录音
    │
    ├─ [50-100ms]  setCategory (如果已设置则跳过)
    │
    ├─ [200-800ms] setActive(true) ← 主要延迟来源
    │
    ├─ [100-300ms] AVAudioRecorder 初始化
    │
    ├─ [50-200ms]  prepareToRecord()
    │
    ├─ [10-50ms]   record()
    │
    ├─ [50-100ms]  ExtendedRuntimeSession 启动
    │
    └─ 录音开始
    
总延迟: 460-1550ms (首次可达 2-3 秒)
```

## 解决方案

### 方案一：预热音频会话（推荐）

在 App 启动或进入录音界面时预先激活音频会话：

```swift
class RecordingViewModel {
    private var isAudioSessionWarmedUp = false
    
    /// 预热音频会话 - 在视图出现时调用
    func warmUpAudioSession() {
        guard !isAudioSessionWarmedUp else { return }
        
        Task.detached(priority: .userInitiated) {
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playAndRecord, mode: .default, options: [])
                try session.setActive(true, options: [])
                
                // 可选：创建一个临时 recorder 预热编码器
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("warmup.m4a")
                let settings: [String: Any] = [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: 16000,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 48000
                ]
                let recorder = try? AVAudioRecorder(url: tempURL, settings: settings)
                recorder?.prepareToRecord()
                recorder?.stop()
                try? FileManager.default.removeItem(at: tempURL)
                
                await MainActor.run {
                    self.isAudioSessionWarmedUp = true
                }
                print("✅ [RecordingVM] Audio session warmed up")
            } catch {
                print("⚠️ [RecordingVM] Warmup failed: \(error)")
            }
        }
    }
}
```

### 方案二：录音按钮状态反馈

添加 "准备中" 状态，提供视觉反馈：

```swift
enum RecordingViewState {
    case ready
    case preparing  // 新增
    case recording
    case paused
}

@Published var recordingState: RecordingViewState = .ready

func startRecording() {
    guard recordingState == .ready else { return }
    
    recordingState = .preparing  // 立即更新 UI
    
    Task {
        do {
            // ... 异步初始化 ...
            await MainActor.run {
                recordingState = .recording
            }
        } catch {
            await MainActor.run {
                recordingState = .ready
            }
        }
    }
}
```

### 方案三：优化初始化流程

```swift
func startRecording() {
    // 1. 立即触发触觉反馈，让用户知道已响应
    WKInterfaceDevice.current().play(.start)
    
    // 2. 避免重复设置 category
    let audioSession = AVAudioSession.sharedInstance()
    if audioSession.category != .playAndRecord {
        try? audioSession.setCategory(.playAndRecord, mode: .default, options: [])
    }
    
    // 3. 只在需要时激活
    if !audioSession.isOtherAudioPlaying {
        try? audioSession.setActive(true, options: [])
    }
    
    // ... 其余逻辑 ...
}
```

### 方案四：后台预创建 Recorder

```swift
private var prewarmedRecorder: AVAudioRecorder?

func warmUpRecorder() {
    Task.detached(priority: .background) {
        let tempURL = self.storage.tempRecordingURL(for: "prewarm.m4a")
        let recorder = try? AVAudioRecorder(url: tempURL, settings: self.recorderSettings)
        recorder?.prepareToRecord()
        
        await MainActor.run {
            self.prewarmedRecorder = recorder
        }
    }
}

func startRecording() {
    if let prewarm = prewarmedRecorder {
        // 使用预热的 recorder 或其编码器状态
        prewarmedRecorder = nil
    }
    // ...
}
```

## 推荐实施方案

采用 **方案一 + 方案二** 组合：

1. **视图出现时预热**：
```swift
struct WatchMainView: View {
    @StateObject var viewModel = RecordingViewModel()
    
    var body: some View {
        // ...
        .onAppear {
            viewModel.warmUpAudioSession()
        }
    }
}
```

2. **添加准备状态**：
```swift
// 录音按钮显示 loading 指示器
if viewModel.recordingState == .preparing {
    ProgressView()
}
```

## 预期效果

| 指标 | 优化前 | 优化后 |
|------|--------|--------|
| 首次录音延迟 | 1-3秒 | <200ms |
| 后续录音延迟 | 200-500ms | <100ms |
| 用户感知 | 无响应感 | 即时反馈 |

## 相关文件

- `Hemory Watch App/ViewModels/RecordingViewModel.swift`
- `Hemory Watch App/Services/AudioRecorder.swift`
- `Hemory Watch App/Views/WatchMainView.swift`
- `Hemory Watch App/Views/BreathingAuraView.swift`

## 状态

- [x] 问题分析完成
- [x] 方案一：预热音频会话
- [x] 方案二：添加准备状态 UI
- [ ] 测试验证

## 实施记录

### 2026-01-29 实施方案一+方案二

**修改文件：**

1. `RecordingViewModel.swift`:
   - 添加 `isAudioSessionWarmedUp` 标志
   - 添加 `warmUpAudioSession()` 方法预热音频会话和编码器
   - 添加 `isPreparing` 状态用于 UI 反馈
   - `startRecording()` 中立即设置 `isPreparing = true`

2. `WatchMainView.swift`:
   - 在 `.onAppear` 中调用 `viewModel.warmUpAudioSession()`

3. `BreathingAuraView.swift`:
   - 录音按钮在 `isPreparing` 时显示 loading 动画
