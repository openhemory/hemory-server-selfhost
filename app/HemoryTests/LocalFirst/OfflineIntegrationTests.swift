//
//  OfflineIntegrationTests.swift
//  HemoryTests
//
//  离线场景集成测试
//  注意：部分测试需要在真机上运行（iCloud、网络切换）
//

import XCTest
@testable import Hemory

final class OfflineIntegrationTests: XCTestCase {
    
    // MARK: - Offline Recording
    
    func testOfflineRecording_savesLocally() async throws {
        // 模拟离线状态下创建会话
        let metadataService = MetadataService.shared
        let sessionId = "offline_test_\(UUID().uuidString.prefix(8))"
        let date = Date()
        
        // 创建会话（不依赖网络）
        let metadata = try await metadataService.createSession(
            sessionId: sessionId,
            createdAt: date,
            deviceSource: "iPhone Test",
            language: "zh-CN"
        )
        
        XCTAssertEqual(metadata.sessionId, sessionId)
        XCTAssertEqual(metadata.syncStatus, .localOnly)
        
        // 验证可以读回
        let loaded = try await metadataService.loadMetadata(sessionId: sessionId, createdAt: date)
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.sessionId, sessionId)
        
        // 清理
        try await metadataService.deleteSession(sessionId: sessionId, createdAt: date)
    }
    
    // MARK: - Offline View History
    
    func testOfflineViewHistory_loadsFromLocal() async throws {
        let metadataService = MetadataService.shared
        let date = Date()
        
        // 创建多个会话
        let ids = ["hist_1", "hist_2", "hist_3"]
        for id in ids {
            _ = try await metadataService.createSession(
                sessionId: id,
                createdAt: date,
                deviceSource: "iPhone Test"
            )
        }
        
        // 列出会话（不依赖网络）
        let sessions = await metadataService.listMetadata(for: date)
        
        XCTAssertGreaterThanOrEqual(sessions.count, 3)
        for id in ids {
            XCTAssertTrue(sessions.contains(where: { $0.sessionId == id }))
        }
        
        // 清理
        for id in ids {
            try await metadataService.deleteSession(sessionId: id, createdAt: date)
        }
    }
    
    // MARK: - Offline Edit
    
    func testOfflineEdit_savesLocallyAndQueuesSync() async throws {
        let metadataService = MetadataService.shared
        let syncQueue = SyncQueueService.shared
        let sessionId = "edit_test_\(UUID().uuidString.prefix(8))"
        let date = Date()
        
        // 创建会话
        _ = try await metadataService.createSession(
            sessionId: sessionId,
            createdAt: date,
            deviceSource: "iPhone Test"
        )
        
        // 编辑元数据
        let updated = try await metadataService.updateMetadata(
            sessionId: sessionId,
            createdAt: date
        ) { metadata in
            metadata.title = "Updated Title"
            metadata.tags = ["edited", "offline"]
        }
        
        XCTAssertEqual(updated.title, "Updated Title")
        XCTAssertEqual(updated.tags, ["edited", "offline"])
        
        // 加入同步队列
        await syncQueue.enqueue(SyncOperation(
            sessionId: sessionId,
            createdAt: date,
            type: .metadataUpdate
        ))
        
        let pendingCount = await syncQueue.pendingCount()
        XCTAssertGreaterThanOrEqual(pendingCount, 1)
        
        // 清理
        try await metadataService.deleteSession(sessionId: sessionId, createdAt: date)
    }
    
    // MARK: - Offline Search
    
    func testOfflineSearch_usesLocalIndex() async throws {
        let searchService = LocalSearchService.shared
        let metadataService = MetadataService.shared
        let sessionId = "search_test_\(UUID().uuidString.prefix(8))"
        let date = Date()
        
        // 创建会话
        var metadata = try await metadataService.createSession(
            sessionId: sessionId,
            createdAt: date,
            deviceSource: "iPhone Test"
        )
        metadata.title = "Important Meeting About Project Alpha"
        try await metadataService.saveMetadata(metadata)
        
        // 索引会话
        await searchService.indexSession(metadata, transcriptText: "We discussed the project timeline and budget")
        
        // 搜索（不依赖网络）
        let results = await searchService.search(query: "project")
        
        XCTAssertTrue(results.contains(where: { $0.sessionId == sessionId }))
        
        // 清理
        await searchService.removeSessionIndex(sessionId: sessionId)
        try await metadataService.deleteSession(sessionId: sessionId, createdAt: date)
    }
    
    // MARK: - Network Feature Availability
    
    func testFeatureAvailability_coreFeatures_alwaysAvailable() async {
        let monitor = await NetworkMonitor.shared
        
        // 核心功能始终可用（不论网络状态）
        let coreFeatures: [NetworkFeature] = [
            .recording, .playback, .viewHistory, .search, .editMetadata
        ]
        
        for feature in coreFeatures {
            let status = await monitor.featureAvailability(feature)
            XCTAssertTrue(status.isAvailable, "Feature \(feature) should always be available")
        }
    }
    
    // MARK: - Data Format Tests (Open Standards)
    
    func testDataExport_metadataIsStandardJSON() async throws {
        let metadata = SessionMetadata(
            sessionId: "export_test",
            createdAt: Date(),
            deviceSource: "iPhone Test"
        )
        
        let data = try SessionMetadata.jsonEncoder.encode(metadata)
        
        // 验证是有效的 JSON
        let jsonObject = try JSONSerialization.jsonObject(with: data)
        XCTAssertTrue(jsonObject is [String: Any])
        
        // 验证可被标准工具解析
        let dict = jsonObject as! [String: Any]
        XCTAssertNotNil(dict["session_id"])
        XCTAssertNotNil(dict["created_at"])
        XCTAssertNotNil(dict["device_source"])
    }
    
    func testDataExport_transcriptIsSRT() async throws {
        let service = FileSystemService.shared
        let sessionId = "srt_test_\(UUID().uuidString.prefix(8))"
        let date = Date()
        
        _ = try await service.createSessionDirectory(sessionId: sessionId, createdAt: date)
        
        let srtContent = """
        1
        00:00:00,000 --> 00:00:05,000
        Hello, this is a test.
        
        2
        00:00:05,000 --> 00:00:10,000
        This is the second subtitle.
        """
        
        let fileURL = try await service.saveTranscript(content: srtContent, sessionId: sessionId, createdAt: date)
        
        // 验证是 .srt 文件
        XCTAssertEqual(fileURL.pathExtension, "srt")
        
        // 验证内容可被标准工具解析
        let content = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(content.contains("-->"))
        
        // 清理
        try? await service.deleteSessionDirectory(sessionId: sessionId, createdAt: date)
    }
}
