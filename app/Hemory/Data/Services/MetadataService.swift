//
//  MetadataService.swift
//  Hemory
//
//  元数据服务 - 读写 meta.json 文件（原子写入）
//

import Foundation
import os.log

actor MetadataService {
    static let shared = MetadataService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "Metadata")
    private let fileManager = FileManager.default
    private let fileSystemService = FileSystemService.shared
    
    private init() {}
    
    // MARK: - Write
    
    /// 保存 meta.json（原子写入：先写临时文件，再 rename）
    func saveMetadata(_ metadata: SessionMetadata) async throws {
        let sessionDir = await fileSystemService.sessionDirectoryURL(
            sessionId: metadata.sessionId,
            createdAt: metadata.createdAt
        )
        
        let metaURL = sessionDir.appendingPathComponent("meta.json")
        let tempURL = sessionDir.appendingPathComponent("meta.json.tmp")
        
        // 编码 JSON
        let data = try SessionMetadata.jsonEncoder.encode(metadata)
        
        // 原子写入：先写 .tmp，再 rename
        try data.write(to: tempURL, options: .atomic)
        
        // 如果目标文件已存在，先删除
        if fileManager.fileExists(atPath: metaURL.path) {
            try fileManager.removeItem(at: metaURL)
        }
        
        try fileManager.moveItem(at: tempURL, to: metaURL)
        
        logger.info("Saved metadata for session: \(metadata.sessionId)")
    }
    
    /// 创建新会话并保存初始 meta.json
    func createSession(sessionId: String, createdAt: Date, deviceSource: String, language: String = "zh-CN") async throws -> SessionMetadata {
        // 创建目录
        _ = try await fileSystemService.createSessionDirectory(
            sessionId: sessionId,
            createdAt: createdAt
        )
        
        // 创建初始元数据
        let metadata = SessionMetadata(
            sessionId: sessionId,
            createdAt: createdAt,
            deviceSource: deviceSource,
            language: language
        )
        
        // 保存 meta.json
        try await saveMetadata(metadata)
        
        logger.info("Created new session: \(sessionId)")
        return metadata
    }
    
    // MARK: - Read
    
    /// 从 meta.json 读取元数据
    func loadMetadata(sessionId: String, createdAt: Date) async throws -> SessionMetadata? {
        let sessionDir = await fileSystemService.sessionDirectoryURL(
            sessionId: sessionId,
            createdAt: createdAt
        )
        
        let metaURL = sessionDir.appendingPathComponent("meta.json")
        
        guard fileManager.fileExists(atPath: metaURL.path) else {
            logger.debug("No meta.json found for session: \(sessionId)")
            return nil
        }
        
        let data = try Data(contentsOf: metaURL)
        let metadata = try SessionMetadata.jsonDecoder.decode(SessionMetadata.self, from: data)
        
        return metadata
    }
    
    /// 从目录 URL 读取元数据
    func loadMetadata(from directoryURL: URL) throws -> SessionMetadata? {
        let metaURL = directoryURL.appendingPathComponent("meta.json")
        
        guard fileManager.fileExists(atPath: metaURL.path) else {
            return nil
        }
        
        let data = try Data(contentsOf: metaURL)
        return try SessionMetadata.jsonDecoder.decode(SessionMetadata.self, from: data)
    }
    
    // MARK: - Update
    
    /// 更新元数据的特定字段
    func updateMetadata(sessionId: String, createdAt: Date, update: (inout SessionMetadata) -> Void) async throws -> SessionMetadata {
        guard var metadata = try await loadMetadata(sessionId: sessionId, createdAt: createdAt) else {
            throw MetadataError.sessionNotFound(sessionId)
        }
        
        update(&metadata)
        try await saveMetadata(metadata)
        
        return metadata
    }
    
    /// 更新同步状态
    func updateSyncStatus(sessionId: String, createdAt: Date, status: SyncStatus) async throws {
        _ = try await updateMetadata(sessionId: sessionId, createdAt: createdAt) { metadata in
            metadata.syncStatus = status
        }
        logger.info("Updated sync status for \(sessionId): \(status.rawValue)")
    }
    
    // MARK: - List
    
    /// 列出指定日期的所有会话元数据
    func listMetadata(for date: Date) async -> [SessionMetadata] {
        guard let directories = try? await fileSystemService.listSessionDirectories(for: date) else {
            return []
        }
        
        var results: [SessionMetadata] = []
        for dir in directories {
            if let metadata = try? loadMetadata(from: dir) {
                results.append(metadata)
            }
        }
        
        return results.sorted { $0.createdAt > $1.createdAt }
    }
    
    // MARK: - Delete
    
    /// 删除会话及其所有数据
    func deleteSession(sessionId: String, createdAt: Date) async throws {
        try await fileSystemService.deleteSessionDirectory(sessionId: sessionId, createdAt: createdAt)
        logger.info("Deleted session: \(sessionId)")
    }
}

// MARK: - Errors

enum MetadataError: LocalizedError {
    case sessionNotFound(String)
    case invalidMetadata(String)
    
    var errorDescription: String? {
        switch self {
        case .sessionNotFound(let id):
            return "Session not found: \(id)"
        case .invalidMetadata(let reason):
            return "Invalid metadata: \(reason)"
        }
    }
}
