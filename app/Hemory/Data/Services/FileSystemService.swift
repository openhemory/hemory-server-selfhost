//
//  FileSystemService.swift
//  Hemory
//
//  Local-First 文件系统服务 - 管理会话目录结构（支持多用户数据隔离）
//

import Foundation
import CryptoKit
import os.log

actor FileSystemService {
    static let shared = FileSystemService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "FileSystem")
    private let fileManager = FileManager.default
    
    /// Hemory 根目录（不含用户隔离）
    private var hemoryRoot: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory")
    }
    
    /// 当前用户的数据根目录（支持多用户隔离）
    /// 第一个用户 / 未登录时返回 Documents/Hemory/users/default/
    /// 后续用户返回 Documents/Hemory/users/<hashed_user_id>/
    var baseDirectory: URL {
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        return hemoryRoot
            .appendingPathComponent("users")
            .appendingPathComponent(dirName)
    }
    
    private init() {
        Task { await setupBaseDirectories() }
    }
    
    // MARK: - Setup
    
    func setupBaseDirectories() {
        let directories = [
            "conversations",
            "voiceprints",
            "cache",
            "temp",
            "timeline",
            "audio"
        ]
        
        for dir in directories {
            let url = baseDirectory.appendingPathComponent(dir)
            do {
                try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            } catch {
                logger.error("Failed to create directory \(dir): \(error.localizedDescription)")
            }
        }
        logger.info("Base directories initialized at: \(self.baseDirectory.path)")
    }
    
    // MARK: - Session Directory Management
    
    /// 创建会话目录结构
    /// - Parameters:
    ///   - sessionId: 会话唯一标识
    ///   - createdAt: 创建时间
    /// - Returns: 会话根目录 URL
    func createSessionDirectory(sessionId: String, createdAt: Date) throws -> URL {
        let sessionDir = sessionDirectoryURL(sessionId: sessionId, createdAt: createdAt)
        
        // 创建主目录
        try fileManager.createDirectory(at: sessionDir, withIntermediateDirectories: true)
        
        // 创建子目录
        let audioDir = sessionDir.appendingPathComponent("audio")
        let transcriptDir = sessionDir.appendingPathComponent("transcript")
        
        try fileManager.createDirectory(at: audioDir, withIntermediateDirectories: false)
        try fileManager.createDirectory(at: transcriptDir, withIntermediateDirectories: false)
        
        logger.info("Created session directory: \(sessionDir.lastPathComponent)")
        return sessionDir
    }
    
    /// 获取会话目录 URL（不创建）
    func sessionDirectoryURL(sessionId: String, createdAt: Date) -> URL {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy/MM/dd"
        dateFormatter.timeZone = TimeZone(identifier: "UTC")
        let datePath = dateFormatter.string(from: createdAt)
        
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "yyyyMMdd_HHmmss"
        timeFormatter.timeZone = TimeZone(identifier: "UTC")
        let timestamp = timeFormatter.string(from: createdAt)
        
        let sessionDirName = "session_\(timestamp)_\(sessionId)"
        
        return baseDirectory
            .appendingPathComponent("conversations")
            .appendingPathComponent(datePath)
            .appendingPathComponent(sessionDirName)
    }
    
    /// 检查会话目录是否存在
    func sessionDirectoryExists(sessionId: String, createdAt: Date) -> Bool {
        let url = sessionDirectoryURL(sessionId: sessionId, createdAt: createdAt)
        return fileManager.fileExists(atPath: url.path)
    }
    
    // MARK: - File Operations
    
    /// 保存音频文件到会话目录
    func saveAudioFile(data: Data, sessionId: String, createdAt: Date, segmentNumber: Int) throws -> URL {
        let sessionDir = sessionDirectoryURL(sessionId: sessionId, createdAt: createdAt)
        let audioDir = sessionDir.appendingPathComponent("audio")
        
        let fileName = String(format: "segment_%03d.m4a", segmentNumber)
        let fileURL = audioDir.appendingPathComponent(fileName)
        
        try data.write(to: fileURL, options: .atomic)
        logger.info("Saved audio segment: \(fileName)")
        return fileURL
    }
    
    /// 移动音频文件到会话目录（从临时位置）
    func moveAudioFile(from sourceURL: URL, sessionId: String, createdAt: Date, segmentNumber: Int) throws -> URL {
        let sessionDir = sessionDirectoryURL(sessionId: sessionId, createdAt: createdAt)
        let audioDir = sessionDir.appendingPathComponent("audio")
        
        let fileName = String(format: "segment_%03d.m4a", segmentNumber)
        let destURL = audioDir.appendingPathComponent(fileName)
        
        if fileManager.fileExists(atPath: destURL.path) {
            try fileManager.removeItem(at: destURL)
        }
        
        try fileManager.moveItem(at: sourceURL, to: destURL)
        logger.info("Moved audio file to: \(fileName)")
        return destURL
    }
    
    /// 保存转写文件（SRT 格式）
    func saveTranscript(content: String, sessionId: String, createdAt: Date) throws -> URL {
        let sessionDir = sessionDirectoryURL(sessionId: sessionId, createdAt: createdAt)
        let transcriptDir = sessionDir.appendingPathComponent("transcript")
        let fileURL = transcriptDir.appendingPathComponent("transcript.srt")
        
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        logger.info("Saved transcript for session: \(sessionId)")
        return fileURL
    }
    
    /// 保存摘要文件（Markdown 格式）
    func saveSummary(content: String, sessionId: String, createdAt: Date) throws -> URL {
        let sessionDir = sessionDirectoryURL(sessionId: sessionId, createdAt: createdAt)
        let fileURL = sessionDir.appendingPathComponent("summary.md")
        
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        logger.info("Saved summary for session: \(sessionId)")
        return fileURL
    }
    
    // MARK: - Directory Listing
    
    /// 列出指定日期的所有会话目录
    func listSessionDirectories(for date: Date) throws -> [URL] {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy/MM/dd"
        dateFormatter.timeZone = TimeZone(identifier: "UTC")
        let datePath = dateFormatter.string(from: date)
        
        let dayDir = baseDirectory
            .appendingPathComponent("conversations")
            .appendingPathComponent(datePath)
        
        guard fileManager.fileExists(atPath: dayDir.path) else {
            return []
        }
        
        let contents = try fileManager.contentsOfDirectory(
            at: dayDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        
        return contents.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
    }
    
    // MARK: - Path Safety
    
    /// 验证路径安全性（防止路径遍历攻击）
    func validatePath(_ path: String) -> Bool {
        // 检测路径遍历
        if path.contains("..") || path.contains("~") {
            logger.warning("Path traversal attempt detected: \(path)")
            return false
        }
        
        // 检测特殊字符（iCloud 不兼容）
        let invalidChars = CharacterSet(charactersIn: ":<>|*?\"\\")
        if path.rangeOfCharacter(from: invalidChars) != nil {
            logger.warning("Invalid characters in path: \(path)")
            return false
        }
        
        return true
    }
    
    // MARK: - Cleanup
    
    /// 清理临时文件
    func cleanupTempFiles() async {
        let tempDir = baseDirectory.appendingPathComponent("temp")
        do {
            try fileManager.removeItem(at: tempDir)
            try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
            logger.info("Temp files cleaned up")
        } catch {
            logger.error("Failed to cleanup temp files: \(error.localizedDescription)")
        }
    }
    
    /// 删除会话目录
    func deleteSessionDirectory(sessionId: String, createdAt: Date) throws {
        let sessionDir = sessionDirectoryURL(sessionId: sessionId, createdAt: createdAt)
        
        guard fileManager.fileExists(atPath: sessionDir.path) else {
            logger.warning("Session directory not found: \(sessionId)")
            return
        }
        
        try fileManager.removeItem(at: sessionDir)
        logger.info("Deleted session directory: \(sessionId)")
    }
}
