//
//  AudioRecorder.swift
//  Hemory Watch App
//
//  录音服务 - 直接录制 AAC/m4a 格式
//  - m4a 容器 + AAC-LC 编码
//  - 16 kHz 采样率，单声道
//  - 48 kbps constrainedVBR
//

import Foundation
import AVFoundation
import WatchKit

// MARK: - 录音状态

enum RecordingState {
    case idle
    case preparing
    case recording
    case paused
    case stopping
}

// MARK: - 录音结果

struct RecordingResult {
    let recordingID: UUID
    let fileName: String
    let fileURL: URL
    let duration: TimeInterval
    let fileSize: Int64
    let crc32: UInt32
    let createdAt: Date
}

// MARK: - 录音服务

class AudioRecorder: NSObject, ObservableObject {
    static let shared = AudioRecorder()
    
    // MARK: - 发布属性
    
    @Published private(set) var state: RecordingState = .idle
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
    private var currentFileName: String?
    private var recordingStartTime: Date?
    private var pausedDuration: TimeInterval = 0
    private var pauseStartTime: Date?
    
    private var timer: Timer?
    private var meterTimer: Timer?
    
    private let storage = StorageManager.shared
    
    // MARK: - 初始化
    
    private override init() {
        super.init()
        setupAudioSession()
    }
    
    private func setupAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [])
            print("🎤 [AudioRecorder] Audio session configured")
        } catch {
            print("❌ [AudioRecorder] Failed to configure audio session: \(error)")
        }
    }
    
    // MARK: - 录音设置
    
    private var recorderSettings: [String: Any] {
        [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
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
        
        // 生成录音 ID 和文件名
        let recordingID = UUID()
        let startTime = Date()
        let fileName = Recording.generateFileName(from: startTime, segmentIndex: 0)
        
        currentRecordingID = recordingID
        currentFileName = fileName
        
        // 临时文件路径
        let tempURL = storage.tempRecordingURL(for: fileName)
        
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
            recordingStartTime = startTime
            pausedDuration = 0
            
            state = .recording
            startTimers()
            
            print("🎙️ [AudioRecorder] Started recording: \(fileName)")
            return recordingID
            
        } catch {
            state = .idle
            currentRecordingID = nil
            currentFileName = nil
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
        
        print("⏸️ [AudioRecorder] Paused")
    }
    
    /// 恢复录音
    func resumeRecording() {
        guard state == .paused, let recorder = audioRecorder else { return }
        
        if let pauseStart = pauseStartTime {
            pausedDuration += Date().timeIntervalSince(pauseStart)
        }
        
        recorder.record()
        state = .recording
        startMeterTimer()
        
        print("▶️ [AudioRecorder] Resumed")
    }
    
    /// 停止录音
    func stopRecording() async throws -> RecordingResult {
        guard let recorder = audioRecorder,
              let recordingID = currentRecordingID,
              let fileName = currentFileName,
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
        try storage.finalizeRecording(fileName: fileName)
        
        let fileURL = storage.recordingURL(for: fileName)
        
        // 获取文件大小
        guard let fileSize = storage.fileSize(for: fileName) else {
            throw RecordingError.fileNotFound
        }
        
        // 计算 CRC32
        guard let crc32 = CRC32.calculateSimple(at: fileURL) else {
            throw RecordingError.checksumFailed
        }
        
        // 重置状态
        audioRecorder = nil
        currentRecordingID = nil
        currentFileName = nil
        recordingStartTime = nil
        pausedDuration = 0
        elapsedTime = 0
        state = .idle
        
        // 停用音频会话
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        
        let result = RecordingResult(
            recordingID: recordingID,
            fileName: fileName,
            fileURL: fileURL,
            duration: duration,
            fileSize: fileSize,
            crc32: crc32,
            createdAt: startTime
        )
        
        print("✅ [AudioRecorder] Stopped: \(fileName), duration: \(String(format: "%.1f", duration))s, size: \(fileSize) bytes")
        
        return result
    }
    
    /// 取消录音
    func cancelRecording() {
        guard let fileName = currentFileName else { return }
        
        stopTimers()
        audioRecorder?.stop()
        audioRecorder = nil
        
        // 删除临时文件
        let tempURL = storage.tempRecordingURL(for: fileName)
        try? FileManager.default.removeItem(at: tempURL)
        
        currentRecordingID = nil
        currentFileName = nil
        recordingStartTime = nil
        pausedDuration = 0
        elapsedTime = 0
        state = .idle
        
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        
        print("🚫 [AudioRecorder] Cancelled: \(fileName)")
    }
    
    // MARK: - 权限检查
    
    private func checkMicrophonePermission() async -> Bool {
        if #available(watchOS 10.0, *) {
            return await withCheckedContinuation { continuation in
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
    
    private func stopTimers() {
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

extension AudioRecorder: AVAudioRecorderDelegate {
    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        if !flag {
            print("⚠️ [AudioRecorder] Recording finished unsuccessfully")
            errorMessage = "Recording failed"
        }
    }
    
    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        print("❌ [AudioRecorder] Encode error: \(error?.localizedDescription ?? "unknown")")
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
