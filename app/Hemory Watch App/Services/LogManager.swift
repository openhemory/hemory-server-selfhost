//
//  LogManager.swift
//  Hemory Watch App
//
//  全局日志管理器
//  按日期存储日志文件到本地
//

import Foundation
import WatchKit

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
    
    // 本地日志目录
    private var localLogsDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("logs", isDirectory: true)
    }
    
    private init() {
        dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd"
        
        timestampFormatter = DateFormatter()
        timestampFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        
        createLogsDirectoryIfNeeded()
        cleanupOldLogs()
        
        info(.app, "LogManager initialized (local only)")
    }
    
    // MARK: - 目录管理
    
    private func createLogsDirectoryIfNeeded() {
        if !fileManager.fileExists(atPath: localLogsDirectory.path) {
            try? fileManager.createDirectory(at: localLogsDirectory, withIntermediateDirectories: true)
        }
    }
    
    private func cleanupOldLogs() {
        queue.async { [weak self] in
            guard let self = self else { return }
            
            let calendar = Calendar.current
            let cutoffDate = calendar.date(byAdding: .day, value: -self.maxLogDays, to: Date())!
            
            self.cleanupLogsInDirectory(self.localLogsDirectory, olderThan: cutoffDate)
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
}

// MARK: - 全局便捷函数

func Log(_ message: String, level: LogLevel = .info, module: LogModule = .app) {
    LogManager.shared.log(level, module: module, message)
}
