//
//  FileSystemServiceTests.swift
//  HemoryTests
//
//  FileSystemService 单元测试
//

import XCTest
@testable import Hemory

final class FileSystemServiceTests: XCTestCase {
    
    var tempDir: URL!
    
    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("HemoryTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }
    
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }
    
    // MARK: - Session Directory Tests
    
    func testSessionDirectoryURL_containsHumanReadableTimestamp() async {
        let service = FileSystemService.shared
        let date = ISO8601DateFormatter().date(from: "2026-02-08T14:30:22Z")!
        
        let url = await service.sessionDirectoryURL(sessionId: "abc123", createdAt: date)
        
        XCTAssertTrue(url.lastPathComponent.contains("session_"))
        XCTAssertTrue(url.lastPathComponent.contains("20260208_"))
        XCTAssertTrue(url.lastPathComponent.contains("abc123"))
    }
    
    func testSessionDirectoryURL_containsDateHierarchy() async {
        let service = FileSystemService.shared
        let date = ISO8601DateFormatter().date(from: "2026-02-08T14:30:22Z")!
        
        let url = await service.sessionDirectoryURL(sessionId: "abc123", createdAt: date)
        let path = url.path
        
        XCTAssertTrue(path.contains("conversations/2026/02/08"))
    }
    
    func testCreateSessionDirectory_createsSubdirectories() async throws {
        let service = FileSystemService.shared
        let date = Date()
        let sessionId = "test_\(UUID().uuidString.prefix(8))"
        
        let sessionDir = try await service.createSessionDirectory(sessionId: sessionId, createdAt: date)
        
        // 验证主目录存在
        XCTAssertTrue(FileManager.default.fileExists(atPath: sessionDir.path))
        
        // 验证子目录存在
        let audioDir = sessionDir.appendingPathComponent("audio")
        let transcriptDir = sessionDir.appendingPathComponent("transcript")
        XCTAssertTrue(FileManager.default.fileExists(atPath: audioDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: transcriptDir.path))
        
        // 清理
        try? await service.deleteSessionDirectory(sessionId: sessionId, createdAt: date)
    }
    
    func testSessionDirectoryExists_returnsFalseForNonExistent() async {
        let service = FileSystemService.shared
        let exists = await service.sessionDirectoryExists(sessionId: "nonexistent", createdAt: Date())
        XCTAssertFalse(exists)
    }
    
    // MARK: - Path Safety Tests
    
    func testValidatePath_rejectsPathTraversal() async {
        let service = FileSystemService.shared
        
        XCTAssertFalse(await service.validatePath("../../../etc/passwd"))
        XCTAssertFalse(await service.validatePath("sessions/../../../secret"))
        XCTAssertFalse(await service.validatePath("~/Documents"))
    }
    
    func testValidatePath_rejectsSpecialCharacters() async {
        let service = FileSystemService.shared
        
        XCTAssertFalse(await service.validatePath("file:name"))
        XCTAssertFalse(await service.validatePath("file<name>"))
        XCTAssertFalse(await service.validatePath("file|name"))
        XCTAssertFalse(await service.validatePath("file*name"))
        XCTAssertFalse(await service.validatePath("file?name"))
        XCTAssertFalse(await service.validatePath("file\"name"))
        XCTAssertFalse(await service.validatePath("file\\name"))
    }
    
    func testValidatePath_acceptsValidPaths() async {
        let service = FileSystemService.shared
        
        XCTAssertTrue(await service.validatePath("session_20260208_143022_abc123"))
        XCTAssertTrue(await service.validatePath("conversations/2026/02/08"))
        XCTAssertTrue(await service.validatePath("segment_001.m4a"))
        XCTAssertTrue(await service.validatePath("meta.json"))
    }
    
    // MARK: - File Operations Tests
    
    func testSaveTranscript_writesFileCorrectly() async throws {
        let service = FileSystemService.shared
        let date = Date()
        let sessionId = "test_\(UUID().uuidString.prefix(8))"
        
        // 创建目录
        _ = try await service.createSessionDirectory(sessionId: sessionId, createdAt: date)
        
        // 保存转写
        let srtContent = """
        1
        00:00:00,000 --> 00:00:05,000
        Hello, this is a test transcript.
        """
        let fileURL = try await service.saveTranscript(content: srtContent, sessionId: sessionId, createdAt: date)
        
        // 验证文件存在且内容正确
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        let readContent = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(readContent, srtContent)
        
        // 清理
        try? await service.deleteSessionDirectory(sessionId: sessionId, createdAt: date)
    }
    
    func testSaveSummary_writesMarkdownFile() async throws {
        let service = FileSystemService.shared
        let date = Date()
        let sessionId = "test_\(UUID().uuidString.prefix(8))"
        
        _ = try await service.createSessionDirectory(sessionId: sessionId, createdAt: date)
        
        let summaryContent = "# Meeting Summary\n\n- Discussed project timeline\n- Agreed on next steps"
        let fileURL = try await service.saveSummary(content: summaryContent, sessionId: sessionId, createdAt: date)
        
        XCTAssertTrue(fileURL.lastPathComponent == "summary.md")
        let readContent = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(readContent, summaryContent)
        
        // 清理
        try? await service.deleteSessionDirectory(sessionId: sessionId, createdAt: date)
    }
    
    // MARK: - iCloud Compatibility Tests
    
    func testDirectoryNaming_noSpecialCharacters() async {
        let service = FileSystemService.shared
        let date = Date()
        
        let url = await service.sessionDirectoryURL(sessionId: "abc123", createdAt: date)
        let dirName = url.lastPathComponent
        
        // 验证目录名不包含 iCloud 不兼容字符
        let invalidChars = CharacterSet(charactersIn: ":<>|*?\"\\")
        XCTAssertNil(dirName.rangeOfCharacter(from: invalidChars))
    }
    
    func testDirectoryDepth_maxFourLevels() async {
        let service = FileSystemService.shared
        let date = Date()
        
        let url = await service.sessionDirectoryURL(sessionId: "abc123", createdAt: date)
        let path = url.path
        
        // 从 conversations/ 开始计算层级
        if let range = path.range(of: "conversations/") {
            let relativePath = String(path[range.lowerBound...])
            let components = relativePath.split(separator: "/")
            // conversations/YYYY/MM/DD/session_xxx = 5 components
            XCTAssertLessThanOrEqual(components.count, 5)
        }
    }
}
