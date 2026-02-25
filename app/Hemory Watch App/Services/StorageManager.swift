//
//  StorageManager.swift
//  Hemory Watch App
//
//  存储管理器 - 管理录音文件和队列的存储
//  - 使用 Library/Application Support 目录
//  - 设置 NSURLIsExcludedFromBackupKey
//

import Foundation

class StorageManager {
    static let shared = StorageManager()
    
    // MARK: - 配置
    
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
    
    /// 临时文件目录（与录音目录相同，临时文件以 _ 开头）
    var tempDirectory: URL {
        recordingsDirectory
    }
    
    /// 录音列表文件
    var recordingsListURL: URL {
        appSupportDirectory.appendingPathComponent("recordings.json")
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
                LogManager.shared.info(.storage, "StorageManager: created app support directory")
            }
            
            // 创建录音目录
            if !fm.fileExists(atPath: recordingsDirectory.path) {
                try fm.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
                try excludeFromBackup(url: recordingsDirectory)
                LogManager.shared.info(.storage, "StorageManager: created recordings directory")
            }
        } catch {
            LogManager.shared.error(.storage, "StorageManager: failed to create directories: \(error.localizedDescription)")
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
    
    /// 获取录音文件的完整路径（基于文件名）
    func recordingURL(for fileName: String) -> URL {
        recordingsDirectory.appendingPathComponent(fileName)
    }
    
    /// 获取元数据文件路径（基于 baseName）
    func metadataURL(for baseName: String) -> URL {
        recordingsDirectory.appendingPathComponent("\(baseName).json")
    }
    
    /// 获取临时录音文件路径（录音中使用，以 _ 开头）
    func tempRecordingURL(for fileName: String) -> URL {
        recordingsDirectory.appendingPathComponent("_\(fileName)")
    }
    
    /// 将临时文件重命名为正式文件
    func finalizeRecording(fileName: String) throws {
        let tempURL = tempRecordingURL(for: fileName)
        let finalURL = recordingURL(for: fileName)
        
        let fm = FileManager.default
        
        // 检查临时文件是否存在
        guard fm.fileExists(atPath: tempURL.path) else {
            LogManager.shared.error(.storage, "StorageManager: finalizeRecording - temp file not found: \(tempURL.path)")
            throw NSError(domain: "StorageManager", code: 404, userInfo: [NSLocalizedDescriptionKey: "Temp file not found"])
        }
        
        // 获取临时文件大小用于日志
        let tempSize = (try? fm.attributesOfItem(atPath: tempURL.path)[.size] as? Int64) ?? 0
        
        if fm.fileExists(atPath: finalURL.path) {
            LogManager.shared.warning(.storage, "StorageManager: finalizeRecording - removing existing final file: \(finalURL.path)")
            try fm.removeItem(at: finalURL)
        }
        
        LogManager.shared.info(.storage, "StorageManager: finalizeRecording - moving \(fileName) (\(tempSize) bytes) from temp to final")
        try fm.moveItem(at: tempURL, to: finalURL)
        try excludeFromBackup(url: finalURL)
        
        LogManager.shared.info(.storage, "StorageManager: finalizeRecording SUCCESS - \(fileName)")
    }
    
    /// 删除录音文件（基于文件名）
    func deleteRecording(fileName: String) throws {
        let url = recordingURL(for: fileName)
        let fm = FileManager.default
        
        if fm.fileExists(atPath: url.path) {
            // 获取文件大小用于日志
            let fileSize = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
            LogManager.shared.info(.storage, "StorageManager: deleteRecording - deleting \(fileName) (\(fileSize) bytes) at \(url.path)")
            try fm.removeItem(at: url)
            LogManager.shared.info(.storage, "StorageManager: deleteRecording SUCCESS - \(fileName)")
        } else {
            LogManager.shared.warning(.storage, "StorageManager: deleteRecording - file not found: \(fileName) at \(url.path)")
        }
    }
    
    /// 检查录音文件是否存在
    func recordingExists(fileName: String) -> Bool {
        FileManager.default.fileExists(atPath: recordingURL(for: fileName).path)
    }
    
    /// 获取文件大小（基于文件名）
    func fileSize(for fileName: String) -> Int64? {
        let url = recordingURL(for: fileName)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64 else {
            return nil
        }
        return size
    }
    
    /// 检查是否为大文件
    func isLargeFile(fileName: String) -> Bool {
        guard let size = fileSize(for: fileName) else { return false }
        return size > largeFileThresholdBytes
    }
    
    // MARK: - 存储统计
    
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
        } catch {
            LogManager.shared.error(.storage, "StorageManager: failed to calculate used storage: \(error.localizedDescription)")
        }
        
        return Double(totalSize) / (1024 * 1024)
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
        LogManager.shared.debug(.storage, "StorageManager: writeJSON - writing \(jsonData.count) bytes to temp: \(tempURL.lastPathComponent)")
        try jsonData.write(to: tempURL, options: .atomic)
        
        // 原子重命名
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            LogManager.shared.debug(.storage, "StorageManager: writeJSON - removing existing file: \(url.lastPathComponent)")
            try fm.removeItem(at: url)
        }
        try fm.moveItem(at: tempURL, to: url)
        LogManager.shared.info(.storage, "StorageManager: writeJSON SUCCESS - \(url.lastPathComponent) (\(jsonData.count) bytes)")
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
    
    // MARK: - 录音会话元数据
    
    /// 读取录音会话元数据
    func readMetadata(for baseName: String) -> RecordingSessionMetadata? {
        readJSONSafe(RecordingSessionMetadata.self, from: metadataURL(for: baseName))
    }
    
    /// 写入录音会话元数据
    func writeMetadata(_ metadata: RecordingSessionMetadata) {
        do {
            try writeJSON(metadata, to: metadataURL(for: metadata.sessionId))
            LogManager.shared.info(.storage, "StorageManager: writeMetadata SUCCESS - \(metadata.sessionId).json, segments=\(metadata.segments.count)")
        } catch {
            LogManager.shared.error(.storage, "StorageManager: writeMetadata FAILED - \(metadata.sessionId).json: \(error.localizedDescription)")
        }
    }
    
    /// 删除录音会话元数据文件
    func deleteMetadata(for baseName: String) {
        let url = metadataURL(for: baseName)
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.removeItem(at: url)
                LogManager.shared.info(.storage, "StorageManager: deleteMetadata SUCCESS - \(baseName).json")
            } catch {
                LogManager.shared.error(.storage, "StorageManager: deleteMetadata FAILED - \(baseName).json: \(error.localizedDescription)")
            }
        } else {
            LogManager.shared.debug(.storage, "StorageManager: deleteMetadata - file not found: \(baseName).json")
        }
    }
}
