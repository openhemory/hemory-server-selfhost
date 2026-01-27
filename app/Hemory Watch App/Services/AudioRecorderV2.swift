//
//  AudioRecorderV2.swift
//  Hemory Watch App
//
//  录音服务 v2 - 直接录制 AAC/m4a 格式
//  - m4a 容器 + AAC-LC 编码
//  - 16 kHz 采样率，单声道
//  - 48 kbps constrainedVBR
//

import Foundation
import AVFoundation
import WatchKit

// MARK: - 录音状态

enum RecordingStateV2 {
    case idle
    case preparing
    case recording
    case paused
    case stopping
}

// MARK: - 录音结果

struct RecordingResultV2 {
    let recordingID: UUID
    let fileURL: URL
    let duration: TimeInterval
    let fileSize: Int64
    let crc32: UInt32
    let createdAt: Date
}

// MARK: - 录音服务 V2

class AudioRecorderV2: NSObject, ObservableObject {
    static let shared = AudioRecorderV2()
    
    // MARK: - 发布属性
    
    @Published private(set) var state: RecordingStateV2 = .idle
    @Published private(set) var elapsedTime: TimeInterval = 0
    @Published private(set) var currentLevel: Float = 0
    @Published var errorMessage: String?
    
    // MARK: - 音频配置
    
    private let sampleRate: Double = 16000
    private let channels: Int = 1
    private let bitRate: Int = 48000
    private let codec: String = "aac-lc"
    
    // MARK: - 私有属性
    
    private var audioRecorder: AVAudioRecorder?
    private var currentRecordingID: UUID?
    private var recordingStartTime: Date?
    private var pausedDuration: TimeInterval = 0
    private var pauseStartTime: Date?
    
    private var timer: Timer?
    private var meterTimer: Timer?
    
    private let storage = StorageManagerV2.shared
    
    // MARK: - 初始化
    
    private override init() {
        super.init()
        setupAudioSession()
    }
    
    private func setupAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [])
            print("🎤 [AudioRecorderV2] Audio session configured")
        } catch {
            print("❌ [AudioRecorderV2] Failed to configure audio session: \(error)")
        }
    }
    
    // MARK: - 录音设置
    
    private var recorderSettings: [String: Any] {
        [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: sampleRat           AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: bitRate,
            AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_VariableConstrained,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
    }
    
    // MARK: - 录音控制
    
    /// 开始录音
    func startRecording() async throws -> UUID {
        guard state == .idle else {
            throw RecordingError.alreadyRecording
        }
        
        // 检查配额
        guard !storage.isQuotaExceeded() else {
            throw RecordingError.quotaExceeded
        }
       // 检查麦克风权限
        let hasPermission = await checkMicrophonePermission()
        guard hasPermission else {
            throw RecordingError.permissionDenied
        }
        
        state = .preparing
        
        // 生成录音 ID
        let recordingID = UUID()
        currentRecordingID = recordingID
        
        // 临时文件路径
        let tempURL = storage.tempRecordingURL(for: recordingID)
        
        do {
            // 激活音频会话
            let session = AVAudioSession.sharedInstance()
            try session.setActive(true, options: [])
            
            // 创建录音器
            let recorder = try AVAudioRecorder(url: tempURL, settings: recorderSettings)
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            
            guard recorder.prepareToRecord() else {
                throw RecordingError.prepareFailed
            }
            
            guard recorder.record() else {
                throw RecordingError.startFailed
            }
            
            audioRecorder = recorder
            recordingStartTime = Date()
            pausedDuration = 0
            
            state = .recording
            startTimers()
            
            print("🎙️ [AudioRecorderV2] Started recording: \(recordingID)")
            return recordingID
            
        } catch {
            state = .idle
            currentRecordingID = nil
            throw error
        }
    }
    
    /// 暂停录音
    func pauseRecording() {
        guard state == .recording, let recorder = audioRecorder else { return }
        
        recorder.pause()
        pauseStartTime = Date()
        state = .paused
        stopMeterTimer()
        
        print("⏸️ [AudioRecorderV2] Paused")
    }
    
    /// 恢复录音
    func resumeRecording() {
        guard state == .paused, lrder = audioRecorder else { return }
        
        if let pauseStart = pauseStartTime {
            pausedDuration += Date().timeIntervalSince(pauseStart)
        }
        
        recorder.record()
        state = .recording
        startMeterTimer()
        
        print("▶️ [AudioRecorderV2] Resumed")
    }
    
    /// 停止录音
    func stopRecording() async throws -> RecordingResultV2 {
        guard let recorder = audioRecorder,
              let recordingID = currentRecordingID,
              let startTime = recordingStartTime else {
            throw RecordingError.notRecording
        }
        
state = .stopping
        stopTimers()
        
        // 计算时长
        let duration = Date().timeIntervalSince(startTime) - pausedDuration
        
        // 停止录音
        recorder.stop()
        
        // 等待文件写入完成
        try await Task.sleep(nanoseconds: 100_000_000) // 0.1s
        
        // 重命名为正式文件
        try storage.finalizeRecording(recordingID: recordingID)
        
        let fileURL = storage.recordingURL(for: recordingID)
        
        // 获取文件大小
        guard let fileSize = storage.fileSize(for: recordingID) else {
            throw RecordingError.fileNotFound
        }
        
        // 计算 CRC32
        guard let crc32 = CRC32.calculateSimple(at: fileURL) else {
            throw RecordingError.checksumFailed
        }
        
        // 重置状态
        audioRecorder = nil
        currentRecordingID = nil
        recordingStartTime = nil
        pausedDuration = 0
        elapsedTime = 0
        state = .idle
        
        // 停用音频会话
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        
        let result = RecordingResultV2(
            recordingID: recordingID,
            fileURL: fileURL,
            duration: duon,
            fileSize: fileSize,
            crc32: crc32,
            createdAt: startTime
        )
        
        print("✅ [AudioRecorderV2] Stopped: \(recordingID), duration: \(String(format: "%.1f", duration))s, size: \(fileSize) bytes")
        
        return result
    }
    
    /// 取消录音
    func cancelRecording() {
        guard let recordingID = currentRecordingID else { return }
        
        stopTimers()
        audioRecorder?.stop()
        audioRecorder = nil
        
        // 删除临时文件
        let tempURL = storage.tcordingURL(for: recordingID)
        try? FileManager.default.removeItem(at: tempURL)
        
        currentRecordingID = nil
        recordingStartTime = nil
        pausedDuration = 0
        elapsedTime = 0
        state = .idle
        
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        
        print("🚫 [AudioRecorderV2] Cancelled: \(recordingID)")
    }
    
    // MARK: - 权限检查
    
    private func checkMicrophonePermission() async -> Bool {
        if #available(watchOS 10.0, *) {
            return await withCheckedContinuation { continun
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        } else {
            return await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }
    
    // MARK: - 计时器
    
    private func startTimers() {
        startElapsedTimer()
        startMeterTimer()
    }
    
    privatopTimers() {
        timer?.invalidate()
        timer = nil
        meterTimer?.invalidate()
        meterTimer = nil
    }
    
    private func startElapsedTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self,
                  let startTime = self.recordingStartTime,
                  self.state == .recording else { return }
            
            self.elapsedTime = Date().timeIntervalSince(startTime) - self.pausedDuration
        }
    }
    
    private func startMeterTimer() {
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self,
                  let recorder = self.audioRecorder,
                  self.state == .recording else { return }
            
            recorder.updateMeters()
            let level = recorder.averagePower(forChannel: 0)
            // 归一化到 0-1
            self.currentLevel = max(0, (level + 60) / 60)
        }
    }
    
    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }
    
    // MARK: - 辅助方法
    
    var isRecording: Bool {
        state == .recording || state == .paused
    }
    
    var formattedElapsedTime: String {
        let minutes = Int(elapsedTime) / 60
        let seconds = Int(elapsedTime) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - AVAudioRecorderDelegate

extension AudioRecorderV2: AVAudioRecorderDelegate {
    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        if !flag {
            print("⚠️ [AudioRecorderV2] Recording finished unsuccessfully")
            errorMessage = "Recording failed"
        }
    }
    
    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        print("❌ [AudioRecorderV2] Encode error: \(error?.localizedDescription ?? "unknown")")
        errorMessage = "Encoding error"
        
        // 尝试保存已录制的内容
        Task {
            try? await stopRecording()
        }
    }
}

// MARK: - 录音错误

enum RecordingError: Error, LocalizedError {
    case alreadyRecording
    case notRecording
    case permissionDenied
    case quotaExceeded
    case prepareFailed
    case startFailed
    case fileNotFound
    case checksumFailed
    
    var errorDescription: String? {
        switch self {
        case .alreadyRecording: return "Already recording"
        case .notRecording: return "Not recording"
        case .permissionDenied: return "Microphone permission denied"
        case .quotaExceeded: return "Storage quota exceeded"
        case .prepareFailed: return "Failed to prepare recorder"
        case .startFailed: return "Failed to start recording"
        case .fileNotFound: return "Recording file not found"
        case .checksumFailed: return "Failed to calculate checksum"
        }
    }
}
