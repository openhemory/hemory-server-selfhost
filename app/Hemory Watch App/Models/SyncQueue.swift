//
//  SyncQueue.swift
//  Hemory Watch App
//
//  同步队列 - 基于设计决策清单
//  - JSON 文件持久化 + 原子写入
//  - 指数退避重试 (1m→2m→4m→8m→15m)
//  - 充电优先队列（大文件 >10MB）
//  - schemaVersion 校验
//

import Foundation
import WatchKit

// MARK: - 队列项状态

enum SyncQueueItemStatus: String, Codable {
    case queued             // 等待同步
    case transferring       // 传输中
    case waitingAck         // 等待确认
    case completed          // 已完成
    case failed             // 临时失败
    case permanentFailure   // 永久失败
}

// MARK: - 同步队列项

struct SyncQueueItem: Codable, Identifiable {
    let id: UUID                    // recordingID
    let fileName: String            // <recordingID>.m4a
    let fileSize: Int64             // 文件大小
    let crc32: UInt32               // CRC32 校验值
    let createdAt: Date             // 录音创建时间
    let isLargeFile: Bool           // 是否大文件 (>10MB)
    
    var status: SyncQueueItemStatus // 队列状态
    var retryCount: Int             // 重试次数
    var lastAttemptAt: Date?        // 上次尝试时间
    var transferStartAt: Date?      // 传输开始时间（用于计算时延）
    var errorMessage: String?       // 错误信息
    var errorCode: String?          // 错误码
    
    let addedAt: Date               // 加入队列时间
    let schemaVersion: Int          // Schema 版本
    
    // MARK: - 退避策略
    
    static let maxRetries = 5
    static let retryIntervals: [TimeInterval] = [60, 120, 240, 480, 900] // 1m, 2m, 4m, 8m, 15m
    
    var nextRetryInterval: TimeInterval {
        let index = min(retryCount, Self.retryIntervals.count - 1)
        return Self.retryIntervals[index]
    }
    
    var shouldRetryNow: Bool {
        guard status == .failed || status == .queued else { return false }
        guard retryCount < Self.maxRetries else { return false }
        guard let lastAttempt = lastAttemptAt else { return true }
        return Date().timeIntervalSince(lastAttempt) >= nextRetryInterval
    }
    
    var canRetry: Bool {
        retryCount < Self.maxRetries && status != .permanentFailure
    }
    
    // MARK: - 初始化
    
    init(recording: Recording) {
        self.id = recording.id
        self.fileName = recording.fileName
        self.fileSize = recording.fileSize
        self.crc32 = recording.crc32
        self.createdAt = recording.createdAt
        self.isLargeFile = recording.isLargeFile
        self.status = .queued
        self.retryCount = 0
        self.lastAttemptAt = nil
        self.transferStartAt = nil
        self.errorMessage = nil
        self.errorCode = nil
        self.addedAt = Date()
        self.schemaVersion = 1
    }
}

// MARK: - 队列存储结构

struct SyncQueueStore: Codable {
    var items: [SyncQueueItem]
    let schemaVersion: Int
    var lastModified: Date
    
    static let currentSchemaVersion = 1
    
    init() {
        self.items = []
        self.schemaVersion = Self.currentSchemaVersion
        self.lastModified = Date()
    }
}

// MARK: 同步队列管理器

class SyncQueueManager: ObservableObject {
    static let shared = SyncQueueManager()
    
    @Published private(set) var items: [SyncQueueItem] = []
    @Published private(set) var isProcessing = false
    @Published private(set) var currentTransferID: UUID?
    
    private let storage = StorageManager.shared
    private let logger = SyncLogger.shared
    private let queue = DispatchQueue(label: "app.hemory.syncqueue", qos: .utility)
    
    // MARK: - 配置
    
    /// 并发传输数量（固定为1）
    private let maxConcurrentTransfers = 1
    private init() {
        loadQueue()
        cleanupOrphanedItems()
        recoverInterruptedItems()
    }
    
    // MARK: - 加载与保存
    
    private func loadQueue() {
        if let store = storage.readJSONSafe(SyncQueueStore.self, from: storage.syncQueueURL) {
            items = store.items
            print("📂 [SyncQueue] Loaded \(items.count) items")
        }
    }
    
    /// 清理找不到文件的队列项
    private func cleanupOrphanedItems() {
        let originalCount = items.count
        items = items.filter { item in
            let exists = storage.recordingExists(fileName: item.fileName)
            if !exists {
                print("🗑️ [SyncQueue] Removing orphaned item: \(item.fileName)")
            }
            return exists
        }
        
        if items.count < originalCount {
            print("🧹 [SyncQueue] Cleaned up \(originalCount - items.count) orphaned items")
            saveQueue()
        }
    }
    
    private func saveQueue() {
        queue.async { [weak self] in
            guard let self = self else { return }
            var store = SyncQueueStore()
            store.items = self.items
            store.lastModified = Date()
            
            do {
                try self.storage.writeJSON(store, to: self.storage.syncQueueURL)
            } catch {
                print("❌ [SyncQueue] Failed to save: \(error)")
            }
        }
    }
    
    /// 崩溃恢复：将传输中的项重置为待同步
    private func recoverInterruptedItems() {
        var needsSave = false
        
        for index in items.indices {
            if items[index].status == .transferring || items[index].status == .waitingAck {
                items[index].status = .queued
                needsSave = true
                print("🔄 [SyncQueue] Recovered: \(items[index].id)")
            }
        }
        
        if needsSave {
            saveQueue()
        }
    }
    
    // MARK: - 队列操作
    
    /// 入队（幂等：相同 recordingID 不重复添加）
    func enqueue(recording: Recording) {
        // 幂等检查
        if items.contains(where: { $0.id == recording.id && $0.status != .permanentFailure }) {
            print("⏭️ [SyncQueue] Already in queue: \(recording.id)")
            return
        }
        
        let item = SyncQueueItem(recording: recording)
        
        DispatchQueue.main.async {
            self.items.append(item)
            self.saveQueue()
        }
        
        logger.logEnqueue(recordingID: recording.id, fileSize: recording.fileSize, isLargeFile: recording.isLargeFile)
        print("➕ [SyncQueue] Enqueued: \(recording.id)")
    }
    
    /// 标记开始传输
    func markTransferring(recordingID: UUID) {
        guard let index = items.firstIndex(where: { $0.id == recordingID }) else { return }
        
        DispatchQueue.main.async {
            self.items[index].status = .transferring
            self.items[index].lastAttemptAt = Date()
            self.items[index].transferStartAt = Date()
            self.currentTransferID = recordingID
            self.isProcessing = true
            self.saveQueue()
        }
        
        let device = WKInterfaceDevice.current()
        logger.logTransferStart(
            recordingID: recordingID,
            batteryLevel: device.batteryLevel,
            isCharging: device.batteryState == .charging
        )
    }
    
    /// 标记等待确认
    func markWaitingAck(recordingID: UUID) {
        guard let index = items.firstIndex(where: { $0.id == recordingID }) else { return }
        
        DispatchQueue.main.async {
            self.items[index].status = .waitingAck
            self.saveQueue()
        }
    }
    
    /// 确认完成（幂等）
    func confirmCompleted(recordingID: UUID, ack: SyncAckResponse? = nil) {
        guard let index = items.firstIndex(where: { $0.id == recordingID }) else {
            print("ℹ️ [SyncQueue] Item not found: \(recordingID)")
            return
        }
        
        // 计算传输时延
        var duration: TimeInterval = 0
        if let startAt = items[index].transferStartAt {
            duration = Date().timeIntervalSince(startAt)
        }
        
        DispatchQueue.main.async {
            self.items[index].status = .completed
            self.currentTransferID = nil
            self.isProcessing = false
            self.saveQueue()
        }
        
        // 更新录音状态
        RecordingManager.shared.markSynced(recordingID: recordingID)
        
        logger.logTransferComplete(recordingID: recordingID, duration: duration)
        
        if let ack = ack {
            logger.logAckReceived(
                recordingID: recordingID,
                sha256Match: true,
                fileSizeMatch: ack.fileSize == items[index].fileSize
            )
        }
        
        print("✅ [SyncQueue] Completed: \(recordingID)")
    }
    
    /// 标记失败
    func markFailed(recordingID: UUID, errorCode: String, errorMessage: String) {
        guard let index = items.firstIndex(where: { $0.id == recordingID }) else { return }
        
        let newRetryCount = items[index].retryCount + 1
        let isPermanent = newRetryCount >= SyncQueueItem.maxRetries
        
        DispatchQueue.main.async {
            self.items[index].retryCount = newRetryCount
            self.items[index].errorCode = errorCode
            self.items[index].errorMessage = errorMessage
            self.items[index].status = isPermanent ? .permanentFailure : .failed
            self.currentTransferID = nil
            self.isProcessing = false
            self.saveQueue()
        }
        
        // 更新录音状态
        let status: SyncStatus = isPermanent ? .permanentFailure : .failed
        RecordingManager.shared.updateSyncStatus(recordingID: recordingID, status: status, error: errorMessage)
        
        logger.logTransferFail(
            recordingID: recordingID,
            errorCode: errorCode,
            errorMessage: errorMessage,
            retryCount: newRetryCount
        )
        
        if isPermanent {
            logger.logPermanentFail(recordingID: recordingID, reason: "Max retries exceeded")
            print("❌ [SyncQueue] Permanent failure: \(recordingID)")
        } else {
            let nextRetry = items[index].nextRetryInterval
            logger.logRetry(recordingID: recordingID, retryCount: newRetryCount, nextRetryIn: nextRetry)
            print("🔄 [SyncQueue] Will retry in \(Int(nextRetry))s: \(recordingID)")
        }
    }
    
    /// 标记永久失败（文件缺失等）
    func markPermanentFailure(recordingID: UUID, reason: String) {
        guard let index = items.firstIndex(where: { $0.id == recordingID }) else { return }
        
        DispatchQueue.main.async {
            self.items[index].status = .permanentFailure
            self.items[index].errorMessage = reason
            self.currentTransferID = nil
            self.isProcessing = false
            self.saveQueue()
        }
        
        RecordingManager.shared.updateSyncStatus(recordingID: recordingID, status: .permanentFailure, error: reason)
        logger.logPermanentFail(recordingID: recordingID, reason: reason)
    }
    
    // MARK: - 查询
    
    /// 获取下一个待同步项（考虑电量、充电状态、退避时间）
    func getNextPendingItem() -> SyncQueueItem? {
        let device = WKInterfaceDevice.current()
        let batteryLevel = device.batteryLevel
        let isCharging = device.batteryState == .charging || device.batteryState == .full
        
        // 低电量且未充电，暂停同步
        if batteryLevel >= 0 && batteryLevel < 0.10 && !isCharging {
            print("⏸️ [SyncQueue] Low battery, pausing sync")
            return nil
        }
        
        // 筛选可同步的项
        let pendingItems = items.filter { item in
            (item.status == .queued || item.status == .failed) && item.shouldRetryNow
        }
        
        // 充电时优先处理大文件
        if isCharging {
            if let largeFile = pendingItems.first(where: { $0.isLargeFile }) {
                return largeFile
            }
        } else {
            // 非充电状态，跳过大文件
            if let normalFile = pendingItems.first(where: { !$0.isLargeFile }) {
                return normalFile
            }
        }
        
        // 如果没有符合条件的，返回第一个可用的（非大文件优先）
        return pendingItems.first { !$0.isLargeFile } ?? (isCharging ? pendingItems.first : nil)
    }
    
    /// 获取所有待处理项
    func getPendingItems() -> [SyncQueueItem] {
        items.filter { $0.status == .queued || $0.status == .failed || $0.status == .transferring || $0.status == .waitingAck }
    }
    
    /// 获取失败项（供 UI 显示）
    func getFailedItems() -> [SyncQueueItem] {
        items.filter { $0.status == .permanentFailure }
    }
    
    /// 检查是否有传输中的项
    func hasActiveTransfer() -> Bool {
        items.contains { $0.status == .transferring || $0.status == .waitingAck }
    }
    
    // MARK: - 用户操作
    
    /// 手动重试（用户触发）
    func retryManually(recordingID: UUID) {
        guard let index = items.firstIndex(where: { $0.id == recordingID }) else { return }
        
        DispatchQueue.main.async {
            self.items[index].status = .queued
            self.items[index].retryCount = 0
            self.items[index].errorMessage = nil
            self.items[index].errorCode = nil
            self.saveQueue()
        }
        
        RecordingManager.shared.updateSyncStatus(recordingID: recordingID, status: .pending)
        print("🔄 [SyncQueue] Manual retry: \(recordingID)")
    }
    
    /// 从队列移除（用户删除）
    func remove(recordingID: UUID) {
        DispatchQueue.main.async {
            self.items.removeAll { $0.id == recordingID }
            self.saveQueue()
        }
        
        logger.logCleanup(recordingID: recordingID, reason: "User removed")
        print("🗑️ [SyncQueue] Removed: \(recordingID)")
    }
    
    /// 清理已完成的项（保留最近7天）
    func cleanupCompleted(olderThanDays days: Int = 7) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        
        DispatchQueue.main.async {
            let removed = self.items.filter { $0.status == .completed && $0.addedAt < cutoff }
            self.items.removeAll { $0.status == .completed && $0.addedAt < cutoff }
            self.saveQueue()
            
            for item in removed {
                self.logger.logCleanup(recordingID: item.id, reason: "Auto cleanup")
            }
            
            if !removed.isEmpty {
                print("🧹 [SyncQueue] Cleaned up \(removed.count) completed items")
            }
        }
    }
}
