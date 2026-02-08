//
//  MetadataServiceTests.swift
//  HemoryTests
//
//  MetadataService 单元测试 - JSON 编解码、原子写入
//

import XCTest
@testable import Hemory

final class MetadataServiceTests: XCTestCase {
    
    // MARK: - JSON Encoding Tests
    
    func testSessionMetadata_encodesToSnakeCase() throws {
        let metadata = SessionMetadata(
            sessionId: "test123",
            createdAt: ISO8601DateFormatter().date(from: "2026-02-08T14:30:22Z")!,
            deviceSource: "iPhone 15 Pro"
        )
        
        let data = try SessionMetadata.jsonEncoder.encode(metadata)
        let json = String(data: data, encoding: .utf8)!
        
        // 验证 snake_case 字段名
        XCTAssertTrue(json.contains("\"session_id\""))
        XCTAssertTrue(json.contains("\"created_at\""))
        XCTAssertTrue(json.contains("\"sync_status\""))
        XCTAssertTrue(json.contains("\"device_source\""))
        
        // 验证不包含 camelCase
        XCTAssertFalse(json.contains("\"sessionId\""))
        XCTAssertFalse(json.contains("\"createdAt\""))
        XCTAssertFalse(json.contains("\"syncStatus\""))
        XCTAssertFalse(json.contains("\"deviceSource\""))
    }
    
    func testSessionMetadata_encodesISO8601Dates() throws {
        let date = ISO8601DateFormatter().date(from: "2026-02-08T14:30:22Z")!
        let metadata = SessionMetadata(
            sessionId: "test123",
            createdAt: date,
            deviceSource: "iPhone 15 Pro"
        )
        
        let data = try SessionMetadata.jsonEncoder.encode(metadata)
        let json = String(data: data, encoding: .utf8)!
        
        XCTAssertTrue(json.contains("2026-02-08T14:30:22Z"))
    }
    
    func testSessionMetadata_defaultSyncStatusIsLocalOnly() throws {
        let metadata = SessionMetadata(
            sessionId: "test123",
            createdAt: Date(),
            deviceSource: "iPhone 15 Pro"
        )
        
        XCTAssertEqual(metadata.syncStatus, .localOnly)
        
        let data = try SessionMetadata.jsonEncoder.encode(metadata)
        let json = String(data: data, encoding: .utf8)!
        
        XCTAssertTrue(json.contains("\"local_only\""))
    }
    
    // MARK: - JSON Decoding Tests
    
    func testSessionMetadata_decodesFromJSON() throws {
        let json = """
        {
            "session_id": "abc123",
            "created_at": "2026-02-08T14:30:22Z",
            "duration": 3600,
            "title": "Team Meeting",
            "tags": ["work", "project"],
            "sync_status": "synced",
            "device_source": "iPhone 15 Pro",
            "language": "zh-CN",
            "speakers": [
                {
                    "label": "spk_00",
                    "voiceprint_id": "vp_001",
                    "name": "Alice"
                }
            ],
            "audio_files": ["segment_001.m4a"],
            "transcript_file": "transcript.srt"
        }
        """
        
        let data = json.data(using: .utf8)!
        let metadata = try SessionMetadata.jsonDecoder.decode(SessionMetadata.self, from: data)
        
        XCTAssertEqual(metadata.sessionId, "abc123")
        XCTAssertEqual(metadata.duration, 3600)
        XCTAssertEqual(metadata.title, "Team Meeting")
        XCTAssertEqual(metadata.tags, ["work", "project"])
        XCTAssertEqual(metadata.syncStatus, .synced)
        XCTAssertEqual(metadata.deviceSource, "iPhone 15 Pro")
        XCTAssertEqual(metadata.language, "zh-CN")
        XCTAssertEqual(metadata.speakers.count, 1)
        XCTAssertEqual(metadata.speakers.first?.name, "Alice")
        XCTAssertEqual(metadata.audioFiles, ["segment_001.m4a"])
        XCTAssertEqual(metadata.transcriptFile, "transcript.srt")
    }
    
    func testSessionMetadata_decodesAllSyncStatuses() throws {
        let statuses = ["local_only", "syncing", "synced", "conflict"]
        let expected: [SyncStatus] = [.localOnly, .syncing, .synced, .conflict]
        
        for (jsonValue, expectedStatus) in zip(statuses, expected) {
            let json = """
            {
                "session_id": "test",
                "created_at": "2026-02-08T14:30:22Z",
                "duration": 0,
                "tags": [],
                "sync_status": "\(jsonValue)",
                "device_source": "test",
                "language": "zh-CN",
                "speakers": [],
                "audio_files": []
            }
            """
            
            let data = json.data(using: .utf8)!
            let metadata = try SessionMetadata.jsonDecoder.decode(SessionMetadata.self, from: data)
            XCTAssertEqual(metadata.syncStatus, expectedStatus, "Failed for status: \(jsonValue)")
        }
    }
    
    // MARK: - Roundtrip Tests
    
    func testSessionMetadata_roundtripEncodeDecode() throws {
        var metadata = SessionMetadata(
            sessionId: "roundtrip_test",
            createdAt: ISO8601DateFormatter().date(from: "2026-02-08T14:30:22Z")!,
            deviceSource: "iPhone 15 Pro",
            language: "zh-CN"
        )
        metadata.duration = 1800
        metadata.title = "测试会话"
        metadata.tags = ["test", "roundtrip"]
        metadata.syncStatus = .synced
        metadata.speakers = [
            SpeakerInfo(label: "spk_00", voiceprintId: "vp_001", name: "张三")
        ]
        metadata.conflictMetadata = ConflictMetadata(
            lastModifiedAt: ISO8601DateFormatter().date(from: "2026-02-08T15:00:00Z")!,
            lastModifiedDevice: "iPhone 15 Pro",
            conflictDetectedAt: nil,
            conflictingVersions: nil
        )
        
        // Encode
        let data = try SessionMetadata.jsonEncoder.encode(metadata)
        
        // Decode
        let decoded = try SessionMetadata.jsonDecoder.decode(SessionMetadata.self, from: data)
        
        // Verify
        XCTAssertEqual(decoded.sessionId, metadata.sessionId)
        XCTAssertEqual(decoded.duration, metadata.duration)
        XCTAssertEqual(decoded.title, metadata.title)
        XCTAssertEqual(decoded.tags, metadata.tags)
        XCTAssertEqual(decoded.syncStatus, metadata.syncStatus)
        XCTAssertEqual(decoded.deviceSource, metadata.deviceSource)
        XCTAssertEqual(decoded.speakers.count, 1)
        XCTAssertEqual(decoded.speakers.first?.name, "张三")
        XCTAssertNotNil(decoded.conflictMetadata)
        XCTAssertEqual(decoded.conflictMetadata?.lastModifiedDevice, "iPhone 15 Pro")
    }
    
    // MARK: - Conflict Metadata Tests
    
    func testConflictMetadata_encodesCorrectly() throws {
        let conflict = ConflictMetadata(
            lastModifiedAt: ISO8601DateFormatter().date(from: "2026-02-08T15:00:00Z")!,
            lastModifiedDevice: "iPad Pro",
            conflictDetectedAt: ISO8601DateFormatter().date(from: "2026-02-08T15:05:00Z")!,
            conflictingVersions: ["winner:iPhone@2026-02-08T15:00:00Z", "loser:iPad@2026-02-08T14:59:00Z"]
        )
        
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        
        let data = try encoder.encode(conflict)
        let json = String(data: data, encoding: .utf8)!
        
        XCTAssertTrue(json.contains("\"last_modified_at\""))
        XCTAssertTrue(json.contains("\"last_modified_device\""))
        XCTAssertTrue(json.contains("\"conflict_detected_at\""))
        XCTAssertTrue(json.contains("\"conflicting_versions\""))
    }
    
    // MARK: - MetadataError Tests
    
    func testMetadataError_hasLocalizedDescription() {
        let error1 = MetadataError.sessionNotFound("abc123")
        XCTAssertTrue(error1.localizedDescription.contains("abc123"))
        
        let error2 = MetadataError.invalidMetadata("missing field")
        XCTAssertTrue(error2.localizedDescription.contains("missing field"))
    }
}
