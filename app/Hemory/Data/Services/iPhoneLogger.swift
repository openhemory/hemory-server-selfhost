//
//  iPhoneLogger.swift
//  Hemory
//
//  iPhone 每日日志系统 — 按天存储，记录后台操作、录音生命周期、分段、上传等
//

import Foundation
import os.log

final class iPhoneLogger {
    static let shared = iPhoneLogger()
    
    private let fm = FileManager.default
    private let queue = DispatchQueue(label: "app.hemory.iphone-logger", qos: .utility)
    private let systemLogger = Logger(subsystem: "app.hemory", category: "iPhoneLogger")
    
    private var cachedDateString: String?
    private var cachedFileHandle: FileHandle?
    
    private var logsDirectory: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("iphone-logs", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private init() {}
    
    // MARK: - Public API
    
    func info(_ message: String, category: String = "General") {
        log(level: "INFO", category: category, message: message)
    }
    
    func warn(_ message: String, category: String = "General") {
        log(level: "WARN", category: category, message: message)
    }
    
    func error(_ message: String, category: String = "General") {
        log(level: "ERROR", category: category, message: message)
    }
    
    func debug(_ message: String, category: String = "General") {
        log(level: "DEBUG", category: category, message: message)
    }
    
    // MARK: - File Access
    
    func logFileURLs() -> [URL] {
        (try? fm.contentsOfDirectory(at: logsDirectory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
            .filter { $0.pathExtension == "log" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }) ?? []
    }
    
    func todayLogURL() -> URL {
        logsDirectory.appendingPathComponent("\(todayDateString()).log")
    }
    
    func deleteLog(at url: URL) {
        try? fm.removeItem(at: url)
        // 如果删除的是当前缓存的日志文件，清除 handle 以便下次写入时重建
        queue.async { [weak self] in
            guard let self = self else { return }
            let deleted = url.lastPathComponent
            if let cached = self.cachedDateString, deleted == "\(cached).log" {
                self.cachedFileHandle?.closeFile()
                self.cachedFileHandle = nil
                self.cachedDateString = nil
            }
        }
    }
    
    // MARK: - Internal
    
    private func log(level: String, category: String, message: String) {
        let timestamp = Self.timestampFormatter.string(from: Date())
        let line = "[\(timestamp)] [\(level)] [\(category)] \(message)\n"
        
        // Also output to system log
        systemLogger.log("\(level, privacy: .public) [\(category, privacy: .public)] \(message, privacy: .public)")
        
        queue.async { [weak self] in
            self?.appendToFile(line)
        }
    }
    
    private func appendToFile(_ line: String) {
        let dateStr = todayDateString()
        
        // Rotate file handle if date changed
        if dateStr != cachedDateString {
            cachedFileHandle?.closeFile()
            cachedFileHandle = nil
            cachedDateString = dateStr
        }
        
        if cachedFileHandle == nil {
            let fileURL = logsDirectory.appendingPathComponent("\(dateStr).log")
            if !fm.fileExists(atPath: fileURL.path) {
                fm.createFile(atPath: fileURL.path, contents: nil)
            }
            cachedFileHandle = FileHandle(forWritingAtPath: fileURL.path)
            cachedFileHandle?.seekToEndOfFile()
        }
        
        if let data = line.data(using: .utf8) {
            cachedFileHandle?.write(data)
        }
    }
    
    private func todayDateString() -> String {
        Self.dateFormatter.string(from: Date())
    }
    
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        return f
    }()
    
    private static let timestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
}
