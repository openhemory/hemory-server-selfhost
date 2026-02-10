import Foundation

// MARK: - 任务类型

enum TaskType: String, Codable, Sendable {
    case audioTransfer          // 音频传输（Watch/蓝牙）
    case audioConversion        // 音频格式转换
    case audioSegmentation      // 音频分段
    case speechRecognition      // iOS 26 本地转写
    case cloudUpload            // 上传云服务
    case cloudDownload          // 下载云数据
    case llmRequest             // 大模型请求
    case recordingCardConnect   // 录音卡连接
    case recordingCardFileList  // 录音卡文件列表
    case recordingCardSync      // 录音卡文件同步
    case watchFileSync          // Watch 文件同步
}

// MARK: - 任务状态

enum TaskStatus: String, Codable, Sendable {
    case pending
    case running
    case completed
    case failed
    case cancelled
}

// MARK: - 任务优先级

enum TaskPriority: Int, Codable, Comparable, Sendable {
    case low = 0
    case normal = 1
    case high = 2

    static func < (lhs: TaskPriority, rhs: TaskPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

// MARK: - 队列事件

enum TaskQueueEvent: Sendable {
    case taskAdded(UUID)
    case taskStarted(UUID)
    case taskProgress(UUID, Double)
    case taskCompleted(UUID)
    case taskFailed(UUID, String)
    case queueEmpty
}

// MARK: - 任务错误

enum TaskError: Error, LocalizedError {
    case decodingFailed
    case cancelled
    case fileNotFound(String)
    case networkError(String)
    case recognitionFailed(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .decodingFailed: return "任务解码失败"
        case .cancelled: return "任务已取消"
        case .fileNotFound(let path): return "文件未找到: \(path)"
        case .networkError(let msg): return "网络错误: \(msg)"
        case .recognitionFailed(let msg): return "识别失败: \(msg)"
        case .timeout: return "任务超时"
        }
    }
}

// MARK: - 任务协议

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

// MARK: - 基础任务数据

struct BaseTaskData: Codable, Sendable {
    let id: UUID
    let priority: TaskPriority
    var status: TaskStatus
    var progress: Double
    var retryCount: Int
    let maxRetries: Int
    let createdAt: Date
    var errorMessage: String?

    init(id: UUID = UUID(), priority: TaskPriority = .normal, maxRetries: Int = 3) {
        self.id = id
        self.priority = priority
        self.status = .pending
        self.progress = 0
        self.retryCount = 0
        self.maxRetries = maxRetries
        self.createdAt = Date()
        self.errorMessage = nil
    }
}

// MARK: - 类型擦除包装器

struct AnyQueueableTask: Codable, Identifiable, Sendable {
    let id: UUID
    let type: TaskType
    var priority: TaskPriority
    var status: TaskStatus
    var progress: Double
    var retryCount: Int
    let maxRetries: Int
    let createdAt: Date
    var errorMessage: String?
    private let taskData: Data

    init<T: QueueableTask>(_ task: T) {
        self.id = task.id
        self.type = task.type
        self.priority = task.priority
        self.status = task.status
        self.progress = task.progress
        self.retryCount = task.retryCount
        self.maxRetries = task.maxRetries
        self.createdAt = task.createdAt
        self.errorMessage = task.errorMessage
        self.taskData = (try? JSONEncoder().encode(task)) ?? Data()
    }

    func decode<T: QueueableTask>(as type: T.Type) -> T? {
        try? JSONDecoder().decode(T.self, from: taskData)
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        let task: any QueueableTask = try resolveTask()
        try await task.execute(onProgress: onProgress)
    }

    private func resolveTask() throws -> any QueueableTask {
        switch type {
        case .audioTransfer:
            guard let task = decode(as: AudioTransferTask.self) else { throw TaskError.decodingFailed }
            return task
        case .audioConversion:
            guard let task = decode(as: AudioConversionTask.self) else { throw TaskError.decodingFailed }
            return task
        case .audioSegmentation:
            guard let task = decode(as: AudioSegmentationTask.self) else { throw TaskError.decodingFailed }
            return task
        case .speechRecognition:
            guard let task = decode(as: SpeechRecognitionTask.self) else { throw TaskError.decodingFailed }
            return task
        case .cloudUpload:
            guard let task = decode(as: CloudUploadTask.self) else { throw TaskError.decodingFailed }
            return task
        case .cloudDownload:
            guard let task = decode(as: CloudDownloadTask.self) else { throw TaskError.decodingFailed }
            return task
        case .llmRequest:
            guard let task = decode(as: LLMRequestTask.self) else { throw TaskError.decodingFailed }
            return task
        case .recordingCardConnect:
            guard let task = decode(as: RecordingCardConnectTask.self) else { throw TaskError.decodingFailed }
            return task
        case .recordingCardFileList:
            guard let task = decode(as: RecordingCardFileListTask.self) else { throw TaskError.decodingFailed }
            return task
        case .recordingCardSync:
            guard let task = decode(as: RecordingCardSyncTask.self) else { throw TaskError.decodingFailed }
            return task
        case .watchFileSync:
            guard let task = decode(as: WatchFileSyncTask.self) else { throw TaskError.decodingFailed }
            return task
        }
    }
}

// MARK: - 具体任务实现

struct AudioTransferTask: QueueableTask {
    var base: BaseTaskData
    let sourceURL: URL
    let destinationURL: URL

    var id: UUID { base.id }
    var type: TaskType { .audioTransfer }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var createdAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }

    init(sourceURL: URL, destinationURL: URL, priority: TaskPriority = .normal) {
        self.base = BaseTaskData(priority: priority)
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else { throw TaskError.fileNotFound(sourceURL.path) }
        try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        onProgress(0.1)
        if fm.fileExists(atPath: destinationURL.path) { try fm.removeItem(at: destinationURL) }
        try fm.copyItem(at: sourceURL, to: destinationURL)
        onProgress(1.0)
    }
}

struct AudioConversionTask: QueueableTask {
    var base: BaseTaskData
    let inputURL: URL
    let outputURL: URL
    let outputFormat: String

    var id: UUID { base.id }
    var type: TaskType { .audioConversion }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var createdAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }

    init(inputURL: URL, outputURL: URL, outputFormat: String = "wav", priority: TaskPriority = .normal) {
        self.base = BaseTaskData(priority: priority)
        self.inputURL = inputURL
        self.outputURL = outputURL
        self.outputFormat = outputFormat
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        onProgress(0.1)
        // TODO: 集成 OpusProcessorWrapper 或 AVAssetExportSession
        onProgress(1.0)
    }
}

struct AudioSegmentationTask: QueueableTask {
    var base: BaseTaskData
    let inputURL: URL
    let outputDirectory: URL
    let segmentDuration: TimeInterval

    var id: UUID { base.id }
    var type: TaskType { .audioSegmentation }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var createdAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }

    init(inputURL: URL, outputDirectory: URL, segmentDuration: TimeInterval = 30, priority: TaskPriority = .normal) {
        self.base = BaseTaskData(priority: priority)
        self.inputURL = inputURL
        self.outputDirectory = outputDirectory
        self.segmentDuration = segmentDuration
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        onProgress(0.1)
        // TODO: 使用 AVAssetReader 分段
        onProgress(1.0)
    }
}

struct SpeechRecognitionTask: QueueableTask {
    var base: BaseTaskData
    let audioURL: URL
    let locale: String
    let conversationId: String

    var id: UUID { base.id }
    var type: TaskType { .speechRecognition }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var createdAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }

    init(audioURL: URL, locale: String = "zh-CN", conversationId: String, priority: TaskPriority = .high) {
        self.base = BaseTaskData(priority: priority)
        self.audioURL = audioURL
        self.locale = locale
        self.conversationId = conversationId
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        onProgress(0.1)
        // TODO: 调用 LocalSpeechService
        onProgress(1.0)
    }
}

struct CloudUploadTask: QueueableTask {
    var base: BaseTaskData
    let fileURL: URL
    let uploadURL: URL
    let contentType: String

    var id: UUID { base.id }
    var type: TaskType { .cloudUpload }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var createdAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }

    init(fileURL: URL, uploadURL: URL, contentType: String = "audio/wav", priority: TaskPriority = .normal) {
        self.base = BaseTaskData(priority: priority)
        self.fileURL = fileURL
        self.uploadURL = uploadURL
        self.contentType = contentType
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw TaskError.fileNotFound(fileURL.path)
        }
        onProgress(0.1)
        // TODO: 集成 NetworkUploadService
        onProgress(1.0)
    }
}

struct CloudDownloadTask: QueueableTask {
    var base: BaseTaskData
    let downloadURL: URL
    let destinationURL: URL

    var id: UUID { base.id }
    var type: TaskType { .cloudDownload }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var createdAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }

    init(downloadURL: URL, destinationURL: URL, priority: TaskPriority = .normal) {
        self.base = BaseTaskData(priority: priority)
        self.downloadURL = downloadURL
        self.destinationURL = destinationURL
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        onProgress(0.1)
        let (tempURL, response) = try await URLSession.shared.download(from: downloadURL)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw TaskError.networkError("下载失败")
        }
        onProgress(0.8)
        let fm = FileManager.default
        try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destinationURL.path) { try fm.removeItem(at: destinationURL) }
        try fm.moveItem(at: tempURL, to: destinationURL)
        onProgress(1.0)
    }
}

struct LLMRequestTask: QueueableTask {
    var base: BaseTaskData
    let conversationId: String
    let prompt: String
    let context: String?

    var id: UUID { base.id }
    var type: TaskType { .llmRequest }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var createdAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }

    init(conversationId: String, prompt: String, context: String? = nil, priority: TaskPriority = .normal) {
        self.base = BaseTaskData(priority: priority)
        self.conversationId = conversationId
        self.prompt = prompt
        self.context = context
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        onProgress(0.1)
        // TODO: 集成 AgentService
        onProgress(1.0)
    }
}

// MARK: - 录音卡连接任务

struct RecordingCardConnectTask: QueueableTask {
    var base: BaseTaskData
    let deviceId: String
    let deviceName: String

    var id: UUID { base.id }
    var type: TaskType { .recordingCardConnect }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var createdAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }

    init(deviceId: String, deviceName: String, priority: TaskPriority = .normal) {
        self.base = BaseTaskData(priority: priority)
        self.deviceId = deviceId
        self.deviceName = deviceName
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        onProgress(0.1)
        guard let uuid = UUID(uuidString: deviceId) else {
            throw TaskError.networkError("无效的设备ID")
        }
        onProgress(0.3)
        // 在后台线程启动连接，不阻塞主线程
        let name = deviceName
        Task.detached {
            await MainActor.run {
                Task {
                    try? await BluetoothManager.shared.connect(to: BluetoothDevice(id: uuid, name: name, rssi: 0))
                }
            }
        }
        onProgress(1.0)
    }
}

// MARK: - 录音卡文件列表任务

struct RecordingCardFileListTask: QueueableTask {
    var base: BaseTaskData

    var id: UUID { base.id }
    var type: TaskType { .recordingCardFileList }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var createdAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }

    init(priority: TaskPriority = .normal) {
        self.base = BaseTaskData(priority: priority)
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        onProgress(0.1)
        onProgress(0.3)
        // 在后台线程启动文件列表获取，不阻塞主线程
        Task.detached {
            await MainActor.run {
                Task {
                    try? await BluetoothManager.shared.fetchFullFileList()
                }
            }
        }
        onProgress(1.0)
    }
}

// MARK: - 录音卡文件同步任务

struct RecordingCardSyncTask: QueueableTask {
    var base: BaseTaskData
    let fileIds: [String]
    let fileNames: [String]

    var id: UUID { base.id }
    var type: TaskType { .recordingCardSync }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var createdAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }

    init(fileIds: [String], fileNames: [String], priority: TaskPriority = .normal) {
        self.base = BaseTaskData(priority: priority)
        self.fileIds = fileIds
        self.fileNames = fileNames
    }

    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        onProgress(0.1)
        
        // 获取文件ID列表的本地副本
        let ids = fileIds
        
        onProgress(0.3)
        // 在后台线程启动同步，不阻塞主线程
        Task.detached {
            await MainActor.run {
                let remoteFiles = BluetoothManager.shared.remoteFiles
                let filesToSync = remoteFiles.filter { ids.contains($0.id) }
                if !filesToSync.isEmpty {
                    RecordingCardSyncService.shared.startSync(files: filesToSync)
                }
            }
        }
        onProgress(1.0)
    }
}

// MARK: - 任务队列服务

actor TaskQueueService {
    static let shared = TaskQueueService()

    private var queue: [AnyQueueableTask] = []
    private var isProcessing = false
    private var currentTaskId: UUID?
    /// 用于检测账号切换：reinitialize 时递增，processNext 检查是否过期
    private var generation: Int = 0
    /// 当前正在执行的任务 Task 句柄，用于 cancel
    private var currentExecutingTask: Task<Void, any Error>?
    private var eventContinuation: AsyncStream<TaskQueueEvent>.Continuation?

    var events: AsyncStream<TaskQueueEvent> {
        AsyncStream { [weak self] continuation in
            Task { await self?.setEventContinuation(continuation) }
        }
    }

    private func setEventContinuation(_ continuation: AsyncStream<TaskQueueEvent>.Continuation) {
        self.eventContinuation = continuation
    }

    private var persistenceURL: URL {
        // 使用用户隔离目录
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory")
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        return base.appendingPathComponent("users/\(dirName)/task_queue.json")
    }

    private init() {
        Task { await restore() }
    }
    
    /// 账号切换时重新初始化：使在途任务失效，停止处理，清空队列，从新用户目录恢复
    func reinitialize() {
        generation += 1  // 使正在执行的 processNext 失效
        currentExecutingTask?.cancel()  // 取消在途任务
        currentExecutingTask = nil
        isProcessing = false
        currentTaskId = nil
        queue.removeAll()
        restore()
    }
    
    /// 退出登录时关停：使在途任务失效，停止处理，清空队列及持久化文件
    /// - Parameter userDirectory: 指定要清除的用户目录名（避免竞态时清错目录），nil 时使用当前目录
    func shutdown(userDirectory: String? = nil) {
        generation += 1
        currentExecutingTask?.cancel()  // 取消在途任务
        currentExecutingTask = nil
        isProcessing = false
        currentTaskId = nil
        queue.removeAll()
        // 清除持久化文件，防止重登同一账号时恢复旧任务
        let targetURL: URL
        if let dir = userDirectory {
            let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Hemory")
            targetURL = base.appendingPathComponent("users/\(dir)/task_queue.json")
        } else {
            targetURL = persistenceURL
        }
        try? FileManager.default.removeItem(at: targetURL)
    }
    
    /// 仅清除指定用户目录的持久化文件（不动内存状态，用于 401 异步路径）
    static func deletePersistenceFile(userDirectory: String) {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory")
        let targetURL = base.appendingPathComponent("users/\(userDirectory)/task_queue.json")
        try? FileManager.default.removeItem(at: targetURL)
    }

    // MARK: - 公开接口

    func enqueue<T: QueueableTask>(_ task: T) {
        let wrapped = AnyQueueableTask(task)
        if let index = queue.firstIndex(where: { $0.priority < wrapped.priority }) {
            queue.insert(wrapped, at: index)
        } else {
            queue.append(wrapped)
        }
        persist()
        eventContinuation?.yield(.taskAdded(task.id))
        if !isProcessing { Task { await processNext() } }
    }

    func enqueueChain<T: QueueableTask>(_ tasks: [T]) {
        for task in tasks { enqueue(task) }
    }

    func cancel(taskId: UUID) {
        if let index = queue.firstIndex(where: { $0.id == taskId }) {
            queue[index].status = .cancelled
            queue.remove(at: index)
            persist()
        }
    }

    func cancelAll() {
        queue.removeAll()
        persist()
    }

    func getQueueStatus() -> (pending: Int, current: UUID?) {
        (queue.filter { $0.status == .pending }.count, currentTaskId)
    }

    func getAllTasks() -> [AnyQueueableTask] { queue }

    func pause() { isProcessing = false }

    func resume() {
        if !isProcessing && queue.contains(where: { $0.status == .pending }) {
            Task { await processNext() }
        }
    }

    // MARK: - 队列处理

    private func processNext() async {
        guard !isProcessing else { return }
        guard let index = queue.firstIndex(where: { $0.status == .pending }) else {
            eventContinuation?.yield(.queueEmpty)
            return
        }

        isProcessing = true
        let currentGeneration = generation
        currentTaskId = queue[index].id
        queue[index].status = .running
        persist()
        eventContinuation?.yield(.taskStarted(queue[index].id))

        let taskId = queue[index].id

        // 用可取消的 Task 包装执行，shutdown/reinitialize 时可 cancel
        let executeTask = Task {
            try await queue[index].execute { [weak self] progress in
                Task { await self?.updateProgress(taskId: taskId, progress: progress) }
            }
        }
        currentExecutingTask = executeTask

        do {
            try await executeTask.value
            currentExecutingTask = nil
            
            // 账号已切换，丢弃结果
            guard generation == currentGeneration else { return }
            
            if let idx = queue.firstIndex(where: { $0.id == taskId }) {
                queue[idx].status = .completed
                queue[idx].progress = 1.0
                eventContinuation?.yield(.taskCompleted(taskId))
            }
        } catch is CancellationError {
            // 任务被取消（shutdown/reinitialize），直接返回
            currentExecutingTask = nil
            return
        } catch {
            currentExecutingTask = nil
            
            // 账号已切换，丢弃结果
            guard generation == currentGeneration else { return }
            
            if let idx = queue.firstIndex(where: { $0.id == taskId }) {
                queue[idx].retryCount += 1
                if queue[idx].retryCount < queue[idx].maxRetries {
                    queue[idx].status = .pending
                    queue[idx].errorMessage = error.localizedDescription
                } else {
                    queue[idx].status = .failed
                    queue[idx].errorMessage = error.localizedDescription
                    eventContinuation?.yield(.taskFailed(taskId, error.localizedDescription))
                }
            }
        }

        // 账号已切换，不继续处理
        guard generation == currentGeneration else { return }

        persist()
        isProcessing = false
        currentTaskId = nil
        await processNext()
    }

    private func updateProgress(taskId: UUID, progress: Double) {
        guard let index = queue.firstIndex(where: { $0.id == taskId }) else { return }
        queue[index].progress = progress
        eventContinuation?.yield(.taskProgress(taskId, progress))
    }

    // MARK: - 持久化

    private func persist() {
        do {
            let dir = persistenceURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(queue)
            try data.write(to: persistenceURL)
        } catch {
            print("[TaskQueue] Persist failed: \(error)")
        }
    }

    private func restore() {
        guard FileManager.default.fileExists(atPath: persistenceURL.path) else { return }
        do {
            let data = try Data(contentsOf: persistenceURL)
            queue = try JSONDecoder().decode([AnyQueueableTask].self, from: data)
            for i in queue.indices where queue[i].status == .running {
                queue[i].status = .pending
            }
            if queue.contains(where: { $0.status == .pending }) {
                Task { await processNext() }
            }
        } catch {
            print("[TaskQueue] Restore failed: \(error)")
        }
    }
}

// MARK: - Watch 文件同步任务

struct WatchFileSyncTask: QueueableTask {
    var base: BaseTaskData
    let fileName: String
    let fileSize: Int64
    let createdAt: Date
    
    var id: UUID { base.id }
    var type: TaskType { .watchFileSync }
    var priority: TaskPriority { base.priority }
    var status: TaskStatus { get { base.status } set { base.status = newValue } }
    var progress: Double { get { base.progress } set { base.progress = newValue } }
    var retryCount: Int { get { base.retryCount } set { base.retryCount = newValue } }
    var maxRetries: Int { base.maxRetries }
    var taskCreatedAt: Date { base.createdAt }
    var errorMessage: String? { get { base.errorMessage } set { base.errorMessage = newValue } }
    
    init(fileName: String, fileSize: Int64, createdAt: Date, priority: TaskPriority = .normal) {
        self.base = BaseTaskData(priority: priority, maxRetries: 5)
        self.fileName = fileName
        self.fileSize = fileSize
        self.createdAt = createdAt
    }
    
    func execute(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        onProgress(0.1)
        
        let name = fileName
        
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            Task { @MainActor in
                let service = WatchConnectivityService.shared
                
                // Check if file already exists locally
                let localFiles = service.receivedRecordings
                if localFiles.contains(where: { $0.fileName == name }) {
                    print("[WatchSyncTask] File already synced: \(name)")
                    onProgress(1.0)
                    continuation.resume()
                    return
                }
                
                // Check if Watch is reachable
                guard service.isReachable else {
                    continuation.resume(throwing: TaskError.networkError("Watch not reachable"))
                    return
                }
                
                // Setup completion handler
                var observerToken: NSObjectProtocol?
                var timeoutTask: Task<Void, Never>?
                
                observerToken = NotificationCenter.default.addObserver(
                    forName: .watchFileReceived,
                    object: nil,
                    queue: .main
                ) { notification in
                    if let receivedName = notification.userInfo?["fileName"] as? String,
                       receivedName == name {
                        timeoutTask?.cancel()
                        if let token = observerToken {
                            NotificationCenter.default.removeObserver(token)
                        }
                        onProgress(1.0)
                        continuation.resume()
                    }
                }
                
                // Setup timeout (5 minutes for large files)
                timeoutTask = Task {
                    try? await Task.sleep(nanoseconds: 5 * 60 * 1_000_000_000)
                    if !Task.isCancelled {
                        if let token = observerToken {
                            NotificationCenter.default.removeObserver(token)
                        }
                        continuation.resume(throwing: TaskError.timeout)
                    }
                }
                
                // Request file from Watch
                onProgress(0.2)
                service.requestFileFromWatch(fileName: name)
            }
        }
    }
}
