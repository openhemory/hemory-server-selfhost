//
//  SyncLogger.swift
//  Hemory Watch App
//
//  同步日志服务 - 以 recordingID 关联端到端日志
//  采集传输时延、失败码、退避层级
//

import Foundation

// MARK: - 日志事件类型

enum SyncLogEvent: String, Codable {
    case enqueue = "enqueue"
    case dequeue = "dequeue"
    case transferStart = "transfer_start"
    case transferProgress = "transfer_progress"
    case transferComplete = "transfer_complete"
    case transferFail = "transfer_fail"
    case ackReceived = "ack_received"
    case ackFail = "ack_fail"
    case retry = "retry"
    case permanentFail = "permanent_fail"
    case cleanup = "cleanup"
}

// MARK: - 日志条目

struct SyncLogEntry: Codable {
    let timestamp: Date
    let recordingID: String
    let event: SyncLogEvent
    let details: [String: String]
    
    init(recordingID: UUID, event: SyncLogEvent, details: [String: String] = [:]) {
        self.timestamp = Date()
        self.recordingID = recordingID.uuidString
        self.event = event
        self.details = details
    }
}

// MARK: - 日志存储结构

struct SyncLogStore: Codable {
    var entries: [SyncLogEntry]
    let schemaVersion: Int
    
    static let currentSchemaVersion = 1
    static let maxEntries = 1000
    static let pruneCount = 200
    
    init() {
        self.entries = []
        self.schemaVersion = Self.currentSchemaVersion
    }
}

// MARK: - 同步日志服务

class SyncLogger {
    static let shared = SyncLogger()
    
    private var store: SyncLogStore
    private let queue = DispatchQueue(label: "app.hemory.synclogger", qos: .utility)
    private let storage = StorageManager.shared
    
    private init() {
        store = storage.readJSONSafe(SyncLogStore.self, from: storage.syncLogURL) ?? SyncLogStore()
        print("📋 [SyncLogger] Loaded \(store.entries.count) log entries")
    }
    
    // MARK: - 日志记录
    
    /// 记录入队事件
    func logEnqueue(recordingID: UUID, fileSize: Int64, isLargeFile: Bool) {
        log(recordingID: recordingID, event: .enqueue, details: [
            "fileSize": "\(fileSize)",
            "isLargeFile": "\(isLargeFile)"
        ])
    }
    
    /// 记录传输开始
    func logTransferStart(recordingID: UUID, batteryLevel: Float, isCharging: Bool) {
        log(recordingID: recordingID, event: .transferStart, details: [
            "batteryLevel": String(format: "%.0f%%", batteryLevel * 100),
            "isCharging": "\(isCharging)"
        ])
    }
    
    /// 记录传输进度
    func logTransferProgress(recordingID: UUID, progress: Double, bytesTransferred: Int64) {
        log(recordingID: recordingID, event: .transferProgress, details: [
            "progress": String(format: "%.1f%%", progress * 100),
            "bytesTransferred": "\(bytesTransferred)"
        ])
    }
    
    /// 记录传输完成
    func logTransferComplete(recordingID: UUID, duration: TimeInterval) {
        log(recordingID: recordingID, event: .transferComplete, details: [
            "duration": String(format: "%.1fs", duration)
        ])
    }
    
    /// 记录传输失败
    func logTransferFail(recordingID: UUID, errorCode: String, errorMessage: String, retryCount: Int) {
        log(recordingID: recordingID, event: .transferFail, details: [
            "errorCode": errorCode,
            "errorMessage": errorMessage,
            "retryCount": "\(retryCount)"
        ])
    }
    
    /// 记录收到 ACK
    func logAckReceived(recordingID: UUID, sha256Match: Bool, fileSizeMatch: Bool) {
        log(recordingID: recordingID, event: .ackReceived, details: [
            "sha256Match": "\(sha256Match)",
            "fileSizeMatch": "\(fileSizeMatch)"
        ])
    }
    
    /// 记录 ACK 失败
    func logAckFail(recordingID: UUID, reason: String) {
        log(recordingID: recordingID, event: .ackFail, details: [
            "reason": reason
        ])
    }
    
    /// 记录重试
    func logRetry(recordingID: UUID, retryCount: Int, nextRetryIn: TimeInterval) {
        log(recordingID: recordingID, event: .retry, details: [
            "retryCount": "\(retryCount)",
            "nextRetryIn": String(format: "%.0fs", nextRetryIn)
        ])
    }
    
    /// 记录永久失败
    func logPermanentFail(recordingID: UUID, reason: String) {
        log(recordingID: recordingID, event: .permanentFail, details: [
            "reason": reason
        ])
    }
    
    /// 记录清理
    func logCleanup(recordingID: UUID, reason: String) {
        log(recordingID: recordingID, event: .cleanup, details: [
            "reason": reason
        ])
    }
    
    // MARK: - 内部方法
    
    private func log(recordingID: UUID, event: SyncLogEvent, details: [String: String]) {
        let entry = SyncLogEntry(recordingID: recordingID, event: event, details: details)
        
        queue.async { [weak self] in
            guard let self = self else { return }
            
            self.store.entries.append(entry)
            
            // 日志滚动
            if self.store.entries.count > SyncLogStore.maxEntries {
                self.store.entries.removeFirst(SyncLogStore.pruneCount)
                print("📋 [SyncLogger] Pruned \(SyncLogStore.pruneCount) old entries")
            }
            
            // 持久化
            self.persist()
            
            // 控制台输出
            let detailsStr = details.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            print("📋 [SyncLog] [\(recordingID.uuidString.prefix(8))] \(event.rawValue) \(detailsStr)")
        }
    }
    
    private func persist() {
        do {
            try storage.writeJSON(store, to: storage.syncLogURL)
        } catch {
            print("❌ [SyncLogger] Failed to persist: \(error)")
        }
    }
    
    // MARK: - 查询
    
    /// 获取指定录音的所有日志
    func logs(for recordingID: UUID) -> [SyncLogEntry] {
        let idString = recordingID.uuidString
        return store.entries.filter { $0.recordingID == idString }
    }
    
    /// 获取最近的日志
    func recentLogs(count: Int = 100) -> [SyncLogEntry] {
        return Array(store.entries.suffix(count))
    }
    
    /// 获取失败统计
    func failureStats() -> (total: Int, byErrorCode: [String: Int]) {
        let failures = store.entries.filter { $0.event == .transferFail }
        var byCode: [String: Int] = [:]
        
        for entry in failures {
            if let code = entry.details["errorCode"] {
                byCode[code, default: 0] += 1
            }
        }
        
        return (failures.count, byCode)
    }
}
