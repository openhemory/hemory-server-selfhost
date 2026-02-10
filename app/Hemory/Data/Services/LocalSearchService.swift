//
//  LocalSearchService.swift
//  Hemory
//
//  本地搜索服务 - 基于 SQLite FTS5 的全文搜索索引
//  确保搜索响应 <100ms，不依赖云端
//

import Foundation
import SQLite3
import os.log

actor LocalSearchService {
    static let shared = LocalSearchService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "LocalSearch")
    private let fileManager = FileManager.default
    private var db: OpaquePointer?
    
    private var dbPath: URL {
        // 使用用户隔离目录
        let base = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hemory")
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        return base.appendingPathComponent("users/\(dirName)/cache/search_index.db")
    }
    
    private init() {
        Task { await setupDatabase() }
    }
    
    /// 账号切换时重新初始化：关闭旧 DB，打开新用户目录的 DB
    func reinitialize() {
        if let db = db {
            sqlite3_close(db)
            self.db = nil
        }
        setupDatabase()
    }
    
    // MARK: - Database Setup
    
    private func setupDatabase() {
        let path = dbPath.path
        
        // 确保目录存在
        let dir = dbPath.deletingLastPathComponent()
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            logger.error("Failed to open search index database")
            return
        }
        
        // 启用 WAL 模式
        execute("PRAGMA journal_mode=WAL")
        
        // 创建 FTS5 虚拟表
        execute("""
            CREATE VIRTUAL TABLE IF NOT EXISTS sessions_fts USING fts5(
                session_id UNINDEXED,
                title,
                tags,
                transcript_text,
                speaker_names,
                created_at UNINDEXED,
                tokenize='unicode61'
            )
        """)
        
        // 创建元数据表（记录索引版本）
        execute("""
            CREATE TABLE IF NOT EXISTS index_meta (
                key TEXT PRIMARY KEY,
                value TEXT
            )
        """)
        
        // 设置索引版本
        execute("INSERT OR REPLACE INTO index_meta (key, value) VALUES ('schema_version', '1')")
        
        logger.info("Search index database initialized")
    }
    
    // MARK: - Indexing
    
    /// 索引一个会话
    func indexSession(_ metadata: SessionMetadata, transcriptText: String? = nil) {
        guard db != nil else { return }
        
        // 先删除旧索引（参数化）
        executeParameterized("DELETE FROM sessions_fts WHERE session_id = ?", params: [metadata.sessionId])
        
        let title = metadata.title ?? ""
        let tags = metadata.tags.joined(separator: " ")
        let transcript = transcriptText ?? ""
        let speakers = metadata.speakers.compactMap { $0.name }.joined(separator: " ")
        let createdAt = ISO8601DateFormatter().string(from: metadata.createdAt)
        
        var stmt: OpaquePointer?
        let sql = "INSERT INTO sessions_fts (session_id, title, tags, transcript_text, speaker_names, created_at) VALUES (?, ?, ?, ?, ?, ?)"
        
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            logger.error("Failed to prepare index statement")
            return
        }
        
        defer { sqlite3_finalize(stmt) }
        
        sqlite3_bind_text(stmt, 1, (metadata.sessionId as NSString).utf8String, -1, nil)
        sqlite3_bind_text(stmt, 2, (title as NSString).utf8String, -1, nil)
        sqlite3_bind_text(stmt, 3, (tags as NSString).utf8String, -1, nil)
        sqlite3_bind_text(stmt, 4, (transcript as NSString).utf8String, -1, nil)
        sqlite3_bind_text(stmt, 5, (speakers as NSString).utf8String, -1, nil)
        sqlite3_bind_text(stmt, 6, (createdAt as NSString).utf8String, -1, nil)
        
        if sqlite3_step(stmt) != SQLITE_DONE {
            logger.error("Failed to index session: \(metadata.sessionId)")
        } else {
            logger.debug("Indexed session: \(metadata.sessionId)")
        }
    }
    
    /// 删除会话索引
    func removeSessionIndex(sessionId: String) {
        executeParameterized("DELETE FROM sessions_fts WHERE session_id = ?", params: [sessionId])
    }
    
    // MARK: - Search
    
    /// 全文搜索（<100ms 响应）
    func search(query: String, limit: Int = 50) -> [LocalSearchResult] {
        guard db != nil, !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return []
        }
        
        var results: [LocalSearchResult] = []
        var stmt: OpaquePointer?
        
        // 使用 FTS5 MATCH 语法搜索
        let escapedQuery = query.replacingOccurrences(of: "'", with: "''")
        let sql = """
            SELECT session_id, title, tags, snippet(sessions_fts, 3, '<b>', '</b>', '...', 32), created_at,
                   rank
            FROM sessions_fts
            WHERE sessions_fts MATCH ?
            ORDER BY rank
            LIMIT ?
        """
        
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            logger.error("Failed to prepare search statement")
            return []
        }
        
        defer { sqlite3_finalize(stmt) }
        
        // FTS5 查询语法：支持前缀匹配
        let ftsQuery = escapedQuery.split(separator: " ").map { "\($0)*" }.joined(separator: " ")
        sqlite3_bind_text(stmt, 1, (ftsQuery as NSString).utf8String, -1, nil)
        sqlite3_bind_int(stmt, 2, Int32(limit))
        
        while sqlite3_step(stmt) == SQLITE_ROW {
            let sessionId = String(cString: sqlite3_column_text(stmt, 0))
            let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) }
            let tags = sqlite3_column_text(stmt, 2).map { String(cString: $0) }
            let snippet = sqlite3_column_text(stmt, 3).map { String(cString: $0) }
            let createdAtStr = sqlite3_column_text(stmt, 4).map { String(cString: $0) }
            let rank = sqlite3_column_double(stmt, 5)
            
            let createdAt = createdAtStr.flatMap { ISO8601DateFormatter().date(from: $0) }
            
            results.append(LocalSearchResult(
                sessionId: sessionId,
                title: title,
                tags: tags?.split(separator: " ").map(String.init) ?? [],
                snippet: snippet,
                createdAt: createdAt,
                relevanceScore: rank
            ))
        }
        
        return results
    }
    
    // MARK: - Index Rebuild
    
    /// 从文件系统重建整个搜索索引
    func rebuildIndex() async {
        logger.info("Starting search index rebuild...")
        
        // 清空现有索引
        execute("DELETE FROM sessions_fts")
        
        let metadataService = MetadataService.shared
        
        // 使用 FileSystemService 的 baseDirectory（用户隔离）
        let baseDir = await FileSystemService.shared.baseDirectory
            .appendingPathComponent("conversations")
        
        guard let yearDirs = try? fileManager.contentsOfDirectory(at: baseDir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else {
            logger.warning("No conversations directory found")
            return
        }
        
        var indexedCount = 0
        
        for yearDir in yearDirs {
            guard let monthDirs = try? fileManager.contentsOfDirectory(at: yearDir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { continue }
            
            for monthDir in monthDirs {
                guard let dayDirs = try? fileManager.contentsOfDirectory(at: monthDir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { continue }
                
                for dayDir in dayDirs {
                    guard let sessionDirs = try? fileManager.contentsOfDirectory(at: dayDir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { continue }
                    
                    for sessionDir in sessionDirs {
                        if let metadata = try? await metadataService.loadMetadata(from: sessionDir) {
                            // 尝试读取转写文本
                            let transcriptURL = sessionDir.appendingPathComponent("transcript/transcript.srt")
                            let transcriptText = try? String(contentsOf: transcriptURL, encoding: .utf8)
                            
                            indexSession(metadata, transcriptText: transcriptText)
                            indexedCount += 1
                        }
                    }
                }
            }
        }
        
        logger.info("Search index rebuild complete: \(indexedCount) sessions indexed")
    }
    
    // MARK: - Helpers
    
    private func execute(_ sql: String) {
        guard db != nil else { return }
        
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let error = errMsg.map { String(cString: $0) } ?? "unknown"
            logger.error("SQL error: \(error)")
            sqlite3_free(errMsg)
        }
    }
    
    private func executeParameterized(_ sql: String, params: [String]) {
        guard db != nil else { return }
        
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            logger.error("Failed to prepare statement: \(sql)")
            return
        }
        
        defer { sqlite3_finalize(stmt) }
        
        for (index, param) in params.enumerated() {
            sqlite3_bind_text(stmt, Int32(index + 1), (param as NSString).utf8String, -1, nil)
        }
        
        if sqlite3_step(stmt) != SQLITE_DONE {
            logger.error("Failed to execute parameterized statement")
        }
    }
    
    // MARK: - Cleanup
    
    deinit {
        if let db = db {
            sqlite3_close(db)
        }
    }
}

// MARK: - Search Result

struct LocalSearchResult: Identifiable {
    let sessionId: String
    let title: String?
    let tags: [String]
    let snippet: String?
    let createdAt: Date?
    let relevanceScore: Double
    
    var id: String { sessionId }
}
