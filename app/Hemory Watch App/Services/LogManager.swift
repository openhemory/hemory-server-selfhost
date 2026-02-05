//
//  LogManager.swift
//  Hemory Watch App
//
//  全局日志管理器
//  按日期存储日志文件，自动同步到 iCloud Drive
//

import Foundation

// MARK: - 日志级别

enum LogLevel: String, CaseIterable {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
    
    var emoji: String {
        switch self {
        case .debug: return "🔍"
        case .info: return "ℹ️"
        case .warning: return "⚠️"
        case .error: return "❌"
        }
    }
}

// MARK: - 日志模块

enum LogModule: String, CaseIterable {
    case app = "App"
    case recording = "Recording"
    case azure = "Azure"
    case sync = "Sync"
    case storage = "Storage"
    case runtime = "Runtime"
    case network = "Network"
    case icloud = "iCloud"
}

// MARK: - 日志管理器

class LogManager {
    static let shared = LogManager()
    
    private let queue = DispatchQueue(label: "app.hemory.logmanager", qos: .utility)
    private let fileManager = FileManager.default
    private let dateFormatter: DateFormatter
    private let timestampFormatter: DateFormatter
    private let maxLogDays = 7
    private let iCloudContainerID = "iCloud.app.hemory"
    
    // 本地日志目录
    private var localLogsDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("logs", isDirectory: true)
    }
    
    // iCloud 日志目录
    private var iCloudLogsDirectory: URL? {
        guard let containerURL = fileManager.url(forUbiquityContainerIdentifier: iCloudContainerID) else {
            return nil
        }
        return containerURL.appendingPathComponent("Documents/logs", isDirectory: true)
    }
    
    // iCloud 是否可用
    private var isICloudAvailable: Bool {
        return fileManager.ubiquityIdentityToken != nil && iCloudLogsDirectory != nil
    }
    
    private init() {
        dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd"
        
        timestampFormatter = DateFormatter()
        timestampFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        
        // 诊断 iCloud 状态
        let hasToken = fileManager.ubiquityIdentityToken != nil
        let containerURL = fileManager.url(forUbiquityContainerIdentifier: iCloudContainerID)
        print("🔍 [LogManager] iCloud diagnostics:")
        print("   - ubiquityIdentityToken: \(hasToken ? "present" : "nil")")
        print("   - containerURL: \(containerURL?.path ?? "nil")")
        print("   - isICloudAvailable: \(isICloudAvailable)")
        print("   - iCloudLogsDirectory: \(iCloudLogsDirectory?.path ?? "nil")")
        
        createLogsDirectoriesIfNeeded()
        cleanupOldLogs()
        
        // 验证目录创建结果
        print("   - localLogsDirectory exists: \(fileManager.fileExists(atPath: localLogsDirectory.path))")
        if let iCloudDir = iCloudLogsDirectory {
            print("   - iCloudLogsDirectory exists: \(fileManager.fileExists(atPath: iCloudDir.path))")
        }
        
        // 启动时同步本地日志到 iCloud
        syncLocalLogsToICloud()
        
        info(.app, "LogManager initialized, iCloud: \(isICloudAvailable ? "available" : "unavailable")")
    }
    
    // MARK: - 目录管理
    
    private func createLogsDirectoriesIfNeeded() {
        // 创建本地目录
        if !fileManager.fileExists(atPath: localLogsDirectory.path) {
            try? fileManager.createDirectory(at: localLogsDirectory, withIntermediateDirectories: true)
        }
        
        // 创建 iCloud 目录
        if let iCloudDir = iCloudLogsDirectory {
            if !fileManager.fileExists(atPath: iCloudDir.path) {
                try? fileManager.createDirectory(at: iCloudDir, withIntermediateDirectories: true)
            }
        }
    }
    
    private func cleanupOldLogs() {
        queue.async { [weak self] in
            guard let self = self else { return }
            
            let calendar = Calendar.current
            let cutoffDate = calendar.date(byAdding: .day, value: -self.maxLogDays, to: Date())!
            
            // 清理本地日志
            self.cleanupLogsInDirectory(self.localLogsDirectory, olderThan: cutoffDate)
            
            // 清理 iCloud 日志
            if let iCloudDir = self.iCloudLogsDirectory {
                self.cleanupLogsInDirectory(iCloudDir, olderThan: cutoffDate)
            }
        }
    }
    
    private func cleanupLogsInDirectory(_ directory: URL, olderThan cutoffDate: Date) {
        do {
            let files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])
            
            for file in files {
                if let attrs = try? fileManager.attributesOfItem(atPath: file.path),
                   let creationDate = attrs[.creationDate] as? Date,
                   creationDate < cutoffDate {
                    try? fileManager.removeItem(at: file)
                }
            }
        } catch {
            // Ignore errors during cleanup
        }
    }
    
    // MARK: - iCloud 同步
    
    private func syncLocalLogsToICloud() {
        guard isICloudAvailable, let iCloudDir = iCloudLogsDirectory else { return }
        
        queue.async { [weak self] in
            guard let self = self else { return }
            
            do {
                let localFiles = try self.fileManager.contentsOfDirectory(at: self.localLogsDirectory, includingPropertiesForKeys: nil)
                
                for localFile in localFiles where localFile.pathExtension == "log" {
                    let iCloudFile = iCloudDir.appendingPathComponent(localFile.lastPathComponent)
                    
                    // 如果 iCloud 文件不存在或本地文件更新，则复制
                    if !self.fileManager.fileExists(atPath: iCloudFile.path) {
                        try? self.fileManager.copyItem(at: localFile, to: iCloudFile)
                    } else {
                        // 比较修改时间，本地更新则覆盖
                        let localAttrs = try? self.fileManager.attributesOfItem(atPath: localFile.path)
                        let iCloudAttrs = try? self.fileManager.attributesOfItem(atPath: iCloudFile.path)
                        
                        if let localModDate = localAttrs?[.modificationDate] as? Date,
                           let iCloudModDate = iCloudAttrs?[.modificationDate] as? Date,
                           localModDate > iCloudModDate {
                            try? self.fileManager.removeItem(at: iCloudFile)
                            try? self.fileManager.copyItem(at: localFile, to: iCloudFile)
                        }
                    }
                }
            } catch {
                // Ignore sync errors
            }
        }
    }
    
    private func syncFileToICloud(_ localFileURL: URL) {
        guard isICloudAvailable, let iCloudDir = iCloudLogsDirectory else { return }
        
        let iCloudFileURL = iCloudDir.appendingPathComponent(localFileURL.lastPathComponent)
        
        queue.async { [weak self] in
            guard let self = self else { return }
            
            do {
                // 读取本地文件内容
                let content = try String(contentsOf: localFileURL, encoding: .utf8)
                
                // 使用 NSFileCoordinator 安全写入 iCloud
                let coordinator = NSFileCoordinator()
                var error: NSError?
                
                coordinator.coordinate(writingItemAt: iCloudFileURL, options: .forReplacing, error: &error) { url in
                    try? content.write(to: url, atomically: true, encoding: .utf8)
                }
            } catch {
                // Ignore sync errors
            }
        }
    }
    
    // MARK: - 日志文件路径
    
    private func localLogFileURL(for date: Date) -> URL {
        let dateString = dateFormatter.string(from: date)
        return localLogsDirectory.appendingPathComponent("hemory_\(dateString).log")
    }
    
    func getLogFileURL(for date: Date) -> URL? {
        let url = localLogFileURL(for: date)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }
    
    // MARK: - 日志记录
    
    func log(_ level: LogLevel, module: LogModule, _ message: String) {
        let timestamp = timestampFormatter.string(from: Date())
        let logLine = "[\(timestamp)] [\(level.rawValue)] [\(module.rawValue)] \(message)\n"
        
        // 控制台输出
        print("\(level.emoji) [\(module.rawValue)] \(message)")
        
        // 写入文件
        queue.async { [weak self] in
            guard let self = self else { return }
            
            let localFileURL = self.localLogFileURL(for: Date())
            
            do {
                // 写入本地文件
                if self.fileManager.fileExists(atPath: localFileURL.path) {
                    let handle = try FileHandle(forWritingTo: localFileURL)
                    handle.seekToEndOfFile()
                    if let data = logLine.data(using: .utf8) {
                        handle.write(data)
                    }
                    handle.closeFile()
                } else {
                    try logLine.write(to: localFileURL, atomically: true, encoding: .utf8)
                }
                
                // 同步到 iCloud
                self.syncFileToICloud(localFileURL)
                
            } catch {
                print("❌ [LogManager] Failed to write log: \(error)")
            }
        }
    }
    
    // MARK: - 便捷方法
    
    func debug(_ module: LogModule, _ message: String) {
        log(.debug, module: module, message)
    }
    
    func info(_ module: LogModule, _ message: String) {
        log(.info, module: module, message)
    }
    
    func warning(_ module: LogModule, _ message: String) {
        log(.warning, module: module, message)
    }
    
    func error(_ module: LogModule, _ message: String) {
        log(.error, module: module, message)
    }
    
    // MARK: - 日志读取
    
    func getLogContent(for date: Date) -> String? {
        let fileURL = localLogFileURL(for: date)
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
        return try? String(contentsOf: fileURL, encoding: .utf8)
    }
    
    func getAvailableLogDates() -> [Date] {
        var dates: [Date] = []
        
        do {
            let files = try fileManager.contentsOfDirectory(at: localLogsDirectory, includingPropertiesForKeys: nil)
            
            for file in files {
                let name = file.deletingPathExtension().lastPathComponent
                if name.hasPrefix("hemory_") {
                    let dateString = String(name.dropFirst(7))
                    if let date = dateFormatter.date(from: dateString) {
                        dates.append(date)
                    }
                }
            }
        } catch {
            // Ignore errors
        }
        
        return dates.sorted(by: >)
    }
    
    // MARK: - 日志统计
    
    func getLogStats(for date: Date) -> (total: Int, errors: Int, warnings: Int) {
        guard let content = getLogContent(for: date) else {
            return (0, 0, 0)
        }
        
        let lines = content.components(separatedBy: "\n").filter { !$0.isEmpty }
        let errors = lines.filter { $0.contains("[ERROR]") }.count
        let warnings = lines.filter { $0.contains("[WARN]") }.count
        
        return (lines.count, errors, warnings)
    }
    
    // MARK: - 手动同步
    
    /// 通过 WatchConnectivity 将日志发送到 iPhone（iPhone 会上传到 iCloud）
    func forceSync() {
        syncLogsToPhone()
    }
    
    /// 发送今天的日志到 iPhone
    func syncLogsToPhone() {
        guard let content = getLogContent(for: Date()), !content.isEmpty else {
            print("[LogManager] No logs to sync")
            return
        }
        
        WatchSessionManager.shared.sendLogsToPhone(logContent: content, date: Date()) { success in
            if success {
                print("[LogManager] Logs sent to iPhone successfully")
            } else {
                print("[LogManager] Failed to send logs to iPhone")
            }
        }
    }
    
    /// 发送指定日期的日志到 iPhone
    func syncLogsToPhone(for date: Date) {
        guard let content = getLogContent(for: date), !content.isEmpty else {
            print("[LogManager] No logs to sync for \(date)")
            return
        }
        
        WatchSessionManager.shared.sendLogsToPhone(logContent: content, date: date) { success in
            if success {
                print("[LogManager] Logs for \(date) sent to iPhone successfully")
            } else {
                print("[LogManager] Failed to send logs for \(date) to iPhone")
            }
        }
    }
}

// MARK: - 全局便捷函数

func Log(_ message: String, level: LogLevel = .info, module: LogModule = .app) {
    LogManager.shared.log(level, module: module, message)
}
