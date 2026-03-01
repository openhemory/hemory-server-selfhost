//
//  AudioRecordingService.swift
//  Hemory
//
//  音频录制服务（已废弃，请使用 iPhoneRecordingViewModel）
//

import Foundation
import AVFoundation
import os.log

@available(*, deprecated, message: "Use iPhoneRecordingViewModel instead")
actor AudioRecordingService: NSObject {
    static let shared = AudioRecordingService()
    
    private let logger = Logger(subsystem: "app.hemory", category: "AudioRecording")
    
    private var audioRecorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var startTime: Date?
    
    private(set) var isRecording = false
    
    override init() {
        super.init()
    }
    
    // MARK: - Public API
    
    func startRecording() async throws -> URL {
        logger.info("Starting audio recording")
        
        // 请求权限
        let permission = await AVAudioApplication.requestRecordPermission()
        guard permission else {
            throw RecordingError.permissionDenied
        }
        
        // 配置音频会话
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true)
        
        // 创建录音文件
        let url = generateRecordingURL()
        recordingURL = url
        
        // 配置录音参数
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        
        audioRecorder = try AVAudioRecorder(url: url, settings: settings)
        audioRecorder?.isMeteringEnabled = true
        audioRecorder?.record()
        
        isRecording = true
        startTime = Date()
        
        logger.info("Recording started: \(url.lastPathComponent)")
        return url
    }
    
    func stopRecording() async throws -> RecordingResult {
        logger.info("Stopping audio recording")
        
        guard let recorder = audioRecorder, isRecording else {
            throw RecordingError.notRecording
        }
        
        recorder.stop()
        isRecording = false
        
        let duration = Int(Date().timeIntervalSince(startTime ?? Date()))
        
        guard let url = recordingURL else {
            throw RecordingError.noRecordingFile
        }
        
        // 获取文件大小
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = attributes[.size] as? Int ?? 0
        
        logger.info("Recording stopped: \(duration)s, \(fileSize) bytes")
        
        return RecordingResult(
            url: url,
            duration: duration,
            fileSize: fileSize,
            startTime: startTime ?? Date()
        )
    }
    
    func cancelRecording() async {
        audioRecorder?.stop()
        audioRecorder = nil
        isRecording = false
        
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        recordingURL = nil
    }
    
    func getCurrentLevel() -> Float {
        audioRecorder?.updateMeters()
        return audioRecorder?.averagePower(forChannel: 0) ?? -160
    }
    
    // MARK: - Private
    
    private func generateRecordingURL() -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let filename = "recording_\(formatter.string(from: Date())).m4a"
        
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        let iphoneDir = docs.appendingPathComponent("Hemory/users/\(dirName)/audio/iphone", isDirectory: true)
        try? FileManager.default.createDirectory(at: iphoneDir, withIntermediateDirectories: true)
        return iphoneDir.appendingPathComponent(filename)
    }
}

struct RecordingResult {
    let url: URL
    let duration: Int
    let fileSize: Int
    let startTime: Date
}

enum RecordingError: Error {
    case permissionDenied
    case notRecording
    case noRecordingFile
    case recordingFailed
}
