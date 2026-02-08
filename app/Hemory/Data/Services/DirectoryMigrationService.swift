//
//  DirectoryMigrationService.swift
//  Hemory
//
//  目录命名迁移服务 - 从旧格式迁移到新格式
//  旧格式: yyyy-MM-dd'T'HH-mm-ss (本地时区)
//  新格式: session_yyyyMMdd_HHmmss_{id} (UTC)
//

import Foundation
import os.log

actor DirectoryMigrationService {
    static let shared = DirectoryMigrationService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "DirectoryMigration")
    private let fileManager = FileManager.default
    private let migrationFlagKey = "DirectoryMigrationCompleted_v1"
    
    private init() {}
    
    // MARK: - Migration Check
    
    /// 检查并执行迁移（如果需要）
    func migrateIfNeeded() async throws {
        guard !isMigrationCompleted() else {
            logger.info("Directory migration already completed")
            return
        }
        
        logger.info("Starting directory migration...")
        
        let conversationsDir = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory/conversations")
        
        guard fileManager.fileExists(atPath: conversationsDir.path) else {
            // 没有旧数据，标记迁移完成
            markMigrationCompleted()
            return
        }
        
        var migratedCount = 0
        var failedCount = 0
        var skippedCount = 0
        var unresolvedCount = 0
        
        // 遍历所有年份目录
        guard let yearDirs = try? fileManager.contentsOfDirectory(
            at: conversationsDir,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        ) else {
            // 无法读取目录，可能是 I/O 错误或目录不存在
            // 如果是 I/O 错误，不应标记完成
            if fileManager.fileExists(atPath: conversationsDir.path) {
                logger.error("Failed to read conversations directory, will retry on next launch")
                return
            } else {
                // 目录不存在，说明是全新安装，标记完成
                logger.info("No conversations directory found, marking migration complete")
                markMigrationCompleted()
                return
            }
        }
        
        for yearDir in yearDirs {
            guard let monthDirs = try? fileManager.contentsOfDirectory(
                at: yearDir,
                includingPropertiesForKeys: nil,
                options: .skipsHiddenFiles
            ) else { continue }
            
            for monthDir in monthDirs {
                guard let dayDirs = try? fileManager.contentsOfDirectory(
                    at: monthDir,
                    includingPropertiesForKeys: nil,
                    options: .skipsHiddenFiles
                ) else { continue }
                
                for dayDir in dayDirs {
                    guard let sessionDirs = try? fileManager.contentsOfDirectory(
                        at: dayDir,
                        includingPropertiesForKeys: nil,
                        options: .skipsHiddenFiles
                    ) else { continue }
                    
                    for oldSessionDir in sessionDirs {
                        do {
                            let result = try await migrateSessionDirectory(oldSessionDir)
                            switch result {
                            case .migrated:
                                migratedCount += 1
                            case .alreadyNewFormat:
                                skippedCount += 1
                            case .unresolved(let reason):
                                logger.warning("Unresolved: \(oldSessionDir.lastPathComponent) - \(reason)")
                                unresolvedCount += 1
                            }
                        } catch {
                            logger.error("Failed to migrate \(oldSessionDir.lastPathComponent): \(error.localizedDescription)")
                            failedCount += 1
                        }
                    }
                }
            }
        }
        
        logger.info("Directory migration complete: \(migratedCount) migrated, \(skippedCount) skipped, \(unresolvedCount) unresolved, \(failedCount) failed")
        
        // 只有在没有失败且没有未解决的目录时才标记完成
        if failedCount == 0 && unresolvedCount == 0 {
            markMigrationCompleted()
        } else {
            logger.warning("Migration incomplete: \(failedCount) failures, \(unresolvedCount) unresolved. Will retry on next launch.")
        }
    }
    
    // MARK: - Session Directory Migration
    
    enum MigrationResult {
        case migrated
        case alreadyNewFormat
        case unresolved(reason: String)
    }
    
    /// 迁移单个会话目录
    private func migrateSessionDirectory(_ oldDir: URL) async throws -> MigrationResult {
        let oldDirName = oldDir.lastPathComponent
        
        // 检查是否已经是新格式（session_开头）
        if oldDirName.hasPrefix("session_") {
            return .alreadyNewFormat
        }
        
        // 尝试解析旧格式目录名
        guard let metadata = try? await loadMetadataFromDirectory(oldDir) else {
            logger.warning("Cannot load metadata from \(oldDirName), marking as unresolved")
            return .unresolved(reason: "meta.json missing or unreadable")
        }
        
        // 使用 UTC 生成新目录名
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "yyyyMMdd_HHmmss"
        timeFormatter.timeZone = TimeZone(identifier: "UTC")
        let timestamp = timeFormatter.string(from: metadata.createdAt)
        
        // 使用 UTC 生成新日期层级
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy/MM/dd"
        dateFormatter.timeZone = TimeZone(identifier: "UTC")
        let newDatePath = dateFormatter.string(from: metadata.createdAt)
        
        let newDirName = "session_\(timestamp)_\(metadata.sessionId)"
        
        // 构建新的完整路径（可能跨日期目录）
        let conversationsDir = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory/conversations")
        let newDateDir = conversationsDir.appendingPathComponent(newDatePath)
        let newDir = newDateDir.appendingPathComponent(newDirName)
        
        // 如果新目录已存在，跳过
        if fileManager.fileExists(atPath: newDir.path) {
            logger.warning("New directory already exists: \(newDirName), marking as unresolved")
            return .unresolved(reason: "target directory already exists")
        }
        
        // 确保新日期目录存在
        try fileManager.createDirectory(at: newDateDir, withIntermediateDirectories: true)
        
        // 移动目录到新位置
        try fileManager.moveItem(at: oldDir, to: newDir)
        logger.info("Migrated: \(oldDir.path) -> \(newDir.path)")
        
        return .migrated
    }
    
    /// 从目录加载 meta.json
    private func loadMetadataFromDirectory(_ dir: URL) async throws -> SessionMetadata {
        let metaURL = dir.appendingPathComponent("meta.json")
        let data = try Data(contentsOf: metaURL)
        return try SessionMetadata.jsonDecoder.decode(SessionMetadata.self, from: data)
    }
    
    // MARK: - Migration Flag
    
    private func isMigrationCompleted() -> Bool {
        return UserDefaults.standard.bool(forKey: migrationFlagKey)
    }
    
    private func markMigrationCompleted() {
        UserDefaults.standard.set(true, forKey: migrationFlagKey)
        logger.info("Directory migration marked as completed")
    }
    
    /// 重置迁移标记（仅用于测试）
    func resetMigrationFlag() {
        UserDefaults.standard.removeObject(forKey: migrationFlagKey)
    }
}
