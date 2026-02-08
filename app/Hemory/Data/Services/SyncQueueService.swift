//
//  SyncQueueService.swift
//  Hemory
//
//  同步队列服务 - 离线编辑队列，联网后自动同步
//

import Foundation
import os.log

actor SyncQueueService {
    static let shared = SyncQueueService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "SyncQueue")
    private let fileManager = FileManager.default
    
    private var queuePath: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory/cache/sync_queue.json")
    }
    
    private var pendingOperations: [SyncOperation] = []
    private var isProcessing = false
    
    private init() {
        Task {
            await loadQueue()
            await setupNetworkObserver()
        }
    }
    
    // MARK: - Queue Management
    
    /// 添加待同步操作
    func enqueue(_ operation: SyncOperation) async {
        pendingOperations.append(operation)
        await saveQueue()
        
        logger.info("Enqueued sync operation: \(operation.type.rawValue) for \(operation.sessionId)")
        
        // 如果有网络，立即尝试处理
        let connected = await NetworkMonitor.shared.isConnected
        if connected {
            await processQueue()
        }
    }
    
    /// 获取待同步操作数量
    func pendingCount() -> Int {
        return pendingOperations.count
    }
    
    /// 获取所有待同步操作
    func getPendingOperations() -> [SyncOperation] {
        return pendingOperations
    }
    
    // MARK: - Queue Processing
    
    /// 处理同步队列
    func processQueue() async {
        guard !isProcessing else { return }
        
        let connected = await NetworkMonitor.shared.isConnected
        guard connected else {
            logger.debug("Network unavailable, deferring sync")
            return
        }
        
        isProcessing = true
        defer { isProcessing = false }
        
        // 快照当前队列，防止处理期间新入队的操作被覆盖
        let operationsToProcess = pendingOperations
        pendingOperations = []
        
        logger.info("Processing sync queue: \(operationsToProcess.count) operations")
        
        var failedOperations: [SyncOperation] = []
        
        for operation in operationsToProcess {
            do {
                try await processOperation(operation)
                logger.info("Synced: \(operation.type.rawValue) for \(operation.sessionId)")
            } catch {
                logger.error("Sync failed: \(operation.type.rawValue) - \(error.localizedDescription)")
                
                // 增加重试次数
                var updatedOp = operation
                updatedOp.retryCount += 1
                
                // 如果重试次数未超限，重新加入队列
                if updatedOp.retryCount < 3 {
                    failedOperations.append(updatedOp)
                } else {
                    logger.error("Operation exceeded retry limit, discarding: \(operation.id)")
                }
            }
        }
        
        // 合并失败的操作和处理期间新入队的操作
        pendingOperations = failedOperations + pendingOperations
        await saveQueue()
        
        logger.info("Sync queue processed. Remaining: \(self.pendingOperations.count)")
    }
    
    /// 处理单个同步操作
    private func processOperation(_ operation: SyncOperation) async throws {
        switch operation.type {
        case .metadataUpdate:
            try await syncMetadata(operation)
            
        case .audioUpload:
            try await syncAudio(operation)
            
        case .transcriptUpload:
            try await syncTranscript(operation)
            
        case .sessionDelete:
            try await syncDelete(operation)
        }
    }
    
    // MARK: - Sync Implementations
    
    private func syncMetadata(_ operation: SyncOperation) async throws {
        let metadataService = MetadataService.shared
        let iCloudService = iCloudSyncService.shared
        
        guard let metadata = try await metadataService.loadMetadata(
            sessionId: operation.sessionId,
            createdAt: operation.createdAt
        ) else {
            throw SyncError.sessionNotFound
        }
        
        // 获取 iCloud 容器路径（非本地 Documents）
        guard let iCloudDocsURL = await iCloudService.iCloudDocumentsURL() else {
            throw SyncError.iCloudNotAvailable
        }
        
        // 构建 iCloud 容器中的目标路径
        let localSessionDir = await FileSystemService.shared.sessionDirectoryURL(
            sessionId: operation.sessionId,
            createdAt: operation.createdAt
        )
        // 提取相对路径（conversations/YYYY/MM/DD/session_xxx）
        let localBase = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory")
        let relativePath = localSessionDir.path.replacingOccurrences(of: localBase.path + "/", with: "")
        let iCloudSessionDir = iCloudDocsURL.appendingPathComponent(relativePath)
        
        // 确保 iCloud 目标目录存在
        try await iCloudService.coordinatedWrite(at: iCloudSessionDir) { writeURL in
            try FileManager.default.createDirectory(at: writeURL, withIntermediateDirectories: true)
        }
        
        // 使用 NSFileCoordinator 写入 iCloud 容器
        let iCloudMetaURL = iCloudSessionDir.appendingPathComponent("meta.json")
        let data = try SessionMetadata.jsonEncoder.encode(metadata)
        try await iCloudService.writeMetadataFile(data: data, to: iCloudMetaURL)
        
        // 写入成功后，检查文件确实在 iCloud 容器中再标记 .synced
        let syncStatus = iCloudService.getSyncStatus(for: iCloudMetaURL)
        let resolvedStatus: SyncStatus = (syncStatus == .localOnly) ? .syncing : syncStatus
        
        try await metadataService.updateSyncStatus(
            sessionId: operation.sessionId,
            createdAt: operation.createdAt,
            status: resolvedStatus
        )
        
        logger.info("Metadata synced to iCloud container, status: \(resolvedStatus.rawValue)")
    }
    
    private func syncAudio(_ operation: SyncOperation) async throws {
        let iCloudService = iCloudSyncService.shared
        
        guard let iCloudDocsURL = await iCloudService.iCloudDocumentsURL() else {
            throw SyncError.iCloudNotAvailable
        }
        
        let localSessionDir = await FileSystemService.shared.sessionDirectoryURL(
            sessionId: operation.sessionId,
            createdAt: operation.createdAt
        )
        let localAudioDir = localSessionDir.appendingPathComponent("audio")
        
        guard fileManager.fileExists(atPath: localAudioDir.path) else {
            throw SyncError.fileNotFound
        }
        
        // 构建 iCloud 目标路径
        let localBase = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory")
        let relativePath = localSessionDir.path.replacingOccurrences(of: localBase.path + "/", with: "")
        let iCloudAudioDir = iCloudDocsURL.appendingPathComponent(relativePath).appendingPathComponent("audio")
        
        // 确保 iCloud 目标目录存在
        try await iCloudService.coordinatedWrite(at: iCloudAudioDir) { writeURL in
            try FileManager.default.createDirectory(at: writeURL, withIntermediateDirectories: true)
        }
        
        // 复制音频文件到 iCloud 容器
        if let audioFiles = try? fileManager.contentsOfDirectory(at: localAudioDir, includingPropertiesForKeys: nil) {
            for file in audioFiles {
                let destURL = iCloudAudioDir.appendingPathComponent(file.lastPathComponent)
                if !fileManager.fileExists(atPath: destURL.path) {
                    try await iCloudService.coordinatedWrite(at: destURL) { writeURL in
                        try FileManager.default.copyItem(at: file, to: writeURL)
                    }
                }
            }
        }
        
        logger.info("Audio files copied to iCloud container for \(operation.sessionId)")
    }
    
    private func syncTranscript(_ operation: SyncOperation) async throws {
        let iCloudService = iCloudSyncService.shared
        
        guard let iCloudDocsURL = await iCloudService.iCloudDocumentsURL() else {
            throw SyncError.iCloudNotAvailable
        }
        
        let localSessionDir = await FileSystemService.shared.sessionDirectoryURL(
            sessionId: operation.sessionId,
            createdAt: operation.createdAt
        )
        let localTranscriptURL = localSessionDir.appendingPathComponent("transcript/transcript.srt")
        
        guard fileManager.fileExists(atPath: localTranscriptURL.path) else {
            throw SyncError.fileNotFound
        }
        
        // 构建 iCloud 目标路径
        let localBase = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory")
        let relativePath = localSessionDir.path.replacingOccurrences(of: localBase.path + "/", with: "")
        let iCloudTranscriptDir = iCloudDocsURL.appendingPathComponent(relativePath).appendingPathComponent("transcript")
        
        // 确保 iCloud 目标目录存在
        try await iCloudService.coordinatedWrite(at: iCloudTranscriptDir) { writeURL in
            try FileManager.default.createDirectory(at: writeURL, withIntermediateDirectories: true)
        }
        
        // 复制转写文件到 iCloud 容器
        let destURL = iCloudTranscriptDir.appendingPathComponent("transcript.srt")
        if fileManager.fileExists(atPath: destURL.path) {
            try? fileManager.removeItem(at: destURL)
        }
        try await iCloudService.coordinatedWrite(at: destURL) { writeURL in
            try FileManager.default.copyItem(at: localTranscriptURL, to: writeURL)
        }
        
        logger.info("Transcript copied to iCloud container for \(operation.sessionId)")
    }
    
    private func syncDelete(_ operation: SyncOperation) async throws {
        let iCloudService = iCloudSyncService.shared
        
        // 删除本地目录
        let localSessionDir = await FileSystemService.shared.sessionDirectoryURL(
            sessionId: operation.sessionId,
            createdAt: operation.createdAt
        )
        
        if fileManager.fileExists(atPath: localSessionDir.path) {
            try fileManager.removeItem(at: localSessionDir)
        }
        
        // 删除 iCloud 容器中的副本
        if let iCloudDocsURL = await iCloudService.iCloudDocumentsURL() {
            let localBase = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Hemory")
            let relativePath = localSessionDir.path.replacingOccurrences(of: localBase.path + "/", with: "")
            let iCloudSessionDir = iCloudDocsURL.appendingPathComponent(relativePath)
            
            if fileManager.fileExists(atPath: iCloudSessionDir.path) {
                try await iCloudService.coordinatedWrite(at: iCloudSessionDir) { writeURL in
                    try FileManager.default.removeItem(at: writeURL)
                }
                logger.info("Deleted iCloud copy for \(operation.sessionId)")
            }
        }
    }
    
    // MARK: - Persistence
    
    private func saveQueue() async {
        do {
            // 确保父目录存在
            let parentDir = queuePath.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: parentDir.path) {
                try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)
            }
            
            let data = try JSONEncoder().encode(pendingOperations)
            try data.write(to: queuePath, options: .atomic)
        } catch {
            logger.error("Failed to save sync queue: \(error.localizedDescription)")
        }
    }
    
    private func loadQueue() async {
        guard fileManager.fileExists(atPath: queuePath.path) else {
            return
        }
        
        do {
            let data = try Data(contentsOf: queuePath)
            pendingOperations = try JSONDecoder().decode([SyncOperation].self, from: data)
            logger.info("Loaded sync queue: \(self.pendingOperations.count) operations")
        } catch {
            logger.error("Failed to load sync queue: \(error.localizedDescription)")
        }
    }
    
    // MARK: - Network Observer
    
    private func setupNetworkObserver() async {
        NotificationCenter.default.addObserver(
            forName: .networkDidBecomeAvailable,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task {
                await self?.processQueue()
            }
        }
    }
}

// MARK: - Sync Operation

struct SyncOperation: Codable, Identifiable {
    let id: UUID
    let sessionId: String
    let createdAt: Date
    let type: OperationType
    let timestamp: Date
    var retryCount: Int
    
    enum OperationType: String, Codable {
        case metadataUpdate
        case audioUpload
        case transcriptUpload
        case sessionDelete
    }
    
    init(sessionId: String, createdAt: Date, type: OperationType) {
        self.id = UUID()
        self.sessionId = sessionId
        self.createdAt = createdAt
        self.type = type
        self.timestamp = Date()
        self.retryCount = 0
    }
}

// MARK: - Errors

enum SyncError: LocalizedError {
    case sessionNotFound
    case fileNotFound
    case networkUnavailable
    case iCloudNotAvailable
    
    var errorDescription: String? {
        switch self {
        case .sessionNotFound:
            return "Session not found for sync"
        case .fileNotFound:
            return "File not found for sync"
        case .networkUnavailable:
            return "Network unavailable"
        case .iCloudNotAvailable:
            return "iCloud container not available"
        }
    }
}
