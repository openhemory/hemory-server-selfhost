//
//  Recording.swift
//  Hemory Watch App
//
//  录音数据模型
//  - 文件命名: yyyyMMDD_HHmmss.aac (主文件，不带后缀)
//  - 分段命名: yyyyMMDD_HHmmss_01.aac, yyyyMMDD_HHmmss_02.aac (后续分段)
//  - 30分钟自动分段
//  - 完整元数据支持
//

import Foundation

// MARK: - Schema Version

let RecordingMetadataSchemaVersion: Int = 1

// MARK: - 录音模型

struct Recording: Identifiable, Codable {
    // MARK: - 核心标识
    let id: UUID                    // recordingID - 唯一主键
    let fileName: String            // 文件名: yyyyMMdd_HHmmss.aac
    let createdAt: Date             // 录音创建时间
    
    // MARK: - 音频属性
    let duration: TimeInterval      // 时长（秒）
    let sampleRate: Int             // 采样率 (16000)
    let bitRate: Int                // 码率 (48000 bps)
    let codec: String               // 编码器 ("aac-lc-adts")
    let channels: Int               // 声道数 (1)
    
    // MARK: - 文件属性
    let fileSize: Int64             // 文件大小（字节）
    let crc32: UInt32?              // CRC32 校验值（nil 表示计算失败，需后续重算）
    
    // MARK: - 上传状态
    var uploadStatus: UploadStatus  // 上传状态（独立追踪，不依赖队列）
    
    // MARK: - 用户绑定
    var userId: String?             // 录音所属用户（nil = 旧版迁移前的录音）
    
    // MARK: - Schema
    let schemaVersion: Int          // 元数据版本
    
    // MARK: - 计算属性
    
    /// 相对路径
    var relativePath: String {
        "recordings/\(fileName)"
    }
    
    /// 格式化的文件大小
    var formattedFileSize: String {
        if fileSize < 1024 {
            return "\(fileSize) B"
        } else if fileSize < 1024 * 1024 {
            return String(format: "%.1f KB", Double(fileSize) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(fileSize) / (1024.0 * 1024.0))
        }
    }
    
    /// 格式化的时长
    var formattedDuration: String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
    
    /// 是否为大文件（>10MB）
    var isLargeFile: Bool {
        fileSize > 10 * 1024 * 1024
    }
    
    /// 基础文件名（不含分段后缀和扩展名）
    /// e.g., "20260122_143000.aac" -> "20260122_143000"
    /// e.g., "20260122_143000_01.aac" -> "20260122_143000"
    var baseName: String {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".aac", with: "")
            .replacingOccurrences(of: ".m4a", with: "")  // 向后兼容旧文件
        
        // 优化：使用简单字符串操作代替正则表达式
        // 检查最后3个字符是否为 "_数字数字" 格式
        if nameWithoutExtension.count >= 3 {
            let lastThree = nameWithoutExtension.suffix(3)
            if lastThree.first == "_",
               let secondChar = lastThree.dropFirst().first,
               let thirdChar = lastThree.last,
               secondChar.isNumber && thirdChar.isNumber {
                return String(nameWithoutExtension.dropLast(3))
            }
        }
        return nameWithoutExtension
    }
    
    /// 是否为分段录音
    var isSegment: Bool {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".aac", with: "")
            .replacingOccurrences(of: ".m4a", with: "")  // 向后兼容旧文件
        
        // 优化：使用简单字符串操作代替正则表达式
        if nameWithoutExtension.count >= 3 {
            let lastThree = nameWithoutExtension.suffix(3)
            return lastThree.first == "_" && 
                   lastThree.dropFirst().allSatisfy { $0.isNumber }
        }
        return false
    }
    
    /// 分段索引 (0 = 主文件, 1+ = 分段)
    var segmentIndex: Int {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".aac", with: "")
            .replacingOccurrences(of: ".m4a", with: "")  // 向后兼容旧文件
        
        // 优化：使用简单字符串操作代替正则表达式
        if nameWithoutExtension.count >= 3 {
            let lastThree = nameWithoutExtension.suffix(3)
            if lastThree.first == "_" {
                let digits = lastThree.dropFirst()
                if let index = Int(digits) {
                    return index
                }
            }
        }
        return 0
    }
    
    // MARK: - 初始化
    
    init(
        id: UUID = UUID(),
        fileName: String,
        createdAt: Date = Date(),
        duration: TimeInterval,
        sampleRate: Int = 16000,
        bitRate: Int = 48000,
        codec: String = "aac-lc-adts",
        channels: Int = 1,
        fileSize: Int64,
        crc32: UInt32?,
        uploadStatus: UploadStatus = .pending,
        userId: String? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.createdAt = createdAt
        self.duration = duration
        self.sampleRate = sampleRate
        self.bitRate = bitRate
        self.codec = codec
        self.channels = channels
        self.fileSize = fileSize
        self.crc32 = crc32
        self.uploadStatus = uploadStatus
        self.userId = userId
        self.schemaVersion = RecordingMetadataSchemaVersion
    }
    
    // MARK: - Codable (向后兼容)
    
    enum CodingKeys: String, CodingKey {
        case id, fileName, createdAt, duration, sampleRate, bitRate, codec, channels
        case fileSize, crc32, uploadStatus, userId, schemaVersion
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        fileName = try container.decode(String.self, forKey: .fileName)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        duration = try container.decode(TimeInterval.self, forKey: .duration)
        sampleRate = try container.decode(Int.self, forKey: .sampleRate)
        bitRate = try container.decode(Int.self, forKey: .bitRate)
        codec = try container.decode(String.self, forKey: .codec)
        channels = try container.decode(Int.self, forKey: .channels)
        fileSize = try container.decode(Int64.self, forKey: .fileSize)
        crc32 = try container.decodeIfPresent(UInt32.self, forKey: .crc32)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        
        // 向后兼容：旧版 recordings.json 没有 uploadStatus 字段，缺省为 pending
        uploadStatus = try container.decodeIfPresent(UploadStatus.self, forKey: .uploadStatus) ?? .pending
        // 向后兼容：旧版没有 userId 字段
        userId = try container.decodeIfPresent(String.self, forKey: .userId)
    }
    
    // MARK: - 静态方法
    
    /// 生成时间戳文件名
    /// segmentIndex = 0: 主文件，不带后缀 (yyyyMMdd_HHmmss.aac)
    /// segmentIndex > 0: 分段文件，带 _01, _02 后缀 (yyyyMMdd_HHmmss_01.aac)
    static func generateFileName(from date: Date = Date(), segmentIndex: Int = 0) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let baseName = formatter.string(from: date)
        if segmentIndex == 0 {
            return "\(baseName).aac"
        } else {
            return "\(baseName)_\(String(format: "%02d", segmentIndex)).aac"
        }
    }
    
    /// 从基础文件名生成分段文件名
    static func generateSegmentFileName(baseName: String, segmentIndex: Int) -> String {
        if segmentIndex == 0 {
            return "\(baseName).aac"
        } else {
            return "\(baseName)_\(String(format: "%02d", segmentIndex)).aac"
        }
    }
}

// MARK: - Upload Status

enum UploadStatus: String, Codable {
    case pending    // 待上传（已加入队列或等待重试）
    case uploaded   // 已成功上传
    case failed     // 上传失败（超过最大重试次数）
}

// MARK: - 录音列表存储结构

struct RecordingListStore: Codable {
    var recordings: [Recording]
    let schemaVersion: Int
    
    static let currentSchemaVersion = 1
    
    init() {
        self.recordings = []
        self.schemaVersion = Self.currentSchemaVersion
    }
    
    init(recordings: [Recording]) {
        self.recordings = recordings
        self.schemaVersion = Self.currentSchemaVersion
    }
}

// MARK: - 录音管理器

class RecordingManager: ObservableObject {
    static let shared = RecordingManager()
    
    @Published private(set) var recordings: [Recording] = []
    
    private let storage = StorageManager.shared
    private let queue = DispatchQueue(label: "app.hemory.recordingmanager", qos: .utility)
    
    private init() {
        loadRecordings()
    }
    
    // MARK: - 加载与保存
    
    private func loadRecordings() {
        if let store = storage.readJSONSafe(RecordingListStore.self, from: storage.recordingsListURL) {
            // 过滤掉文件不存在或大小为 0 的记录
            let validRecordings = store.recordings.filter { recording in
                let fileExists = storage.recordingExists(fileName: recording.fileName)
                if !fileExists {
                    LogManager.shared.warning(.storage, "RecordingManager: loadRecordings - removing orphaned record (file not found): \(recording.fileName)")
                    return false
                }
                let fileURL = storage.recordingURL(for: recording.fileName)
                let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
                let fileSize = attrs?[.size] as? Int64 ?? 0
                if fileSize == 0 {
                    LogManager.shared.warning(.storage, "RecordingManager: loadRecordings - removing empty file record: \(recording.fileName)")
                    return false
                }
                return true
            }
            recordings = validRecordings.sorted { $0.createdAt > $1.createdAt }
            
            // 如果有记录被清理，保存更新后的列表
            if validRecordings.count < store.recordings.count {
                let cleanedCount = store.recordings.count - validRecordings.count
                LogManager.shared.info(.storage, "RecordingManager: loadRecordings - cleaned \(cleanedCount) orphaned record(s)")
                saveRecordings()
            }
            
            LogManager.shared.info(.storage, "RecordingManager: loadRecordings - loaded \(recordings.count) recordings")
        } else {
            LogManager.shared.info(.storage, "RecordingManager: loadRecordings - no recordings file found or parse failed")
        }
    }
    
    private func saveRecordings() {
        queue.async { [weak self] in
            guard let self = self else { return }
            let store = RecordingListStore(recordings: self.recordings)
            do {
                try self.storage.writeJSON(store, to: self.storage.recordingsListURL)
            } catch {
                LogManager.shared.error(.storage, "RecordingManager: saveRecordings FAILED: \(error.localizedDescription)")
            }
        }
    }
    
    // MARK: - CRUD 操作
    
    /// 添加新录音
    func add(_ recording: Recording) {
        DispatchQueue.main.async {
            self.recordings.insert(recording, at: 0)
            self.saveRecordings()
            LogManager.shared.info(.storage, "RecordingManager: add - \(recording.fileName), duration=\(String(format: "%.1f", recording.duration))s, fileSize=\(recording.fileSize) bytes")
        }
    }
    
    /// 更新录音
    func update(_ recording: Recording) {
        DispatchQueue.main.async {
            if let index = self.recordings.firstIndex(where: { $0.id == recording.id }) {
                self.recordings[index] = recording
                self.saveRecordings()
                LogManager.shared.debug(.storage, "RecordingManager: update - \(recording.fileName)")
            } else {
                LogManager.shared.warning(.storage, "RecordingManager: update - recording not found: \(recording.fileName)")
            }
        }
    }
    
    /// 删除录音
    func delete(recordingID: UUID) {
        guard let recording = self.recordings.first(where: { $0.id == recordingID }) else {
            LogManager.shared.warning(.storage, "RecordingManager: delete - recording not found: \(recordingID)")
            return
        }
        let fileName = recording.fileName
        let baseName = recording.baseName
        let isMainRecording = recording.segmentIndex == 0
        let fileSize = recording.fileSize
        
        LogManager.shared.info(.storage, "RecordingManager: delete - \(fileName) (fileSize=\(fileSize) bytes, isMain=\(isMainRecording), baseName=\(baseName))")
        
        // 先删除文件
        try? self.storage.deleteRecording(fileName: fileName)
        
        // 如果是主录音，删除元数据文件
        if isMainRecording {
            LogManager.shared.info(.storage, "RecordingManager: delete - also deleting metadata for \(baseName)")
            self.storage.deleteMetadata(for: baseName)
        }
        
        // 再更新列表（在主线程）
        DispatchQueue.main.async {
            self.recordings.removeAll { $0.id == recordingID }
            self.saveRecordings()
            LogManager.shared.info(.storage, "RecordingManager: delete SUCCESS - \(fileName), remaining=\(self.recordings.count)")
        }
    }
    
    /// 更新录音的上传状态
    func updateUploadStatus(fileName: String, status: UploadStatus) {
        DispatchQueue.main.async {
            if let index = self.recordings.firstIndex(where: { $0.fileName == fileName }) {
                self.recordings[index].uploadStatus = status
                self.saveRecordings()
                LogManager.shared.info(.network, "📤 [RecordingManager] Upload status for \(fileName): \(status.rawValue)")
            }
        }
    }
    
    /// 批量更新录音的上传状态（避免频繁保存）
    func batchUpdateUploadStatus(_ updates: [(fileName: String, status: UploadStatus)]) {
        guard !updates.isEmpty else { return }
        
        DispatchQueue.main.async {
            var updated = 0
            for (fileName, status) in updates {
                if let index = self.recordings.firstIndex(where: { $0.fileName == fileName }) {
                    // 只有状态真正改变时才更新
                    if self.recordings[index].uploadStatus != status {
                        self.recordings[index].uploadStatus = status
                        updated += 1
                    }
                }
            }
            if updated > 0 {
                // 批量更新后只保存一次，只触发一次 objectWillChange
                self.saveRecordings()
                LogManager.shared.info(.storage, "RecordingManager: batch updated \(updated) upload statuses")
            }
        }
    }
    
    /// 获取录音
    func get(recordingID: UUID) -> Recording? {
        recordings.first { $0.id == recordingID }
    }
    
    /// 将野录音（unassigned）迁移到指定用户
    /// 返回迁移的录音数量
    func migrateUnassignedRecordings(to userId: String) -> Int {
        var migratedCount = 0
        DispatchQueue.main.async {
            for i in 0..<self.recordings.count {
                if self.recordings[i].userId == "unassigned" {
                    self.recordings[i].userId = userId
                    migratedCount += 1
                }
            }
            if migratedCount > 0 {
                self.saveRecordings()
                LogManager.shared.info(.storage, "RecordingManager: migrated \(migratedCount) unassigned recordings to user \(userId.prefix(10))…")
            }
        }
        return migratedCount
    }
}

// MARK: - Recording Session Metadata

/// 录音会话元数据（存储为 {baseName}.json）
struct RecordingSessionMetadata: Codable {
    let schemaVersion: Int
    let sessionId: String           // baseName (e.g., "20260129_143000")
    let sessionStartTime: Date      // 会话开始时间
    var segments: [SegmentMetadata] // 子录音数组
    
    static let currentSchemaVersion = 1
    
    init(sessionId: String, sessionStartTime: Date, segments: [SegmentMetadata] = []) {
        self.schemaVersion = Self.currentSchemaVersion
        self.sessionId = sessionId
        self.sessionStartTime = sessionStartTime
        self.segments = segments
    }
}

/// 子录音元数据
struct SegmentMetadata: Codable {
    let segmentIndex: Int           // 0=主文件, 1+=子录音
    let fileName: String            // 文件名
    let createdAt: Date             // 创建时间
    var duration: Int?              // 时长（秒），录音中为 nil
    var fileSize: Int64?            // 文件大小（字节），录音中为 nil
    var status: SegmentStatus       // 状态
    
    enum SegmentStatus: String, Codable {
        case recording   // 录音中
        case completed   // 已完成
        case interrupted // 中断
    }
}
