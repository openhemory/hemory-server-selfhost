//
//  RecordingV2.swift
//  Hemory Watch App
//
//  录音数据模型 v2 - 基于设计决策清单
//  - recordingID(UUID) 为唯一主键
//  - 文件命名: <recordingID>.m4a
//  - 完整元数据支持
//

import Foundation

// MARK: - Schema Version

let RecordingMetadataSchemaVersion: Int = 1

// MARK: - 录音模型 V2

struct RecordingV2: Identifiable, Codable {
    // MARK: - 核心标识
    let id: UUID                    // recordingID - 唯一主键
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
    var syncStatus: SyncStatusV2    // 同步状态
    var lastSyncAttempt: Date?      // 上次同步尝试时间
    var syncRetryCount: Int         // 同步重试次数
    var syncError: String?          // 同步错误信息
    
    // MARK: - Schema
    let schemaVersion: Int          // 元数据版本
    
    // MARK: - 计算属性
    
    /// 文件名: <recordingID>.m4a
    var fileName: String {
        "\(id.uuidString).m4a"
    }
    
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
   canRetrySync: Bool {
        syncRetryCount < 5 && syncStatus != .permanentFailure
    }
    
    // MARK: - 初始化
    
    init(
        id: UUID = UUID(),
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
    func transferMetadata() -> [String: n        return [
            "recordingID": id.uuidString,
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
}

// MARK: - 同步状态

enum SyncStatusV2: String, Codable {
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
            rue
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
    func matches(recording: RecordingV2) -> Bool {
        return recordingID == recording.id.uuidString &&
               fileSize == recording.fileSize &&
               success
    }
}

// MARK: - 录音列表存储结构

struct RecordingListStore: Codable {
    var recordings: [RecordingV2]
    let schemaVersion: Int
    
    static let currentSchemaVersion = 1
    
    init() {
        self.recordings = []
        self.schemaVersion = Self.currentSchemaVersion
    }
    
    init(recordings: [RecordingV2]) {
        self.recordings = recordings
        self.schemaVersion = Self.currentSchemaVersion
    }
}

// MARK: - 录音管理器

class RecordingManagerV2: ObservableObject {
    static let shared = RecordingManagerV2()
    
    @Published private(set) var recordings: [RecordingV2] = []
    
    private let storage = StorageManagerV2.shared
    privatlet queue = DispatchQueue(label: "app.hery.recordingmanager", qos: .utility)
    
    private init() {
        loadRecordings()
    }
    
    // MARK: - 加载与保存
    
    private func loadRecordings() {
        if let store = storage.readJSONSafe(RecordingListStore.self, from: storage.recordingsListURL) {
            recordings = store.recordings.sorted { $0.createdAt > $1.createdAt }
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
    func add(_ recording: RecordingV2) {
        DispatchQueue.main.async {
            self.recordings.insert(recording, at: 0)
            self.saveRecordings()
            print("➕ [RecordingManager] Added recording: \(recording.id)")
        }
    }
    
    /// 更新录音
    func update(_ recording: RecordingV2) {
        DispatchQueue.main.async {
            if let index = self.recordings.firstIndex(where: { $0.id == recording.id }) {
                self.recordings[index] = recording
                self.saveRecordings()
            }
        }
    }
    
    /// 删除录音
    func delete(recordingID: UUID) {
        DispatchQueue.main.async {
            self.recordings.removeAll { $0.id == recordingID }
            self.saveRecordings()
            
            // 删除文件
            try? self.storage.deleteRecording(recordingID: recordingID)
            print("🗑️ [RecordingManager] Delrding: \(recordingID)")
        }
    }
    
    /// 获取录音
    func get(recordingID: UUID) -> RecordingV2? {
        recordings.first { $0.id == recordingID }
    }
    
    // MARK: - 同步状态更新
    
    /// 更新同步状态
    func updateSyncStatus(recordingID: UUID, status: SyncStatusV2, error: String? = nil) {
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
    func pendingRecordings() -> [RecordingV2] {
        recordings.filter { $0.syncStatus.canSync }
    }
}
