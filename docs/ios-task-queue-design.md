# iOS 本地任务队列设计文档

## 1. 概述

### 1.1 背景
Hemory iOS 端需要处理多种长时间运行的后台任务，包括：
- 音频传输（从 Watch/蓝牙设备）
- 音频格式转换
- 音频分段
- iOS 26 本地语音转写
- 云服务上传/下载
- 大模型请求

这些任务需要串行执行以避免并行消耗资源，同时需要支持持久化、自动重试和进度追踪。

### 1.2 设计目标
- **极简**: 单文件实现，易于理解和维护
- **可扩展**: 新增任务类型只需添加少量代码
- **可靠**: 支持持久化和自动重试
- **资源友好**: 串行执行，避免资源竞争
- **合规**: 符合 Apple 后台任务政策，确保审核通过

## 2. iOS 后台任务限制与合规策略

### 2.1 Apple 后台任务政策

iOS 严格限制后台执行，以保护用户电池和隐私。违规使用会导致：
- App 审核被拒
- App 被下架
- 系统强制终止 App

**Apple 允许的后台模式**（需在 Info.plist 声明）：

| 模式 | UIBackgroundModes | 用途 | 审核要求 |
|------|-------------------|------|----------|
| Audio | `audio` | 音频播放/录制 | 必须有真实音频功能 |
| Bluetooth | `bluetooth-central` | 蓝牙设备通信 | 必须与外设交互 |
| Background Fetch | `fetch` | 定期获取内容 | 不能滥用 |
| Background Processing | `processing` | CPU 密集型任务 | 仅在充电+WiFi时执行 |
| Remote Notifications | `remote-notification` | 静默推送 | 必须更新内容 |

### 2.2 Hemory 合规策略

```
┌─────────────────────────────────────────────────────────────────┐
│                      任务执行策略                                │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  ┌──────────────┐    ┌──────────────┐    ┌──────────────┐      │
│  │   前台优先    │ →  │  后台延续    │ →  │  后台调度    │      │
│  │  (最高优先)   │    │ (30秒窗口)   │    │ (系统决定)   │      │
│  └──────────────┘    └──────────────┘    └──────────────┘      │
│                                                                  │
│  用户在使用 App     App 进入后台        App 被挂起后            │
│  立即执行任务       完成当前任务        等待系统唤醒            │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
```

### 2.3 各任务类型的合规执行方式

| 任务类型 | 执行策略 | 后台模式 | 说明 |
|---------|---------|---------|------|
| 音频传输 | 前台 + Bluetooth | `bluetooth-central` | Watch/蓝牙设备传输 |
| 音频转换 | 前台优先 | - | 快速任务，前台完成 |
| 音频分段 | 前台优先 | - | 快速任务，前台完成 |
| 语音转写 | 前台 + BGProcessingTask | `processing` | CPU 密集，需充电时执行 |
| 云上传 | Background URLSession | - | 系统托管，自动续传 |
| 云下载 | Background URLSession | - | 系统托管，自动续传 |
| LLM 请求 | Background URLSession | - | 网络请求，系统托管 |

### 2.4 Info.plist 配置

```xml
<key>UIBackgroundModes</key>
<array>
    <string>audio</string>
    <string>bluetooth-central</string>
    <string>processing</string>
    <string>fetch</string>
</array>

<key>BGTaskSchedulerPermittedIdentifiers</key>
<array>
    <string>com.hemory.speechRecognition</string>
    <string>com.hemory.dataSync</string>
</array>
```

### 2.5 审核说明文案（提交审核时使用）

```
Background Modes Justification:

1. Audio (audio): Hemory records voice memos and plays back audio
   recordings. Users need continuous recording without interruption.

2. Bluetooth (bluetooth-central): Hemory connects to external
   recording devices (e.g., wireless microphones) for high-quality
   audio capture.

3. Background Processing (processing): Hemory performs on-device
   speech recognition using iOS Speech framework. This CPU-intensive
   task runs only when device is charging and connected to WiFi,
   respecting user's battery and data.

4. Background Fetch (fetch): Hemory syncs transcription results
   from cloud when new data is available.
```

## 3. 架构设计

### 3.1 整体架构

```
┌─────────────────────────────────────────────────────────────┐
│                    TaskQueueService (Actor)                  │
│  ┌───────────────────────────────────────────────────────┐  │
│  │              Serial Queue (FIFO + Priority)            │  │
│  │  ┌──────┐  ┌──────┐  ┌──────┐  ┌──────┐              │  │
│  │  │Task 1│→ │Task 2│→ │Task 3│→ │Task 4│→ ...         │  │
│  │  │ high │  │normal│  │normal│  │ low  │              │  │
│  │  └──────┘  └──────┘  └──────┘  └──────┘              │  │
│  └───────────────────────────────────────────────────────┘  │
│                            ↓                                 │
│  ┌───────────────────────────────────────────────────────┐  │
│  │                  TaskExecutor (当前执行)                │  │
│  │  Running: SpeechRecognitionTask | Progress: 45%       │  │
│  └───────────────────────────────────────────────────────┘  │
│                            ↓                                 │
│  ┌───────────────────────────────────────────────────────┐  │
│  │                 AsyncStream<TaskQueueEvent>            │  │
│  │  → taskAdded → taskStarted → taskProgress → completed  │  │
│  └───────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────┘
                            ↓
┌─────────────────────────────────────────────────────────────┐
│                    Persistence (JSON File)                   │
│              Documents/Hemory/task_queue.json                │
└─────────────────────────────────────────────────────────────┘
```

### 3.2 核心组件

| 组件 | 职责 |
|------|------|
| `TaskQueueService` | Actor 单例，管理队列、调度任务、持久化 |
| `QueueableTask` | 任务协议，定义任务的通用接口 |
| `AnyQueueableTask` | 类型擦除包装器，支持异构任务存储 |
| `BaseTaskData` | 基础任务数据，减少重复代码 |
| `TaskQueueEvent` | 事件枚举，用于状态通知 |

## 4. 数据模型

### 4.1 任务类型

```swift
enum TaskType: String, Codable, Sendable {
    case audioTransfer          // 音频传输
    case audioConversion        // 音频格式转换
    case audioSegmentation      // 音频分段
    case speechRecognition      // 本地语音转写
    case cloudUpload            // 云上传
    case cloudDownload          // 云下载
    case llmRequest             // 大模型请求
}
```

### 4.2 任务状态

```swift
enum TaskStatus: String, Codable, Sendable {
    case pending      // 等待执行
    case running      // 正在执行
    case completed    // 已完成
    case failed       // 失败（超过重试次数）
    case cancelled    // 已取消
}
```

### 4.3 任务优先级

```swift
enum TaskPriority: Int, Codable, Comparable, Sendable {
    case low = 0      // 后台同步等
    case normal = 1   // 默认
    case high = 2     // 用户主动触发
}
```

### 4.4 任务协议

```swift
protocol QueueableTask: Identifiable, Codable, Sendable {
    var id: UUID { get }
    var type: TaskType { get }
    var priority: TaskPriority { get }
    var status: TaskStatus { get set }
    var progress: Double { get set }
    var retryCount: Int { get set }
    var maxRetries: Int { get }
    var createdAt: Date { get }
    var errorMessage: String? { get set }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws
}
```

## 5. 任务类型详解

### 5.1 AudioTransferTask
**用途**: 从 Watch 或蓝牙设备传输音频文件到本地

```swift
struct AudioTransferTask: QueueableTask {
    let sourceURL: URL        // 源文件路径
    let destinationURL: URL   // 目标路径
}
```

### 5.2 AudioConversionTask
**用途**: 音频格式转换（如 Opus → WAV）

```swift
struct AudioConversionTask: QueueableTask {
    let inputURL: URL
    let outputURL: URL
    let outputFormat: String  // wav, m4a, mp3
}
```

**集成点**: `OpusProcessorWrapper`, `AVAssetExportSession`

### 5.3 AudioSegmentationTask
**用途**: 将长音频分割为多个片段

```swift
struct AudioSegmentationTask: QueueableTask {
    let inputURL: URL
    let outputDirectory: URL
    let segmentDuration: TimeInterval  // 默认 30 秒
}
```

**集成点**: `AVAssetReader`

### 5.4 SpeechRecognitionTask
**用途**: 使用 iOS 26 本地语音识别能力转写音频

```swift
struct SpeechRecognitionTask: QueueableTask {
    let audioURL: URL
    let locale: String         // 如 "zh-CN"
    let conversationId: String
}
```

**集成点**: `LocalSpeechService`, iOS Speech Framework

### 5.5 CloudUploadTask
**用途**: 上传文件到云服务（Azure Blob）

```swift
struct CloudUploadTask: QueueableTask {
    let fileURL: URL
    let uploadURL: URL
    let contentType: String
}
```

**集成点**: `NetworkUploadService`

### 5.6 CloudDownloadTask
**用途**: 从云服务下载数据

```swift
struct CloudDownloadTask: QueueableTask {
    let downloadURL: URL
    let destinationURL: URL
}
```

### 5.7 LLMRequestTask
**用途**: 发送请求到大模型并等待完整响应

```swift
struct LLMRequestTask: QueueableTask {
    let conversationId: String
    let prompt: String
    let context: String?
}
```

**集成点**: `AgentService`

## 6. 队列服务 API

### 6.1 添加任务

```swift
// 单个任务
await TaskQueueService.shared.enqueue(task)

// 任务链（按顺序执行）
await TaskQueueService.shared.enqueueChain([task1, task2, task3])
```

### 6.2 取消任务

```swift
await TaskQueueService.shared.cancel(taskId: uuid)
await TaskQueueService.shared.cancelAll()
```

### 6.3 队列控制

```swift
await TaskQueueService.shared.pause()
await TaskQueueService.shared.resume()
```

### 6.4 状态查询

```swift
let (pending, current) = await TaskQueueService.shared.getQueueStatus()
let allTasks = await TaskQueueService.shared.getAllTasks()
```

### 6.5 事件监听

```swift
for await event in await TaskQueueService.shared.events {
    switch event {
    case .taskAdded(let id):
        print("任务已添加: \(id)")
    case .taskStarted(let id):
        print("任务开始: \(id)")
    case .taskProgress(let id, let progress):
        print("任务进度: \(id) - \(progress * 100)%")
    case .taskCompleted(let id):
        print("任务完成: \(id)")
    case .taskFailed(let id, let error):
        print("任务失败: \(id) - \(error)")
    case .queueEmpty:
        print("队列已空")
    }
}
```

## 7. 使用示例

### 7.1 录音后处理流程

```swift
func processRecording(audioURL: URL, conversationId: String) async {
    let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let hemoryDir = documentsURL.appendingPathComponent("Hemory/\(conversationId)")

    // 1. 转换为 WAV
    let wavURL = hemoryDir.appendingPathComponent("audio.wav")
    let conversionTask = AudioConversionTask(
        inputURL: audioURL,
        outputURL: wavURL,
        outputFormat: "wav"
    )

    // 2. 本地转写
    let recognitionTask = SpeechRecognitionTask(
        audioURL: wavURL,
        locale: "zh-CN",
        conversationId: conversationId,
        priority: .high
    )

    // 3. 上传云服务
    let uploadTask = CloudUploadTask(
        fileURL: wavURL,
        uploadURL: uploadURL,
        contentType: "audio/wav"
    )

    // 按顺序执行
    await TaskQueueService.shared.enqueueChain([
        conversionTask,
        recognitionTask,
        uploadTask
    ])
}
```

### 7.2 Watch 音频同步

```swift
func handleWatchRecording(tempURL: URL) async {
    let destURL = getDestinationURL()

    let transferTask = AudioTransferTask(
        sourceURL: tempURL,
        destinationURL: destURL,
        priority: .high
    )

    await TaskQueueService.shared.enqueue(transferTask)
}
```

## 8. 持久化机制

### 8.1 存储位置
```
Documents/Hemory/task_queue.json
```

### 8.2 持久化时机
- 任务入队时
- 任务状态变更时
- 任务完成/失败时

### 8.3 恢复逻辑
- App 启动时自动加载队列
- `running` 状态的任务重置为 `pending`
- 自动继续处理未完成的任务

## 9. 错误处理

### 9.1 重试机制
- 默认最大重试次数: 3
- 失败后自动重试
- 超过重试次数标记为 `failed`

### 9.2 错误类型

```swift
enum TaskError: Error {
    case decodingFailed       // 任务解码失败
    case cancelled            // 任务被取消
    case fileNotFound(String) // 文件未找到
    case networkError(String) // 网络错误
    case recognitionFailed(String) // 识别失败
    case timeout              // 超时
}
```

## 10. 扩展指南

### 10.1 添加新任务类型

1. 在 `TaskType` 添加新的 case
2. 创建新的 Task struct 实现 `QueueableTask`
3. 在 `AnyQueueableTask.resolveTask()` 添加解码逻辑

```swift
// 1. 添加类型
enum TaskType {
    // ...
    case newTaskType
}

// 2. 实现任务
struct NewTask: QueueableTask {
    var base: BaseTaskData
    // 自定义属性...

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        // 实现逻辑
    }
}

// 3. 添加解码
private func resolveTask() throws -> any QueueableTask {
    switch type {
    // ...
    case .newTaskType:
        guard let task = decode(as: NewTask.self) else { throw TaskError.decodingFailed }
        return task
    }
}
```

## 11. 文件位置

```
app/Hemory/Data/Services/TaskQueue/TaskQueue.swift
```

## 12. 依赖关系

| 任务类型 | 依赖服务 |
|---------|---------|
| AudioConversionTask | OpusProcessorWrapper |
| SpeechRecognitionTask | LocalSpeechService |
| CloudUploadTask | NetworkUploadService |
| LLMRequestTask | AgentService |

## 13. 后台任务实现代码

### 13.1 BackgroundTaskManager

```swift
import BackgroundTasks
import UIKit

/// 后台任务管理器 - 符合 Apple 审核要求
final class BackgroundTaskManager {
    static let shared = BackgroundTaskManager()

    // BGTask 标识符（需在 Info.plist 中注册）
    static let speechRecognitionTaskId = "com.hemory.speechRecognition"
    static let dataSyncTaskId = "com.hemory.dataSync"

    private init() {}

    // MARK: - 注册后台任务（在 AppDelegate 中调用）

    func registerBackgroundTasks() {
        // 注册 CPU 密集型任务（语音转写）
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.speechRecognitionTaskId,
            using: nil
        ) { task in
            self.handleSpeechRecognitionTask(task as! BGProcessingTask)
        }

        // 注册数据同步任务
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.dataSyncTaskId,
            using: nil
        ) { task in
            self.handleDataSyncTask(task as! BGAppRefreshTask)
        }
    }

    // MARK: - 调度后台任务

    /// 调度语音转写任务（仅在充电+WiFi时执行）
    func scheduleSpeechRecognitionTask() {
        let request = BGProcessingTaskRequest(identifier: Self.speechRecognitionTaskId)
        request.requiresNetworkConnectivity = false  // 本地处理
        request.requiresExternalPower = true         // 需要充电（省电）

        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            print("[BGTask] 调度语音转写任务失败: \(error)")
        }
    }

    /// 调度数据同步任务
    func scheduleDataSyncTask() {
        let request = BGAppRefreshTaskRequest(identifier: Self.dataSyncTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60) // 最早15分钟后

        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            print("[BGTask] 调度数据同步任务失败: \(error)")
        }
    }

    // MARK: - 处理后台任务

    private func handleSpeechRecognitionTask(_ task: BGProcessingTask) {
        // 设置过期处理
        task.expirationHandler = {
            Task { await TaskQueueService.shared.pause() }
        }

        Task {
            // 只处理语音转写任务
            let tasks = await TaskQueueService.shared.getAllTasks()
            let speechTasks = tasks.filter { $0.type == .speechRecognition && $0.status == .pending }

            if speechTasks.isEmpty {
                task.setTaskCompleted(success: true)
                return
            }

            // 处理任务
            await TaskQueueService.shared.resume()

            // 监听完成
            for await event in await TaskQueueService.shared.events {
                if case .queueEmpty = event {
                    task.setTaskCompleted(success: true)
                    return
                }
            }
        }
    }

    private func handleDataSyncTask(_ task: BGAppRefreshTask) {
        task.expirationHandler = {
            task.setTaskCompleted(success: false)
        }

        Task {
            // 处理云同步任务
            let tasks = await TaskQueueService.shared.getAllTasks()
            let syncTasks = tasks.filter {
                ($0.type == .cloudUpload || $0.type == .cloudDownload) && $0.status == .pending
            }

            if syncTasks.isEmpty {
                task.setTaskCompleted(success: true)
                scheduleDataSyncTask() // 重新调度
                return
            }

            await TaskQueueService.shared.resume()
            task.setTaskCompleted(success: true)
            scheduleDataSyncTask()
        }
    }
}
```

### 13.2 Background URLSession（网络任务）

```swift
import Foundation

/// 后台网络会话管理器 - 系统托管上传/下载
final class BackgroundURLSessionManager: NSObject {
    static let shared = BackgroundURLSessionManager()

    private lazy var backgroundSession: URLSession = {
        let config = URLSessionConfiguration.background(
            withIdentifier: "com.hemory.backgroundTransfer"
        )
        config.isDiscretionary = true           // 系统决定最佳时机
        config.sessionSendsLaunchEvents = true  // 完成后唤醒 App
        config.allowsCellularAccess = false     // 仅 WiFi（省流量）
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private var completionHandlers: [String: () -> Void] = [:]
    private var uploadProgressHandlers: [String: (Double) -> Void] = [:]

    // MARK: - 上传文件（后台继续）

    func uploadFile(
        fileURL: URL,
        to uploadURL: URL,
        taskId: String,
        onProgress: @escaping (Double) -> Void
    ) {
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "PUT"
        request.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        request.setValue("BlockBlob", forHTTPHeaderField: "x-ms-blob-type")

        let task = backgroundSession.uploadTask(with: request, fromFile: fileURL)
        task.taskDescription = taskId
        uploadProgressHandlers[taskId] = onProgress
        task.resume()
    }

    // MARK: - 下载文件（后台继续）

    func downloadFile(
        from url: URL,
        taskId: String,
        completion: @escaping (URL?, Error?) -> Void
    ) {
        let task = backgroundSession.downloadTask(with: url)
        task.taskDescription = taskId
        task.resume()
    }

    // MARK: - App 被唤醒时调用

    func handleEventsForBackgroundURLSession(
        identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        completionHandlers[identifier] = completionHandler
    }
}

extension BackgroundURLSessionManager: URLSessionDelegate, URLSessionTaskDelegate, URLSessionDownloadDelegate {

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard let taskId = task.taskDescription else { return }
        let progress = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        uploadProgressHandlers[taskId]?(progress)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // 移动下载的文件到目标位置
        guard let taskId = downloadTask.taskDescription else { return }
        // 通知 TaskQueueService 完成
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.completionHandlers.values.forEach { $0() }
            self.completionHandlers.removeAll()
        }
    }
}
```

### 13.3 App 生命周期集成

```swift
// AppDelegate.swift

import UIKit
import BackgroundTasks

@main
class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // 注册后台任务
        BackgroundTaskManager.shared.registerBackgroundTasks()
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        // 检查是否有待处理的任务，调度后台执行
        Task {
            let tasks = await TaskQueueService.shared.getAllTasks()

            // 有语音转写任务 → 调度 BGProcessingTask
            if tasks.contains(where: { $0.type == .speechRecognition && $0.status == .pending }) {
                BackgroundTaskManager.shared.scheduleSpeechRecognitionTask()
            }

            // 有同步任务 → 调度 BGAppRefreshTask
            if tasks.contains(where: { ($0.type == .cloudUpload || $0.type == .cloudDownload) && $0.status == .pending }) {
                BackgroundTaskManager.shared.scheduleDataSyncTask()
            }
        }
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        BackgroundURLSessionManager.shared.handleEventsForBackgroundURLSession(
            identifier: identifier,
            completionHandler: completionHandler
        )
    }
}
```

### 13.4 前台任务延续（30秒窗口）

```swift
// 在 TaskQueueService 中添加

extension TaskQueueService {

    /// 请求后台执行时间（App 进入后台时调用）
    func beginBackgroundTask() -> UIBackgroundTaskIdentifier {
        return UIApplication.shared.beginBackgroundTask { [weak self] in
            // 时间即将耗尽，保存状态
            Task { await self?.pause() }
        }
    }

    /// 结束后台任务
    func endBackgroundTask(_ taskId: UIBackgroundTaskIdentifier) {
        UIApplication.shared.endBackgroundTask(taskId)
    }
}

// 使用示例（在 ViewModel 或 Coordinator 中）
class RecordingCoordinator {
    private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid

    func handleAppWillResignActive() {
        // App 即将进入后台，请求额外时间完成当前任务
        Task {
            backgroundTaskId = await TaskQueueService.shared.beginBackgroundTask()
        }
    }

    func handleAppDidBecomeActive() {
        // App 回到前台，结束后台任务
        Task {
            await TaskQueueService.shared.endBackgroundTask(backgroundTaskId)
            backgroundTaskId = .invalid
        }
    }
}
```

## 14. App Store 审核最佳实践

### 14.1 审核要点

| 检查项 | 要求 | Hemory 实现 |
|-------|------|------------|
| 后台模式声明 | 必须有真实用途 | ✅ 录音、蓝牙设备、语音转写 |
| 电池消耗 | 不能过度消耗 | ✅ 串行执行、充电时处理 |
| 网络使用 | 合理使用 | ✅ WiFi 优先、系统托管 |
| 用户知情 | 告知用户 | ✅ 设置页说明后台功能 |

### 14.2 审核说明模板

提交审核时，在 App Review Notes 中添加：

```
Background Modes Usage:

1. Audio Recording: Users record voice memos that may last several
   minutes. The app needs to continue recording when briefly
   switching to other apps.

2. Bluetooth: The app connects to external wireless microphones
   for high-quality audio capture during recording sessions.

3. Background Processing: On-device speech recognition using
   Apple's Speech framework. This runs only when:
   - Device is charging
   - User has pending transcriptions
   - Processing is done locally (no network required)

4. Background Fetch: Syncs transcription results from our cloud
   service when new data is available.

All background activities respect user battery and data:
- Heavy processing only when charging
- Network transfers prefer WiFi
- Users can disable background sync in Settings
```

### 14.3 用户设置界面

```swift
// 在设置页面提供后台功能开关
struct BackgroundSettingsView: View {
    @AppStorage("enableBackgroundTranscription") var enableBackgroundTranscription = true
    @AppStorage("enableBackgroundSync") var enableBackgroundSync = true
    @AppStorage("wifiOnlySync") var wifiOnlySync = true

    var body: some View {
        Form {
            Section(header: Text("后台处理")) {
                Toggle("后台语音转写", isOn: $enableBackgroundTranscription)
                Text("充电时自动转写录音")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section(header: Text("同步设置")) {
                Toggle("后台同步", isOn: $enableBackgroundSync)
                Toggle("仅 WiFi 同步", isOn: $wifiOnlySync)
            }
        }
    }
}
```

## 15. 总结

### 15.1 设计原则

1. **前台优先**: 尽量在前台完成任务
2. **系统托管**: 网络任务使用 Background URLSession
3. **充电时处理**: CPU 密集任务仅在充电时执行
4. **用户可控**: 提供设置开关
5. **透明告知**: 清晰说明后台功能用途

### 15.2 任务执行策略总结

```
┌─────────────────────────────────────────────────────────────────┐
│                        任务执行决策树                            │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  任务类型？                                                      │
│    │                                                             │
│    ├─ 网络任务（上传/下载/LLM）                                  │
│    │    └─→ Background URLSession（系统托管）                    │
│    │                                                             │
│    ├─ CPU 密集（语音转写）                                       │
│    │    ├─ 前台？ → 立即执行                                     │
│    │    └─ 后台？ → BGProcessingTask（充电时）                   │
│    │                                                             │
│    └─ 快速任务（转换/分段/传输）                                 │
│         ├─ 前台？ → 立即执行                                     │
│         └─ 后台？ → 30秒窗口内完成，否则等待前台                 │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
```

### 15.3 文件清单

| 文件 | 用途 |
|-----|------|
| `TaskQueue.swift` | 任务队列核心实现 |
| `BackgroundTaskManager.swift` | BGTaskScheduler 管理 |
| `BackgroundURLSessionManager.swift` | 后台网络会话 |
| `Info.plist` | 后台模式声明 |
