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
    case upload = "Upload"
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
    
    /// 清空指定日期的日志文件（删除后重新写入一条标记）
    func resetLog(for date: Date) {
        let fileURL = localLogFileURL(for: date)
        try? fileManager.removeItem(at: fileURL)
        info(.app, "Log reset by user")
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
        let fileURL = localLogFileURL(for: date)
        guard fileManager.fileExists(atPath: fileURL.path),
              let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return (0, 0, 0)
        }
        defer { try? handle.close() }
        
        // Stream file in 64KB chunks to avoid loading entire log into memory
        let chunkSize = 64 * 1024
        let errorMarker = "[ERROR]".data(using: .utf8)!
        let warnMarker = "[WARN]".data(using: .utf8)!
        let newline = UInt8(0x0A) // \n
        
        var total = 0
        var errors = 0
        var warnings = 0
        var leftover = Data()
        
        while true {
            guard let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            
            var searchData = leftover + chunk
            leftover = Data()
            
            // Find last newline — everything after it is leftover for next chunk
            if let lastNL = searchData.lastIndex(of: newline) {
                leftover = searchData.suffix(from: searchData.index(after: lastNL))
                searchData = searchData.prefix(through: lastNL)
            } else {
                // No newline in chunk — accumulate as leftover
                leftover = searchData
                continue
            }
            
            // Count newlines (= lines)
            for byte in searchData where byte == newline {
                total += 1
            }
            
            // Count error/warning markers using range(of:)
            var searchRange = searchData.startIndex..<searchData.endIndex
            while let range = searchData.range(of: errorMarker, in: searchRange) {
                errors += 1
                searchRange = range.upperBound..<searchData.endIndex
            }
            searchRange = searchData.startIndex..<searchData.endIndex
            while let range = searchData.range(of: warnMarker, in: searchRange) {
                warnings += 1
                searchRange = range.upperBound..<searchData.endIndex
            }
        }
        
        // Process leftover (last line without trailing newline)
        if !leftover.isEmpty {
            total += 1
            if leftover.range(of: errorMarker) != nil { errors += 1 }
            if leftover.range(of: warnMarker) != nil { warnings += 1 }
        }
        
        return (total, errors, warnings)
    }
}

// MARK: - 全局便捷函数

func Log(_ message: String, level: LogLevel = .info, module: LogModule = .app) {
    LogManager.shared.log(level, module: module, message)
}
