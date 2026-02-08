//
//  ConflictResolutionService.swift
//  Hemory
//
//  冲突解决服务 - Last-Write-Wins 策略（初始版本）
//  为后续 CRDT 迁移预留冲突元数据
//

import Foundation
import os.log

actor ConflictResolutionService {
    static let shared = ConflictResolutionService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "ConflictResolution")
    private let metadataService = MetadataService.shared
    
    private init() {}
    
    // MARK: - Conflict Detection
    
    /// 检测两个版本之间是否存在冲突
    func detectConflict(local: SessionMetadata, remote: SessionMetadata) -> ConflictResult {
        guard local.sessionId == remote.sessionId else {
            return .noConflict
        }
        
        // 获取冲突元数据中的最后修改时间
        let localModified = local.conflictMetadata?.lastModifiedAt ?? local.createdAt
        let remoteModified = remote.conflictMetadata?.lastModifiedAt ?? remote.createdAt
        let localDevice = local.conflictMetadata?.lastModifiedDevice ?? local.deviceSource
        let remoteDevice = remote.conflictMetadata?.lastModifiedDevice ?? remote.deviceSource
        
        // 如果来自同一设备且时间相同，无冲突
        if localDevice == remoteDevice && localModified == remoteModified {
            return .noConflict
        }
        
        // 如果时间相同但设备不同，存在冲突
        if localModified == remoteModified && localDevice != remoteDevice {
            return .conflict(local: local, remote: remote)
        }
        
        // 如果本地更新，无冲突（本地已是最新）
        if localModified > remoteModified {
            return .noConflict
        }
        
        // 如果远端更新，需要合并
        if remoteModified > localModified {
            return .remoteNewer(remote: remote)
        }
        
        return .noConflict
    }
    
    // MARK: - Conflict Resolution (Last-Write-Wins)
    
    /// 解决冲突：Last-Write-Wins 策略
    func resolveConflict(local: SessionMetadata, remote: SessionMetadata) async throws -> SessionMetadata {
        let result = detectConflict(local: local, remote: remote)
        
        switch result {
        case .noConflict:
            return local
            
        case .remoteNewer(let remote):
            // 远端更新，采用远端版本
            logger.info("Resolving conflict for \(local.sessionId): remote is newer, adopting remote version")
            var resolved = remote
            resolved.syncStatus = .synced
            resolved.conflictMetadata = ConflictMetadata(
                lastModifiedAt: remote.conflictMetadata?.lastModifiedAt ?? Date(),
                lastModifiedDevice: remote.conflictMetadata?.lastModifiedDevice ?? remote.deviceSource,
                conflictDetectedAt: nil,
                conflictingVersions: nil
            )
            try await metadataService.saveMetadata(resolved)
            return resolved
            
        case .conflict(let local, let remote):
            // 真正的冲突：Last-Write-Wins
            logger.warning("True conflict detected for \(local.sessionId) between devices")
            
            let localModified = local.conflictMetadata?.lastModifiedAt ?? local.createdAt
            let remoteModified = remote.conflictMetadata?.lastModifiedAt ?? remote.createdAt
            
            let winner: SessionMetadata
            let loser: SessionMetadata
            
            if remoteModified >= localModified {
                winner = remote
                loser = local
            } else {
                winner = local
                loser = remote
            }
            
            // 保存获胜版本，记录冲突历史
            var resolved = winner
            resolved.syncStatus = .synced
            
            let winnerDevice = winner.conflictMetadata?.lastModifiedDevice ?? winner.deviceSource
            let loserDevice = loser.conflictMetadata?.lastModifiedDevice ?? loser.deviceSource
            let winnerTime = winner.conflictMetadata.map { ISO8601DateFormatter().string(from: $0.lastModifiedAt) } ?? "unknown"
            let loserTime = loser.conflictMetadata.map { ISO8601DateFormatter().string(from: $0.lastModifiedAt) } ?? "unknown"
            
            resolved.conflictMetadata = ConflictMetadata(
                lastModifiedAt: Date(),
                lastModifiedDevice: winnerDevice,
                conflictDetectedAt: Date(),
                conflictingVersions: [
                    "winner:\(winnerDevice)@\(winnerTime)",
                    "loser:\(loserDevice)@\(loserTime)"
                ]
            )
            
            try await metadataService.saveMetadata(resolved)
            
            logger.info("Conflict resolved for \(local.sessionId): winner=\(winner.deviceSource)")
            return resolved
        }
    }
    
    // MARK: - Batch Conflict Check
    
    /// 批量检查并解决冲突（用于 iCloud 同步后）
    func resolveAllConflicts(localSessions: [SessionMetadata], remoteSessions: [SessionMetadata]) async throws -> [SessionMetadata] {
        var resolved: [SessionMetadata] = []
        
        let remoteMap = Dictionary(uniqueKeysWithValues: remoteSessions.map { ($0.sessionId, $0) })
        
        for local in localSessions {
            if let remote = remoteMap[local.sessionId] {
                let result = try await resolveConflict(local: local, remote: remote)
                resolved.append(result)
            } else {
                resolved.append(local)
            }
        }
        
        // 添加仅存在于远端的会话
        let fileSystemService = FileSystemService.shared
        for remote in remoteSessions where !localSessions.contains(where: { $0.sessionId == remote.sessionId }) {
            // 远端独有的会话：先确保本地目录存在，再保存元数据
            _ = try await fileSystemService.createSessionDirectory(
                sessionId: remote.sessionId,
                createdAt: remote.createdAt
            )
            var newLocal = remote
            newLocal.syncStatus = .synced
            try await metadataService.saveMetadata(newLocal)
            resolved.append(newLocal)
        }
        
        return resolved
    }
    
    // MARK: - Mark Metadata as Modified
    
    /// 标记元数据已被本地修改（更新冲突元数据）
    func markAsModified(sessionId: String, createdAt: Date, deviceSource: String) async throws {
        _ = try await metadataService.updateMetadata(sessionId: sessionId, createdAt: createdAt) { metadata in
            metadata.conflictMetadata = ConflictMetadata(
                lastModifiedAt: Date(),
                lastModifiedDevice: deviceSource,
                conflictDetectedAt: metadata.conflictMetadata?.conflictDetectedAt,
                conflictingVersions: metadata.conflictMetadata?.conflictingVersions
            )
        }
    }
}

// MARK: - Conflict Result

enum ConflictResult {
    case noConflict
    case remoteNewer(remote: SessionMetadata)
    case conflict(local: SessionMetadata, remote: SessionMetadata)
}
