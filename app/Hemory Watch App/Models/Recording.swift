//
//  Recording.swift
//  Hemory Watch App
//
//  录音数据模型
//  - 文件命名: yyyyMMDD_HHmmss.m4a (主文件，不带后缀)
//  - 分段命名: yyyyMMDD_HHmmss_01.m4a, yyyyMMDD_HHmmss_02.m4a (后续分段)
//  - 55分钟自动切分
//  - 完整元数据支持
//

import Foundation

// MARK: - Schema Version

let RecordingMetadataSchemaVersion: Int = 1

// MARK: - 录音模型

struct Recording: Identifiable, Codable {
    // MARK: - 核心标识
    let id: UUID                    // recordingID - 唯一主键
    let fileName: String            // 文件名: rec_yyyyMMdd_HHmmss.m4a
    let createdAt: Date             // 录音创建时间
    
    // MARK: - 音频属性
    let duration: TimeInterval      // 时长（秒）
    let sampleRate: Int             // 采样率 (16000)
    let bitRate: Int                // 码率 (48000 bps)
    let codec: String               // 编码器 ("aac-lc" | "he-aac")
    let channels: Int               // 声道数 (1)
    
    // MARK: - 文件属性
    let fileSize: Int64             // 文件大小（字节）
    let crc32: UInt32               // CRC32 校验值
    
    // MARK: - 同步状态
    var syncStatus: SyncStatus      // 同步状态
    var lastSyncAttempt: Date?      // 上次同步尝试时间
    var syncRetryCount: Int         // 同步重试次数
    var syncError: String?          // 同步错误信息
    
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
    
    /// 是否为大文件（>10MB，需要充电优先）
    var isLargeFile: Bool {
        fileSize > 10 * 1024 * 1024
    }
    
    /// 是否可以重试同步
    var canRetrySync: Bool {
        syncRetryCount < 5 && syncStatus != .permanentFailure
    }
    
    /// 基础文件名（不含分段后缀和扩展名）
    /// e.g., "rec_20260122_143000.m4a" -> "rec_20260122_143000"
    /// e.g., "rec_20260122_143000_01.m4a" -> "rec_20260122_143000"
    var baseName: String {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".m4a", with: "")
        let pattern = "_\\d{2}$"
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: nameWithoutExtension, range: NSRange(nameWithoutExtension.startIndex..., in: nameWithoutExtension)) {
            let endIndex = nameWithoutExtension.index(nameWithoutExtension.startIndex, offsetBy: match.range.location)
            return String(nameWithoutExtension[..<endIndex])
        }
        return nameWithoutExtension
    }
    
    /// 是否为分段录音
    var isSegment: Bool {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".m4a", with: "")
        let pattern = "_\\d{2}$"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            return regex.firstMatch(in: nameWithoutExtension, range: NSRange(nameWithoutExtension.startIndex..., in: nameWithoutExtension)) != nil
        }
        return false
    }
    
    /// 分段索引 (0 = 主文件, 1+ = 分段)
    var segmentIndex: Int {
        let nameWithoutExtension = fileName.replacingOccurrences(of: ".m4a", with: "")
        let pattern = "_(\\d{2})$"
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: nameWithoutExtension, range: NSRange(nameWithoutExtension.startIndex..., in: nameWithoutExtension)),
           let range = Range(match.range(at: 1), in: nameWithoutExtension) {
            return Int(nameWithoutExtension[range]) ?? 0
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
        codec: String = "aac-lc",
        channels: Int = 1,
        fileSize: Int64,
        crc32: UInt32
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
        self.syncStatus = .pending
        self.lastSyncAttempt = nil
        self.syncRetryCount = 0
        self.syncError = nil
        self.schemaVersion = RecordingMetadataSchemaVersion
    }
    
    // MARK: - 生成传输元数据
    
    /// 生成用于 WCSession.transferFile 的 metadata
    func transferMetadata() -> [String: Any] {
        return [
            "recordingID": id.uuidString,
            "fileName": fileName,
            "fileSize": fileSize,
            "crc32": crc32,
            "createdAt": createdAt.timeIntervalSince1970,
            "duration": duration,
            "sampleRate": sampleRate,
            "bitRate": bitRate,
            "codec": codec,
            "schemaVersion": schemaVersion
        ]
    }
    
    // MARK: - 静态方法
    
    /// 生成时间戳文件名
    /// segmentIndex = 0: 主文件，不带后缀 (yyyyMMdd_HHmmss.m4a)
    /// segmentIndex > 0: 分段文件，带 _01, _02 后缀 (yyyyMMdd_HHmmss_01.m4a)
    static func generateFileName(from date: Date = Date(), segmentIndex: Int = 0) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let baseName = formatter.string(from: date)
        if segmentIndex == 0 {
            return "\(baseName).m4a"
        } else {
            return "\(baseName)_\(String(format: "%02d", segmentIndex)).m4a"
        }
    }
    
    /// 从基础文件名生成分段文件名
    static func generateSegmentFileName(baseName: String, segmentIndex: Int) -> String {
        if segmentIndex == 0 {
            return "\(baseName).m4a"
        } else {
            return "\(baseName)_\(String(format: "%02d", segmentIndex)).m4a"
        }
    }
}

// MARK: - 同步状态

enum SyncStatus: String, Codable {
    case pending            // 等待同步
    case queued             // 已加入队列
    case transferring       // 传输中
    case waitingAck         // 等待确认
    case synced             // 已同步
    case failed             // 临时失败（可重试）
    case permanentFailure   // 永久失败（文件缺失/多次校验失败）
    
    var displayName: String {
        switch self {
        case .pending: return "待同步"
        case .queued: return "排队中"
        case .transferring: return "传输中"
        case .waitingAck: return "等待确认"
        case .synced: return "已同步"
        case .failed: return "同步失败"
        case .permanentFailure: return "永久失败"
        }
    }
    
    var canSync: Bool {
        switch self {
        case .pending, .failed:
            return true
        default:
            return false
        }
    }
}

// MARK: - ACK 响应模型

struct SyncAckResponse: Codable {
    let recordingID: String         // UUID 字符串
    let sha256: String              // iPhone 计算的 SHA-256
    let fileSize: Int64             // iPhone 接收的文件大小
    let success: Bool               // 是否成功
    let errorMessage: String?       // 错误信息
    
    /// 验证 ACK 是否匹配
    func matches(recording: Recording) -> Bool {
        return recordingID == recording.id.uuidString &&
               fileSize == recording.fileSize &&
               success
    }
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
            // 过滤掉文件不存在的记录
            let validRecordings = store.recordings.filter { recording in
                let fileExists = storage.recordingExists(fileName: recording.fileName)
                if !fileExists {
                    print("⚠️ [RecordingManager] Removing orphaned record (file not found): \(recording.fileName)")
                }
                return fileExists
            }
            recordings = validRecordings.sorted { $0.createdAt > $1.createdAt }
            
            // 如果有记录被清理，保存更新后的列表
            if validRecordings.count < store.recordings.count {
                print("🧹 [RecordingManager] Cleaned \(store.recordings.count - validRecordings.count) orphaned record(s)")
                saveRecordings()
            }
            
            print("📂 [RecordingManager] Loaded \(recordings.count) recordings")
        }
    }
    
    private func saveRecordings() {
        queue.async { [weak self] in
            guard let self = self else { return }
            let store = RecordingListStore(recordings: self.recordings)
            do {
                try self.storage.writeJSON(store, to: self.storage.recordingsListURL)
            } catch {
                print("❌ [RecordingManager] Failed to save: \(error)")
            }
        }
    }
    
    // MARK: - CRUD 操作
    
    /// 添加新录音
    func add(_ recording: Recording) {
        DispatchQueue.main.async {
            self.recordings.insert(recording, at: 0)
            self.saveRecordings()
            print("➕ [RecordingManager] Added recording: \(recording.fileName)")
        }
    }
    
    /// 更新录音
    func update(_ recording: Recording) {
        DispatchQueue.main.async {
            if let index = self.recordings.firstIndex(where: { $0.id == recording.id }) {
                self.recordings[index] = recording
                self.saveRecordings()
            }
        }
    }
    
    /// 删除录音
    func delete(recordingID: UUID) {
        guard let recording = self.recordings.first(where: { $0.id == recordingID }) else { return }
        let fileName = recording.fileName
        
        // 先删除文件
        try? self.storage.deleteRecording(fileName: fileName)
        
        // 再更新列表（在主线程）
        DispatchQueue.main.async {
            self.recordings.removeAll { $0.id == recordingID }
            self.saveRecordings()
            print("🗑️ [RecordingManager] Deleted recording: \(fileName)")
        }
    }
    
    /// 获取录音
    func get(recordingID: UUID) -> Recording? {
        recordings.first { $0.id == recordingID }
    }
    
    // MARK: - 同步状态更新
    
    /// 更新同步状态
    func updateSyncStatus(recordingID: UUID, status: SyncStatus, error: String? = nil) {
        DispatchQueue.main.async {
            guard let index = self.recordings.firstIndex(where: { $0.id == recordingID }) else { return }
            
            self.recordings[index].syncStatus = status
            self.recordings[index].lastSyncAttempt = Date()
            
            if status == .failed {
                self.recordings[index].syncRetryCount += 1
            }
            
            if let error = error {
                self.recordings[index].syncError = error
            }
            
            self.saveRecordings()
        }
    }
    
    /// 标记同步完成
    func markSynced(recordingID: UUID) {
        updateSyncStatus(recordingID: recordingID, status: .synced)
    }
    
    /// 获取待同步的录音
    func pendingRecordings() -> [Recording] {
        recordings.filter { $0.syncStatus.canSync }
    }
}
