//
//  SyncQueue.swift
//  Hemory Watch App
//
//  可靠的文件同步队列 - 使用文件持久化替代 UserDefaults
//  支持崩溃恢复、幂等去重、指数退避
//

import Foundation

// MARK: - 同步项状态

enum SyncItemStatus: String, Codable {
    case queued         // 等待同步
    case transferring   // 传输中
    case waitingAck     // 等待确认
    case completed      // 已完成
    case failed         // 失败（超过重试次数）
}

// MARK: - 同步队列项

struct SyncQueueItem: Codable, Identifiable {
    let id: UUID                    // 唯一标识 (recordingID)
    let fileName: String            // 文件名
    let filePath: String            // 相对路径
    let fileSize: Int64             // 文件大小
    let fileHash: String            // 文件校验值
    let createdAt: Date             // 录音创建时间
    var status: SyncItemStatus      // 当前状态
    var retryCount: Int             // 重试次数
    var lastAttemptAt: Date?        // 上次尝试时间
    var errorMessage: String?       // 错误信息
    let addedAt: Date               // 加入队列时间
    
    // 退避策略常量
    static let maxRetries = 5
    static let baseRetryInterval: TimeInterval = 60     // 1分钟
    static let maxRetryInterval: TimeInterval = 900     // 15分钟
    
    init(fileName: String, filePath: String, fileSize: Int64, fileHash: String, createdAt: Date) {
        self.id = UUID()
        self.fileName = fileName
        self.filePath = filePath
        self.fileSize = fileSize
        self.fileHash = fileHash
        self.createdAt = createdAt
        self.status = .queued
        self.retryCount = 0
        self.lastAttemptAt = nil
        self.errorMessage = nil
        self.addedAt = Date()
    }
    
    /// 计算下次重试的等待时间（指数退避）
    var nextRetryInterval: TimeInterval {
        let interval = Self.baseRetryInterval * pow(2.0, Double(retryCount))
        return min(interval, Self.maxRetryInterval)
    }
    
    /// 是否可以重试
    var canRetry: Bool {
        return retryCount < Self.maxRetries
    }
    
    /// 是否应该现在重试（基于退避时间）
    var shouldRetryNow: Bool {
        guard canRetry, let lastAttempt = lastAttemptAt else {
            return canRetry
        }
        return Date().timeIntervalSince(lastAttempt) >= nextRetryInterval
    }
}

// MARK: - 同步队列管理器

class SyncQueueManager: ObservableObject {
    static let shared = SyncQueueManager()
    
    @Published private(set) var items: [SyncQueueItem] = []
    @Published private(set) var isProcessing = false
    
    private let fm = FileManager.default
    private let persistQueue = DispatchQueue(label: "app.hemory.syncqueue", qos: .utility)
    
    // 持久化文件路径
    private var queueFileURL: URL {
        let documentsPath = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("sync_queue.json")
    }
    
    private var tempQueueFileURL: URL {
        let documentsPath = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("sync_queue.json.tmp")
    }
    
    private init() {
        loadQueue()
        recoverInterruptedItems()
    }
    
    // MARK: - 队列操作
    
    /// 添加文件到同步队列（幂等：相同 fileName 不重复添加）
    func enqueue(fileName: String, filePath: String, fileSize: Int64, fileHash: String, createdAt: Date) {
        persistQueue.async { [weak self] in
            guard let self = self else { return }
            
            // 幂等检查：相同文件名不重复添加
            if self.items.contains(where: { $0.fileName == fileName && $0.status != .failed }) {
                print("⏭️ [SyncQueue] Already in queue: \(fileName)")
                return
            }
            
            let item = SyncQueueItem(
                fileName: fileName,
                filePath: filePath,
                fileSize: fileSize,
                fileHash: fileHash,
                createdAt: createdAt
            )
            
            DispatchQueue.main.async {
                self.items.append(item)
            }
            
            self.saveQueue()
            print("➕ [SyncQueue] Enqueued: \(fileName)")
        }
    }
    
    /// 标记开始传输
    func markTransferring(fileName: String) {
        persistQueue.async { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.fileName == fileName }) else { return }
            
            DispatchQueue.main.async {
                self.items[index].status = .transferring
                self.items[index].lastAttemptAt = Date()
            }
            
            self.saveQueue()
            print("📤 [SyncQueue] Transferring: \(fileName)")
        }
    }
    
    /// 标记等待确认
    func markWaitingAck(fileName: String) {
        persistQueue.async { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.fileName == fileName }) else { return }
                     DispatchQueue.main.async {
                self.items[index].status = .waitingAck
            }
            
            self.saveQueue()
            print("⏳ [SyncQueue] Waiting ACK: \(fileName)")
        }
    }
    
    /// 确认同步完成（幂等：可多次调用）
    func confirmCompleted(fileName: String, fileHash: String? = nil) {
        persistQueue.async { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.fileName == fileName }) else {
                print("ℹ️ [SyncQueue] Item not found for completion: \(fileName)")
                return
            }
            
            // 可选：校验 hash
            if let hash = fileHash, self.items[index].fileHash != hash {
                print("⚠️ [SyncQueue] Hash mismatch for \(fileName)")
            }
            
            DispatchQueue.main.async {
                self.items[index].status = .completed
            }
            
            self.saveQueue()
            print("✅ [SyncQueue] Completed: \(fileName)")
        }
    }
    
    /// 标记传输失败（增加重试计数）
    func markFailed(fileName: String, error: String) {
        persistQueue.async { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.fileName == fileName }) else { return }
            
            DispatchQueue.main.async {
                self.items[index].retryCount += 1
                self.items[index].errorMessage = error
            
                if self.items[index].canRetry {
                    self.items[index].status = .queued
                    print("🔄 [SyncQueue] Will retry (\(self.items[index].retryCount)/\(SyncQueueItem.maxRetries)): \(fileName)")
                } else {
                    self.items[index].status = .failed
                    print("❌ [SyncQueue] Max retries reached: \(fileName)")
                }
            }
            
            self.saveQueue()
        }
    }
    
    /// 移除已完成的项（保留最近N天的记录用于去重）
    func removeCompleted(olderThanDays days: Int = 7) {
        persistQueue.async { [weak self] in
            guard let self = self else { return }
            
            let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
            
            DispatchQueue.main.async {
                self.items.removeAll { item in
                    item.status == .completed && item.addedAt < cutoff
                }
            }
            
            self.saveQueue()
        }
    }
    
    /// 获取下一个待同步的项（考虑退避时间）
    func getNextPendingItem() -> SyncQueueItem? {
        return items.first { item in
            item.status == .queued && item.shouldRetryNow
        }
    }
    
    /// 获取所有待同步的项
    func getPendingItems() -> [SyncQueueItem] {
        return items.filter { $0.status == .queued || $0.status == .transferring || $0.status == .waitingAck }
    }
    
    /// 检查文件是否已同步（用于去重）
    func isAlreadySynced(fileName: String) -> Bool {
        return items.contains { $0.fileName == fileName && $0.status == .completed }
    }
    
    // MARK: - 持久化
    
    /// 原子写入队列到文件
    private func saveQueue() {
        do {
            let data = try JSONEncoder().encode(items)
            
            // 写入临时文件
            try data.write(to: tempQueueFileURL, options: .atomic)
            
            // 原子重命名
            if fm.fileExists(atPath: queueFileURL.path) {
                try fm.removeItem(at: queueFileURL)
            }
            try fm.moveItem(at: tempQueueFileURL, to: queueFileURL)
            
        } catch {
            print("❌ [SyncQueue] Persist failed: \(error)")
        }
    }
    
    /// 从文件加载队列
    private func loadQueue() {
        guard fm.fileExists(atPath: queueFileURL.path) else {
            print("ℹ️ [SyncQueue] No existing queue file")
            return
        }
        
        do {
            let data = try Data(contentsOf: queueFileURL)
            items = try JSONDecoder().decode([SyncQueueItem].self, from: data)
            print("📂 [SyncQueue] Loaded \(items.count) items from disk")
        } catch {
            print("❌ [SyncQueue] Load failed: \(error)")
            items = []
        }
    }
    
    /// 恢复被中断的项（崩溃恢复）
    private func recoverInterruptedItems() {
        var needsPersist = false
        
        for index in items.indices {
            if items[index].status == .transferring || items[index].status == .waitingAck {
                items[index].status = .queued
                needsPersist = true
                print("🔄 [SyncQueue] Recovered interrupted item: \(items[index].fileName)")
            }
        }
        
        if needsPersist {
            persistQueue.async { [weak self] in
                self?.saveQueue()
            }
        }
    }
}

// MARK: - 文件 Hash 计算

extension SyncQueueManager {
    /// 计算文件的简单校验值（文件大小 + 前1024字节的hash）
    static func calculateFileHash(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        
        // 获取文件大小
        guard let fileSize = try? handle.seekToEnd() else { return nil }
        try? handle.seek(toOffset: 0)
        
        // 读取前1024字节
        let sampleSize = min(1024, Int(fileSize))
        guard let sample = try? handle.read(upToCount: sampleSize) else { return nil }
        
        var hasher = Hasher()
        hasher.combine(fileSize)
        for byte in sample {
            hasher.combine(byte)
        }
        
        let hashValue = hasher.finalize()
        return String(format: "%016llx_%08x", fileSize, UInt32(bitPattern: Int32(truncatingIfNeeded: hashValue)))
    }
}
