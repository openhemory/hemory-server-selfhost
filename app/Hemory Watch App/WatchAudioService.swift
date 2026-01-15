//
//  WatchAudioService.swift
//  Hemory Watch App
//
//  Watch 录音服务
//

import Foundation
import AVFoundation
import os.log

@MainActor
class WatchAudioService: NSObject, ObservableObject {
    static let shared = WatchAudioService()
    
    private let logger = Logger(subsystem: "app.hemory.watch", category: "AudioService")
    private var audioRecorder: AVAudioRecorder?
    private var audioPlayer: AVAudioPlayer?
    private var recordingURL: URL?
    private var meterTimer: Timer?
    private var playbackTimer: Timer?
    
    @Published var isRecording = false
    @Published var isPlaying = false
    @Published var recordingDuration: TimeInterval = 0
    @Published var playbackProgress: Double = 0
    @Published var playbackDuration: TimeInterval = 0
    @Published var currentLevel: Float = 0
    @Published var audioLevels: [Float] = []
    @Published var playbackRate: Float = 1.0
    
    private var startTime: Date?
    
    override init() {
        super.init()
    }
    
    // MARK: - Recording
    
    func startRecording() async throws -> URL {
        logger.info("Starting Watch recording")
        
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default)
        try session.setActive(true)
        
        let url = generateRecordingURL()
        recordingURL = url
        
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        
        audioRecorder = try AVAudioRecorder(url: url, settings: settings)
        audioRecorder?.isMeteringEnabled = true
        audioRecorder?.delegate = self
        audioRecorder?.record()
        
        isRecording = true
        startTime = Date()
        audioLevels = []
        
        startMeterTimer()
        
        logger.info("Recording started: \(url.lastPathComponent)")
        return url
    }
    
    func stopRecording() -> WatchRecordingResult? {
        logger.info("Stopping Watch recording")
        
        guard let recorder = audioRecorder, isRecording else { return nil }
        
        recorder.stop()
        stopMeterTimer()
        isRecording = false
        
        let duration = Date().timeIntervalSince(startTime ?? Date())
        
        guard let url = recordingURL else { return nil }
        
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        
        logger.info("Recording stopped: \(Int(duration))s, \(fileSize) bytes")
        
        return WatchRecordingResult(
            url: url,
            duration: duration,
            fileSize: fileSize,
            createdAt: startTime ?? Date()
        )
    }
    
    func cancelRecording() {
        audioRecorder?.stop()
        audioRecorder = nil
        stopMeterTimer()
        isRecording = false
        
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        recordingURL = nil
        audioLevels = []
    }
    
    // MARK: - Metering
    
    private func startMeterTimer() {
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.updateMeters()
        }
    }
    
    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }
    
    private func updateMeters() {
        guard let recorder = audioRecorder, isRecording else { return }
        
        recorder.updateMeters()
        let level = recorder.averagePower(forChannel: 0)
        
        // 归一化到 0-1 范围
        let normalizedLevel = max(0, (level + 60) / 60)
        currentLevel = normalizedLevel
        
        // 保存用于波形显示
        audioLevels.append(normalizedLevel)
        if audioLevels.count > 100 {
            audioLevels.removeFirst()
        }
        
        // 更新录音时长
        if let start = startTime {
            recordingDuration = Date().timeIntervalSince(start)
        }
    }
    
    // MARK: - File Management
    
    func listRecordings() -> [WatchRecordingInfo] {
        let recordingsDir = getRecordingsDirectory()
        
        guard let files = try? FileManager.default.contentsOfDirectory(at: recordingsDir, includingPropertiesForKeys: [.creationDateKey, .fileSizeKey]) else {
            return []
        }
        
        return files.compactMap { url -> WatchRecordingInfo? in
            guard url.pathExtension == "m4a" else { return nil }
            
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = attrs?[.size] as? Int ?? 0
            let createdAt = attrs?[.creationDate] as? Date ?? Date()
            
            return WatchRecordingInfo(
                id: url.deletingPathExtension().lastPathComponent,
                url: url,
                fileSize: size,
                createdAt: createdAt
            )
        }.sorted { $0.createdAt > $1.createdAt }
    }
    
    func deleteRecording(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
        logger.info("Deleted recording: \(url.lastPathComponent)")
    }
    
    // MARK: - Playback
    
    func play(url: URL) throws {
        logger.info("Playing: \(url.lastPathComponent)")
        
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        
        audioPlayer = try AVAudioPlayer(contentsOf: url)
        audioPlayer?.delegate = self
        audioPlayer?.enableRate = true
        audioPlayer?.rate = playbackRate
        audioPlayer?.play()
        
        isPlaying = true
        playbackDuration = audioPlayer?.duration ?? 0
        startPlaybackTimer()
    }
    
    func pause() {
        audioPlayer?.pause()
        isPlaying = false
        stopPlaybackTimer()
    }
    
    func resume() {
        audioPlayer?.play()
        isPlaying = true
        startPlaybackTimer()
    }
    
    func stop() {
        audioPlayer?.stop()
        audioPlayer = nil
        isPlaying = false
        playbackProgress = 0
        stopPlaybackTimer()
    }
    
    func seek(to progress: Double) {
        guard let player = audioPlayer else { return }
        player.currentTime = progress * player.duration
        playbackProgress = progress
    }
    
    func skipForward(_ seconds: TimeInterval = 15) {
        guard let player = audioPlayer else { return }
        let newTime = min(player.currentTime + seconds, player.duration)
        player.currentTime = newTime
        updatePlaybackProgress()
    }
    
    func skipBackward(_ seconds: TimeInterval = 15) {
        guard let player = audioPlayer else { return }
        let newTime = max(player.currentTime - seconds, 0)
        player.currentTime = newTime
        updatePlaybackProgress()
    }
    
    func setPlaybackRate(_ rate: Float) {
        playbackRate = max(0.5, min(2.0, rate))
        audioPlayer?.rate = playbackRate
    }
    
    private func startPlaybackTimer() {
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.updatePlaybackProgress()
        }
    }
    
    private func stopPlaybackTimer() {
        playbackTimer?.invalidate()
        playbackTimer = nil
    }
    
    private func updatePlaybackProgress() {
        guard let player = audioPlayer, player.duration > 0 else { return }
        playbackProgress = player.currentTime / player.duration
    }
    
    // MARK: - Private
    
    private func generateRecordingURL() -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let filename = "watch_\(formatter.string(from: Date())).m4a"
        return getRecordingsDirectory().appendingPathComponent(filename)
    }
    
    private func getRecordingsDirectory() -> URL {
        let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let recordingsDir = documentsDir.appendingPathComponent("Hemory/recordings")
        try? FileManager.default.createDirectory(at: recordingsDir, withIntermediateDirectories: true)
        return recordingsDir
    }
}

// MARK: - AVAudioRecorderDelegate

extension WatchAudioService: AVAudioRecorderDelegate {
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in
            if !flag {
                logger.error("Recording finished unsuccessfully")
            }
        }
    }
    
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in
            logger.error("Recording encode error: \(error?.localizedDescription ?? "Unknown")")
            isRecording = false
        }
    }
}

// MARK: - AVAudioPlayerDelegate

extension WatchAudioService: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            isPlaying = false
            playbackProgress = 0
            stopPlaybackTimer()
            logger.info("Playback finished")
        }
    }
    
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            logger.error("Playback decode error: \(error?.localizedDescription ?? "Unknown")")
            isPlaying = false
            stopPlaybackTimer()
        }
    }
}

// MARK: - Models

struct WatchRecordingResult {
    let url: URL
    let duration: TimeInterval
    let fileSize: Int
    let createdAt: Date
}

struct WatchRecordingInfo: Identifiable {
    let id: String
    let url: URL
    let fileSize: Int
    let createdAt: Date
    
    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file)
    }
}
