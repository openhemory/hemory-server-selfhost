//
//  iCloudSyncService.swift
//  Hemory
//
//  iCloud 同步服务 - NSFileCoordinator + NSMetadataQuery
//

import Foundation
import os.log

// MARK: - Sync Monitor (@MainActor, owns NSMetadataQuery)

@MainActor
final class iCloudSyncMonitor {
    private let logger = Logger(subsystem: "app.hemory", category: "iCloudSyncMonitor")
    private var metadataQuery: NSMetadataQuery?
    private var syncStatusCallbacks: [String: @Sendable (SyncStatus) -> Void] = [:]
    
    /// 开始监控 iCloud 同步状态
    func startMonitoring() {
        guard metadataQuery == nil else { return }
        
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K == 'meta.json'", NSMetadataItemFSNameKey)
        
        NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidUpdate,
            object: query,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                self?.handleMetadataQueryUpdate(notification)
            }
        }
        
        NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: query,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                self?.handleMetadataQueryUpdate(notification)
            }
        }
        
        query.start()
        metadataQuery = query
        logger.info("iCloud sync monitoring started")
    }
    
    /// 停止监控
    func stopMonitoring() {
        metadataQuery?.stop()
        metadataQuery = nil
        logger.info("iCloud sync monitoring stopped")
    }
    
    /// 注册同步状态回调
    func registerSyncStatusCallback(for sessionDirName: String, callback: @escaping @Sendable (SyncStatus) -> Void) {
        syncStatusCallbacks[sessionDirName] = callback
    }
    
    /// 取消同步状态回调
    func unregisterSyncStatusCallback(for sessionDirName: String) {
        syncStatusCallbacks.removeValue(forKey: sessionDirName)
    }
    
    /// 处理 NSMetadataQuery 更新
    private func handleMetadataQueryUpdate(_ notification: Notification) {
        guard let query = notification.object as? NSMetadataQuery else { return }
        
        query.disableUpdates()
        defer { query.enableUpdates() }
        
        for i in 0..<query.resultCount {
            guard let item = query.result(at: i) as? NSMetadataItem else { continue }
            guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            
            let status = fileUploadStatus(for: item)
            let sessionPath = url.deletingLastPathComponent().lastPathComponent
            
            logger.debug("Sync status for \(sessionPath): \(status.rawValue)")
            
            if let callback = syncStatusCallbacks[sessionPath] {
                callback(status)
            }
        }
    }
    
    /// 从 NSMetadataItem 解析同步状态
    private func fileUploadStatus(for item: NSMetadataItem) -> SyncStatus {
        if let isUploading = item.value(forAttribute: NSMetadataUbiquitousItemIsUploadingKey) as? Bool,
           isUploading {
            return .syncing
        }
        
        if let isDownloading = item.value(forAttribute: NSMetadataUbiquitousItemIsDownloadingKey) as? Bool,
           isDownloading {
            return .syncing
        }
        
        if let hasConflicts = item.value(forAttribute: NSMetadataUbiquitousItemHasUnresolvedConflictsKey) as? Bool,
           hasConflicts {
            return .conflict
        }
        
        if let uploadStatus = item.value(forAttribute: NSMetadataUbiquitousItemUploadingErrorKey) as? NSError {
            logger.error("Upload error: \(uploadStatus.localizedDescription)")
            return .localOnly
        }
        
        if let isUploaded = item.value(forAttribute: NSMetadataUbiquitousItemIsUploadedKey) as? Bool,
           isUploaded {
            return .synced
        }
        
        return .localOnly
    }
}

// MARK: - iCloud Sync Service (actor, owns file coordination)

actor iCloudSyncService {
    static let shared = iCloudSyncService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "iCloudSync")
    private let fileManager = FileManager.default
    
    private var ubiquityContainerURL: URL?
    
    /// 主线程上的同步监控器（NSMetadataQuery 必须在主线程运行）
    @MainActor
    let monitor = iCloudSyncMonitor()
    
    private init() {
        Task { await checkiCloudAvailability() }
    }
    
    // MARK: - iCloud Availability
    
    /// 检查 iCloud 是否可用
    @discardableResult
    func checkiCloudAvailability() -> Bool {
        ubiquityContainerURL = fileManager.url(forUbiquityContainerIdentifier: "iCloud.app.hemory")
        
        if ubiquityContainerURL != nil {
            logger.info("iCloud is available")
            return true
        } else {
            logger.warning("iCloud is not available - using local storage only")
            return false
        }
    }
    
    /// iCloud 是否可用
    var isAvailable: Bool {
        ubiquityContainerURL != nil
    }
    
    /// 获取 iCloud Documents 目录
    func iCloudDocumentsURL() -> URL? {
        guard let containerURL = ubiquityContainerURL else {
            return nil
        }
        return containerURL.appendingPathComponent("Documents/Hemory")
    }
    
    // MARK: - NSFileCoordinator - Safe File Access
    
    /// 使用 NSFileCoordinator 安全读取文件
    func coordinatedRead<T: Sendable>(at url: URL, accessor: @Sendable (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var result: Result<T, Error>?
        
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
            do {
                let value = try accessor(readURL)
                result = .success(value)
            } catch {
                result = .failure(error)
            }
        }
        
        if let error = coordinatorError {
            throw error
        }
        
        guard let result = result else {
            throw iCloudSyncError.coordinationFailed
        }
        
        return try result.get()
    }
    
    /// 使用 NSFileCoordinator 安全写入文件
    func coordinatedWrite(at url: URL, accessor: @Sendable (URL) throws -> Void) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var writeError: Error?
        
        coordinator.coordinate(writingItemAt: url, options: [], error: &coordinatorError) { writeURL in
            do {
                try accessor(writeURL)
            } catch {
                writeError = error
            }
        }
        
        if let error = coordinatorError {
            throw error
        }
        
        if let error = writeError {
            throw error
        }
    }
    
    /// 使用 NSFileCoordinator 安全移动文件
    func coordinatedMove(from sourceURL: URL, to destURL: URL) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var moveError: Error?
        
        coordinator.coordinate(
            writingItemAt: sourceURL,
            options: .forMoving,
            writingItemAt: destURL,
            options: .forReplacing,
            error: &coordinatorError
        ) { newSourceURL, newDestURL in
            do {
                try self.fileManager.moveItem(at: newSourceURL, to: newDestURL)
            } catch {
                moveError = error
            }
        }
        
        if let error = coordinatorError {
            throw error
        }
        
        if let error = moveError {
            throw error
        }
    }
    
    // MARK: - Metadata Reading with Coordination
    
    /// 安全读取 meta.json（使用 NSFileCoordinator）
    func readMetadataFile(at url: URL) throws -> Data {
        return try coordinatedRead(at: url) { readURL in
            try Data(contentsOf: readURL)
        }
    }
    
    /// 安全写入 meta.json（使用 NSFileCoordinator）
    func writeMetadataFile(data: Data, to url: URL) throws {
        let tempURL = url.deletingLastPathComponent().appendingPathComponent("meta.json.tmp")
        
        try coordinatedWrite(at: tempURL) { writeURL in
            try data.write(to: writeURL, options: .atomic)
        }
        
        try coordinatedMove(from: tempURL, to: url)
        
        logger.info("Wrote metadata file with coordination: \(url.lastPathComponent)")
    }
    
    // MARK: - Directory Setup
    
    /// 设置 iCloud Documents 目录结构
    func setupiCloudDirectories() throws {
        guard let iCloudURL = iCloudDocumentsURL() else {
            throw iCloudSyncError.iCloudNotAvailable
        }
        
        let directories = ["conversations", "voiceprints"]
        
        for dir in directories {
            let dirURL = iCloudURL.appendingPathComponent(dir)
            
            try coordinatedWrite(at: dirURL) { writeURL in
                try FileManager.default.createDirectory(at: writeURL, withIntermediateDirectories: true)
            }
        }
        
        logger.info("iCloud directories setup complete")
    }
    
    // MARK: - Sync Status (non-monitoring, direct query)
    
    /// 获取文件的当前 iCloud 同步状态
    nonisolated func getSyncStatus(for url: URL) -> SyncStatus {
        do {
            let resourceValues = try url.resourceValues(forKeys: [
                .ubiquitousItemIsUploadingKey,
                .ubiquitousItemIsUploadedKey,
                .ubiquitousItemIsDownloadingKey,
                .ubiquitousItemHasUnresolvedConflictsKey
            ])
            
            if resourceValues.ubiquitousItemHasUnresolvedConflicts == true {
                return .conflict
            }
            if resourceValues.ubiquitousItemIsUploading == true || resourceValues.ubiquitousItemIsDownloading == true {
                return .syncing
            }
            if resourceValues.ubiquitousItemIsUploaded == true {
                return .synced
            }
        } catch {
            // Not in iCloud container or other error
        }
        
        return .localOnly
    }
}

// MARK: - Errors

enum iCloudSyncError: LocalizedError {
    case iCloudNotAvailable
    case coordinationFailed
    case syncConflict(String)
    
    var errorDescription: String? {
        switch self {
        case .iCloudNotAvailable:
            return "iCloud is not available. Please sign in to iCloud in Settings."
        case .coordinationFailed:
            return "Failed to coordinate file access with iCloud."
        case .syncConflict(let details):
            return "Sync conflict detected: \(details)"
        }
    }
}
