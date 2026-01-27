//
//  StorageManagerV2.swift
//  Hemory Watch App
//
//  存储管理器 - 管理录音文件和队列的存储
//  - 使用 Library/Application Support 目录
//  - 设置 NSURLIsExcludedFromBackupKey
//  - 配额管理 (200MB)
//

import Foundation

class StorageManagerV2 {
    static let shared = StorageManagerV2()
    
    // MARK: - 配置
    
    /// Watch 端存储配额 (200 MB)
    let storageQuotaMB: Double = 200
    
    /// 大文件阈值 (10 MB)
    let largeFileThresholdBytes: Int64 = 10 * 1024 * 1024
    
    // MARK: - 目录路径
    
    /// 应用支持目录根路径
    private var appSupportDirectory: URL {
        let paths = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        return paths[0].appendingPathComponent("Hemory", isDirectory: true)
    }
    
    /// 录音文件目录
    var recordingsDirectory: URL {
        appSupportDirectory.appendingPathComponent("recordings", isDirectory: true)
    }
    
    /// 录音列表文件
    var recordingsListURL: URL {
        appSupportDirectory.appendingPathComponent("recordings.json")
    }
    
    /// 同步队列文件
    var syncQueueURL: URL {
        appSupportDirectory.appendingPathComponent("sync_queue.json")
    }
    
    /// 同步日志文件
    var syncLogURL: URL {
        appSupportDirectory.appendingPathComponent("sync_log.json")
    }
    
    // MARK: - 初始化
    
    private init() {
        createDirectoriesIfNeeded()
    }
    
    /// 创建必要的目录
    private func createDirectoriesIfNeeded() {
        let fm = FileManager.default
        
        do {
            // 创建应用支持目录
            if !fm.fileExists(atPath: appSupportDirectory.path) {
                try fm.createDirectory(at: appSupportDirectory, withIntermediateDirectories: true)
                try excludeFromBackup(url: appSupportDirectory)
                print("📁 [Storage] Created app support directory")
            }
            
            // 创建录音目录
            if !fm.fileExists(atPath: recordingsDirectory.path) {
                try fm.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
                try excludeFromBackup(url: recordingsDirectory)
                print("📁 [Storage] Created recordings directory")
            }
        } catch {
            print("❌ [Storage] Failed to create directories: \(error)")
        }
    }
    
    /// 设置 NSURLIsExcludedFromBackupKey
    private func excludeFromBackup(url: URL) throws {
        var mutableURL = url
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try mutableURL.setResourceValues(resourceValues)
    }
    
    // MARK: - 文件操作
    
    /// 获取录音文件的完整路径
    func recordingURL(for recordingID: UUID) -> URL {
        recordingsDirectory.appendingPathComponent("\(recordingID.uuidString).m4a")
    }
    
    /// 获取临时录音文件路径（录音中使用）
    func tempRecordingURL(for recordingID: UUID) -> URL {
        recordingsDirectory.appendingPathComponent("_\(recordingID.uuidString).m4a")
    }
    
    /// 将临时文件重命名为正式文件
    func finalizeRecording(recordingID: UUID) throws {
        let tempURL = tempRecordingURL(for: recordingID)
        let finalURL = recordingURL(for: recordingID)
        
        let fm = FileManager.default
        
        if fm.fileExists(atPath: finalURL.path) {
            try fm.removeItem(at: finalURL)
        }
        
        try fm.moveItem(at: tempURL, to: finalURL)
        try excludeFromBackup(url: finalURL)
        
        print("✅ [Storage] Finalized recording: \(recordingID)")
    }
    
    /// 删除录音文件
    func deleteRecording(recordingID: UUID) throws {
        let url = recordingURL(for: recordingID)
        let fm = FileManager.default
        
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
            print("🗑️ [Storage] Deleted recording: \(recordingID)")
        }
    }
    
    /// 检查录音文件是否存在
    func recordingExists(recordingID: UUID) -> Bool {
        FileManager.default.fileExists(atPath: recordingURL(for: recordingID).path)
    }
    
    /// 获取文件大小
    func fileSize(for recordingID: UUID) -> Int64? {
        let url = recordingURL(for: recordingID)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64 else {
            return nil
        }
        return size
    }
    
    /// 检查是否为大文件
    func isLargeFile(recordingID: UUID) -> Bool {
        guard let size = fileSize(for: recordingID) else { return false }
        return size > largeFileThresholdBytes
    }
    
    // MARK: - 配额 
    /// 获取当前已使用的存储空间 (MB)
    func usedStorageMB() -> Double {
        let fm = FileManager.default
        var totalSize: Int64 = 0
        
        do {
            let files = try fm.contentsOfDirectory(
                at: recordingsDirectory,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            )
            
            for file in files {
                if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    totalSize += Int64(size)
                }
            }
        } catch {     print("❌ [Storage] Failed to calculate used storage: \(error)")
        }
        
        return Double(totalSize) / (1024 * 1024)
    }
    
    /// 获取剩余可用配额 (MB)
    func availableQuotaMB() -> Double {
        return max(0, storageQuotaMB - usedStorageMB())
    }
    
    /// 检查是否超过配额
    func isQuotaExceeded() -> Bool {
        return usedStorageMB() >= storageQuotaMB
    }
    
    /// 检查是否有足够空间录制指定时长（估算）
    /// - Parameter durationMinutes: 预计录制时长（分钟）
    /// - Returns: 是否有足够空间
    func hasSpaceForRecording(durationMinutes: Int) -> Bool {
        // 48kbps AAC 约 360KB/分钟
        let estimatedSizeMB(durationMinutes) * 0.36
        return availableQuotaMB() >= estimatedSizeMB
    }
    
    // MARK: - JSON 持久化（原子写入）
    
    /// 原子写入 JSON 数据
    func writeJSON<T: Encodable>(_ data: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        
        let jsonData = try encoder.encode(data)
        
        // 写入临时文件
        let tempURL = url.appendingPathExtension("tmp")
        try jsonData.write(to: tempURL, options: .atomic)
        
        // 原子重命名
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        try fm.moveItem(at: tempURL, to: url)
    }
    
    /// 读取 JSON 数据
    func readJSON<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
    
    /// 安全读取 JSON（失败返回 nil）
    func readJSONSafe<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        try? readJSON(type, from: url)
    }
}
