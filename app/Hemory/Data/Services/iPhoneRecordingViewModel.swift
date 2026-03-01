//
//  iPhoneRecordingViewModel.swift
//  Hemory
//
//  iPhone 录音核心 ViewModel — 对标 Watch RecordingViewModel 的 iOS 适配版
//  录音生命周期、会话分段、ADTS 格式、中断恢复、启动修复、电量监控
//

import Foundation
import SwiftUI
import AVFoundation
import Combine
import os.log
import UserNotifications

/// 独立的音频电平源，不触发 ViewModel 的 objectWillChange
/// 内部用 CurrentValueSubject 存储，外部按需订阅
class AudioMeter {
    let subject = CurrentValueSubject<Float, Never>(-160)
    var level: Float {
        get { subject.value }
        set { subject.send(newValue) }
    }
}

class iPhoneRecordingViewModel: NSObject, ObservableObject, AVAudioRecorderDelegate {
    
    static let shared = iPhoneRecordingViewModel()
    
    private let logger = Logger(subsystem: "app.hemory", category: "iPhoneRecording")
    
    // MARK: - Published State
    
    /// 当前子段是否正在录音（recorder 活跃）
    @Published var isRecording = false
    /// 会话是否活跃（从首次开始到最终停止，暂停期间仍为 true）
    @Published var isSessionActive = false
    @Published var isPaused = false
    @Published var elapsedSeconds = 0
    @Published var isPreparing = false
    @Published var showInterruptionWarning = false
    @Published var showLowBatteryWarning = false
    @Published var showTooShortHint = false
    @Published private(set) var isInitialized = false
    @Published private(set) var currentSegmentIndex: Int = 0
    @Published var interruptionMessage = ""
    
    let audioMeter = AudioMeter()
    let spectrumAnalyzer = SpectrumAnalyzer(bandCount: 32)
    private var voiceBandMeter: VoiceBandMeter?
    
    var autoResumeAfterInterruption: Bool {
        get { UserDefaults.standard.object(forKey: "autoResumeAfterInterruption") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoResumeAfterInterruption") }
    }
    
    // MARK: - Session State
    
    private var sessionBaseFileName: String?
    private var sessionSegmentIndex: Int = 0
    private var previousSegmentsDuration: Int = 0
    private var sessionStartTime: Date?
    
    var totalSessionElapsedSeconds: Int {
        previousSegmentsDuration + elapsedSeconds
    }
    
    // MARK: - Recording State
    
    private var audioRecorder: AVAudioRecorder?
    private var timer: Timer?
    private var safetyTimer: Timer?
    private var meteringTimer: Timer?
    private var recordingStartTime: Date?
    private var pendingFileName: String?
    
    // MARK: - Audio Config
    
    private let sampleRate: Double = 16000
    private let channels: Int = 1
    private let bitRate: Int = 48000
    private let minimumRecordingDuration: Int = 10
    private let maxRecordingDurationSeconds: Int = 30 * 60
    
    // MARK: - Battery
    
    private let lowBatteryThreshold: Float = 0.15
    private let criticalBatteryThreshold: Float = 0.01
    
    // MARK: - Interruption Recovery
    
    private var micCheckTimer: Timer?
    private var micIdleStartTime: Date?
    private let micIdleRequiredSeconds: TimeInterval = 5.0
    private var wasInterrupted = false
    private var autoResumeRetryCount: Int = 0
    private let autoResumeMaxRetries: Int = 30
    
    // MARK: - Segment Split
    
    /// 是否处于自动分段流程中（record(forDuration:) 到时触发）
    private var isDurationBasedSplit = false
    
    // MARK: - Init
    
    override init() {
        super.init()
        setupNotifications()
        UIDevice.current.isBatteryMonitoringEnabled = true
        iPhoneLogger.shared.info("iPhoneRecordingViewModel 初始化", category: "Lifecycle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.fixOrphanedRecordings()
        }
    }
    
    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleAudioInterruption(_:)),
            name: AVAudioSession.interruptionNotification, object: nil
        )
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    // MARK: - Recording Directory
    
    private var recordingDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dirName = UserDirectoryBindingService.shared.getCurrentUserDirectory()
        let dir = docs.appendingPathComponent("Hemory/users/\(dirName)/audio/iphone", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    // MARK: - 2.2 Start Recording
    
    func startRecording(retryCount: Int = 0) {
        guard !isRecording && !isPreparing else {
            logger.warning("startRecording called but already recording or preparing")
            iPhoneLogger.shared.warn("startRecording 被忽略: isRecording=\(isRecording), isPreparing=\(isPreparing)", category: "Recording")
            return
        }
        
        isPreparing = true
        iPhoneLogger.shared.info("startRecording 开始, retry=\(retryCount), segment=\(sessionSegmentIndex), isDurationSplit=\(isDurationBasedSplit)", category: "Recording")
        
        Task { @MainActor in
            let permission = await AVAudioApplication.requestRecordPermission()
            guard permission else {
                self.isPreparing = false
                self.logger.error("Microphone permission denied")
                iPhoneLogger.shared.error("麦克风权限被拒绝", category: "Recording")
                return
            }
            
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
                try session.setActive(true)
                iPhoneLogger.shared.debug("音频会话已激活", category: "Recording")
                
                // Generate file name
                if self.sessionBaseFileName == nil {
                    let now = Date()
                    let formatter = DateFormatter()
                    formatter.dateFormat = "yyyyMMdd_HHmmss"
                    self.sessionBaseFileName = formatter.string(from: now)
                    self.sessionSegmentIndex = 0
                    self.previousSegmentsDuration = 0
                    self.sessionStartTime = now
                    iPhoneLogger.shared.info("新录音会话: baseName=\(self.sessionBaseFileName!)", category: "Recording")
                }
                
                let fileName = iPhoneRecording.generateSegmentFileName(
                    baseName: self.sessionBaseFileName!,
                    segmentIndex: self.sessionSegmentIndex
                )
                let tempFileName = "_\(fileName)"
                self.pendingFileName = fileName
                
                let fileURL = self.recordingDirectory.appendingPathComponent(tempFileName)
                
                let settings: [String: Any] = [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: self.sampleRate,
                    AVNumberOfChannelsKey: self.channels,
                    AVEncoderBitRateKey: self.bitRate,
                    AVAudioFileTypeKey: Int(kAudioFileAAC_ADTSType)
                ]
                
                let recorder = try AVAudioRecorder(url: fileURL, settings: settings)
                recorder.delegate = self
                recorder.isMeteringEnabled = true
                
                guard recorder.prepareToRecord() && recorder.record(forDuration: TimeInterval(self.maxRecordingDurationSeconds)) else {
                    try? FileManager.default.removeItem(at: fileURL)
                    throw RecordingError.recordingFailed
                }
                
                self.audioRecorder = recorder
                self.isRecording = true
                self.isSessionActive = true
                self.isPreparing = false
                self.isPaused = false
                self.isDurationBasedSplit = false
                self.recordingStartTime = Date()
                self.elapsedSeconds = 0
                self.currentSegmentIndex = self.sessionSegmentIndex
                
                self.spectrumAnalyzer.attachRecorderDual(recorder) { [weak recorder] in
                    recorder?.updateMeters()
                    let avg = recorder?.averagePower(forChannel: 0) ?? -160
                    let peak = recorder?.peakPower(forChannel: 0) ?? -160
                    return (avg: avg, peak: peak)
                }
                self.startTimer()
                self.startSafetyTimer()
                self.spectrumAnalyzer.start()
                
                let meter = VoiceBandMeter()
                if meter.start() {
                    self.voiceBandMeter = meter
                    self.spectrumAnalyzer.attachVoiceBandMeter(meter)
                } else {
                    iPhoneLogger.shared.warn("VoiceBandMeter 启动失败，回退到 recorder metering", category: "Recording")
                }
                
                self.writeSessionMetadata(status: .recording)
                
                self.logger.info("Recording started: \(fileName), segment=\(self.sessionSegmentIndex)")
                iPhoneLogger.shared.info("录音已开始: file=\(fileName), segment=\(self.sessionSegmentIndex)", category: "Recording")
                
                // 启动灵动岛 Live Activity
                if self.sessionSegmentIndex == 0 {
                    ListeningActivityManager.shared.startActivity(sessionId: self.sessionBaseFileName ?? fileName)
                }
                
            } catch {
                self.isPreparing = false
                self.logger.error("startRecording failed: \(error.localizedDescription)")
                iPhoneLogger.shared.error("startRecording 失败: \(error.localizedDescription), retry=\(retryCount)", category: "Recording")
                
                if let pending = self.pendingFileName {
                    let tempURL = self.recordingDirectory.appendingPathComponent("_\(pending)")
                    try? FileManager.default.removeItem(at: tempURL)
                }
                
                let maxRetries = self.isDurationBasedSplit ? 10 : 3
                if retryCount < maxRetries {
                    let delay = Double(retryCount + 1) * (self.isDurationBasedSplit ? 2.0 : 1.0)
                    self.logger.info("Retrying startRecording in \(delay)s (attempt \(retryCount + 1)/\(maxRetries))")
                    iPhoneLogger.shared.warn("将在 \(delay)s 后重试 startRecording (attempt \(retryCount + 1)/\(maxRetries))", category: "Recording")
                    if self.sessionSegmentIndex > 0 && retryCount == 0 {
                        self.sessionSegmentIndex = max(0, self.sessionSegmentIndex - 1)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.startRecording(retryCount: retryCount + 1)
                    }
                } else {
                    iPhoneLogger.shared.error("startRecording 重试耗尽 (\(maxRetries) 次), isDurationSplit=\(self.isDurationBasedSplit), 终止会话", category: "Recording")
                    self.isDurationBasedSplit = false
                    self.resetRecordingState()
                }
            }
        }
    }
    
    // MARK: - 2.3 Pause / Resume
    
    /// 暂停录音：立即保存当前子段，UI 进入 paused 状态
    func pauseRecording() {
        guard isRecording, !isPaused else { return }
        logger.info("Pause requested at segment \(self.sessionSegmentIndex)")
        iPhoneLogger.shared.info("用户暂停, segment=\(sessionSegmentIndex), elapsed=\(elapsedSeconds)s", category: "Recording")
        isPaused = true
        ListeningActivityManager.shared.updateActivity(
            elapsedSeconds: totalSessionElapsedSeconds,
            segmentIndex: sessionSegmentIndex,
            isPaused: true
        )
        finalizeCurrentSegment(reason: .paused)
    }
    
    /// 恢复录音：创建下一个子段
    func resumeRecording() {
        guard isPaused else { return }
        logger.info("Resume requested, starting next segment")
        iPhoneLogger.shared.info("用户恢复录音, 将启动下一段", category: "Recording")
        ListeningActivityManager.shared.updateActivity(
            elapsedSeconds: totalSessionElapsedSeconds,
            segmentIndex: sessionSegmentIndex,
            isPaused: false
        )
        startNextSegment()
    }
    
    // MARK: - 2.4 Stop Recording
    
    func stopRecording() {
        guard isRecording || isPaused else { return }
        logger.info("Stopping recording")
        iPhoneLogger.shared.info("用户停止录音, segment=\(sessionSegmentIndex), totalElapsed=\(totalSessionElapsedSeconds)s", category: "Recording")
        
        if isPaused {
            resetRecordingState()
            return
        }
        
        timer?.invalidate()
        timer = nil
        meteringTimer?.invalidate()
        meteringTimer = nil
        safetyTimer?.invalidate()
        safetyTimer = nil
        voiceBandMeter?.stop()
        voiceBandMeter = nil
        spectrumAnalyzer.stop()
        
        audioRecorder?.stop()
    }
    
    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        // 判断是否是 record(forDuration:) 到时自动停止
        let wasDurationSplit: Bool
        if flag, isRecording, let startTime = recordingStartTime {
            let realElapsed = Int(Date().timeIntervalSince(startTime))
            // 容差 5 秒：如果实际录音时长接近 maxDuration，视为自动分段
            wasDurationSplit = realElapsed >= (maxRecordingDurationSeconds - 5)
        } else {
            wasDurationSplit = false
        }
        
        iPhoneLogger.shared.info("audioRecorderDidFinishRecording, success=\(flag), wasDurationSplit=\(wasDurationSplit), elapsed=\(elapsedSeconds)s", category: "Recording")
        
        if wasDurationSplit {
            // record(forDuration:) 到时 → 保存当前段，启动下一段
            iPhoneLogger.shared.info("record(forDuration:) 到时, 自动分段", category: "AutoSplit")
            isDurationBasedSplit = true
            finalizeCurrentSegment(reason: .autoSplit)
            startNextSegment()
        } else {
            // 用户手动停止 / 错误
            finalizeRecording(successfully: flag)
        }
    }
    
    private func finalizeRecording(successfully: Bool) {
        guard let fileName = pendingFileName else {
            iPhoneLogger.shared.warn("finalizeRecording: pendingFileName 为 nil, 重置状态", category: "Recording")
            resetRecordingState()
            return
        }
        
        let tempFileName = "_\(fileName)"
        let tempURL = recordingDirectory.appendingPathComponent(tempFileName)
        let finalURL = recordingDirectory.appendingPathComponent(fileName)
        
        // 使用真实时钟计算时长，避免后台 timer 不准
        let duration: Int
        if let startTime = recordingStartTime {
            duration = max(elapsedSeconds, Int(Date().timeIntervalSince(startTime)))
        } else {
            duration = elapsedSeconds
        }
        
        if duration < minimumRecordingDuration {
            logger.warning("Recording too short: \(duration)s, discarding")
            iPhoneLogger.shared.warn("录音过短 (\(duration)s), 丢弃: \(fileName)", category: "Recording")
            try? FileManager.default.removeItem(at: tempURL)
            removeSegmentMetadata(segmentIndex: sessionSegmentIndex)
            DispatchQueue.main.async {
                self.showTooShortHint = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    self.showTooShortHint = false
                }
            }
            resetRecordingState()
            return
        }
        
        let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path)
        let fileSize = (attrs?[.size] as? Int64) ?? 0
        
        do {
            if FileManager.default.fileExists(atPath: finalURL.path) {
                try FileManager.default.removeItem(at: finalURL)
            }
            try FileManager.default.moveItem(at: tempURL, to: finalURL)
        } catch {
            logger.error("Failed to finalize recording: \(error)")
            iPhoneLogger.shared.error("录音文件重命名失败: \(error.localizedDescription)", category: "Recording")
            resetRecordingState()
            return
        }
        
        writeSessionMetadata(status: .completed, duration: duration, fileSize: fileSize)
        iPhoneLogger.shared.info("录音已保存: \(fileName), duration=\(duration)s, size=\(fileSize)", category: "Recording")
        
        // CRC32 + upload on background thread
        let segIdx = sessionSegmentIndex
        let baseName = sessionBaseFileName
        let sessionStart = sessionStartTime ?? Date()
        Task.detached { [weak self] in
            guard let self = self else { return }
            let crc: UInt32? = try? CRC32.calculate(at: finalURL)
            
            _ = iPhoneRecording(
                fileName: fileName,
                duration: TimeInterval(duration),
                fileSize: fileSize,
                crc32: crc
            )
            
            await MainActor.run {
                self.logger.info("Recording finalized: \(fileName), duration=\(duration)s, size=\(fileSize)")
                let convId = "conv_\(baseName ?? fileName)"
                iPhoneVaultUploader.shared.enqueueUpload(
                    convId: convId,
                    segmentIndex: segIdx,
                    fileName: fileName,
                    recordedAt: sessionStart,
                    durationMs: duration * 1000,
                    source: "iphone_recorded",
                    isLastSegment: true
                )
            }
        }
        
        resetRecordingState()
    }
    
    // MARK: - 2.5 Cancel Recording
    
    func cancelRecording() {
        audioRecorder?.stop()
        audioRecorder = nil
        voiceBandMeter?.stop()
        voiceBandMeter = nil
        spectrumAnalyzer.stop()
        
        if let fileName = pendingFileName {
            let tempURL = recordingDirectory.appendingPathComponent("_\(fileName)")
            try? FileManager.default.removeItem(at: tempURL)
        }
        
        resetRecordingState()
        logger.info("Recording cancelled")
        iPhoneLogger.shared.info("录音已取消", category: "Recording")
    }
    
    // MARK: - Audio Metering
    
    func getCurrentLevel() -> Float {
        audioRecorder?.updateMeters()
        return audioRecorder?.averagePower(forChannel: 0) ?? -160
    }
    
    // MARK: - 3.3 Segment Split (统一入口)
    
    /// 分段终止原因
    private enum SegmentEndReason: String {
        case paused       // 用户暂停
        case interrupted  // 系统中断
        case autoSplit    // 达到最大时长自动分段
    }
    
    /// 统一的"结束当前子段"入口 — 暂停、中断、autoSplit 共用
    private func finalizeCurrentSegment(reason: SegmentEndReason) {
        guard isRecording || (reason == .paused && isPaused) else {
            iPhoneLogger.shared.warn("finalizeCurrentSegment 被忽略: isRecording=\(isRecording), reason=\(reason.rawValue)", category: "Segment")
            return
        }
        logger.info("Finalizing segment \(self.sessionSegmentIndex), reason=\(reason.rawValue)")
        
        // 使用真实时钟计算段时长（后台 timer 可能不准）
        let realElapsed: Int
        if let startTime = recordingStartTime {
            realElapsed = Int(Date().timeIntervalSince(startTime))
        } else {
            realElapsed = elapsedSeconds
        }
        
        iPhoneLogger.shared.info("结束子段 \(sessionSegmentIndex), reason=\(reason.rawValue), timerElapsed=\(elapsedSeconds)s, realElapsed=\(realElapsed)s", category: "Segment")
        
        timer?.invalidate()
        timer = nil
        meteringTimer?.invalidate()
        meteringTimer = nil
        voiceBandMeter?.stop()
        voiceBandMeter = nil
        spectrumAnalyzer.stop()
        audioMeter.level = -160
        
        if reason != .paused {
            safetyTimer?.invalidate()
            safetyTimer = nil
        }
        
        // 使用真实时钟时长
        let segDuration = realElapsed
        previousSegmentsDuration += segDuration
        
        let fileName = pendingFileName
        audioRecorder?.delegate = nil
        audioRecorder?.stop()
        audioRecorder = nil
        isRecording = false
        pendingFileName = nil
        
        if let fileName = fileName {
            let tempURL = recordingDirectory.appendingPathComponent("_\(fileName)")
            let finalURL = recordingDirectory.appendingPathComponent(fileName)
            let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path)
            let fileSize = (attrs?[.size] as? Int64) ?? 0
            
            do {
                if FileManager.default.fileExists(atPath: finalURL.path) {
                    try FileManager.default.removeItem(at: finalURL)
                }
                try FileManager.default.moveItem(at: tempURL, to: finalURL)
                
                let status: iPhoneSegmentMetadata.iPhoneSegmentStatus = reason == .interrupted ? .interrupted : .completed
                writeSessionMetadata(status: status, duration: segDuration, fileSize: fileSize)
                
                let convId = "conv_\(sessionBaseFileName ?? fileName)"
                iPhoneVaultUploader.shared.enqueueUpload(
                    convId: convId,
                    segmentIndex: sessionSegmentIndex,
                    fileName: fileName,
                    recordedAt: sessionStartTime ?? Date(),
                    durationMs: segDuration * 1000,
                    source: "iphone_recorded",
                    isLastSegment: false
                )
                logger.info("Segment saved: \(fileName), duration=\(segDuration)s, size=\(fileSize)")
                iPhoneLogger.shared.info("子段已保存: \(fileName), duration=\(segDuration)s, size=\(fileSize)", category: "Segment")
            } catch {
                logger.error("Failed to save segment: \(error)")
                iPhoneLogger.shared.error("子段保存失败: \(error.localizedDescription)", category: "Segment")
            }
        }
    }
    
    /// 统一的"开始下一个子段"入口
    private func startNextSegment() {
        sessionSegmentIndex += 1
        elapsedSeconds = 0
        isPaused = false
        
        iPhoneLogger.shared.info("开始下一段: segment=\(sessionSegmentIndex), totalDuration=\(previousSegmentsDuration)s", category: "Segment")
        
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
            try session.setActive(true)
        } catch {
            logger.error("Failed to reactivate audio session: \(error)")
            iPhoneLogger.shared.error("音频会话重新激活失败: \(error.localizedDescription)", category: "Segment")
        }
        
        startRecording()
    }
    
    // MARK: - 3.4 Session Metadata
    
    private func writeSessionMetadata(status: iPhoneSegmentMetadata.iPhoneSegmentStatus, duration: Int? = nil, fileSize: Int64? = nil) {
        guard let baseName = sessionBaseFileName else { return }
        let metadataURL = recordingDirectory.appendingPathComponent("\(baseName).json")
        
        var metadata: iPhoneRecordingSessionMetadata
        if let data = try? Data(contentsOf: metadataURL),
           let existing = try? JSONDecoder().decode(iPhoneRecordingSessionMetadata.self, from: data) {
            metadata = existing
        } else {
            metadata = iPhoneRecordingSessionMetadata(
                sessionId: baseName,
                sessionStartTime: sessionStartTime ?? Date()
            )
        }
        
        let fileName = iPhoneRecording.generateSegmentFileName(baseName: baseName, segmentIndex: sessionSegmentIndex)
        
        if let idx = metadata.segments.firstIndex(where: { $0.segmentIndex == sessionSegmentIndex }) {
            metadata.segments[idx].status = status
            metadata.segments[idx].duration = duration
            metadata.segments[idx].fileSize = fileSize
        } else {
            metadata.segments.append(iPhoneSegmentMetadata(
                segmentIndex: sessionSegmentIndex,
                fileName: fileName,
                createdAt: Date(),
                duration: duration,
                fileSize: fileSize,
                status: status
            ))
        }
        
        if let data = try? JSONEncoder().encode(metadata) {
            try? data.write(to: metadataURL, options: .atomic)
        }
    }
    
    private func removeSegmentMetadata(segmentIndex: Int) {
        guard let baseName = sessionBaseFileName else { return }
        let metadataURL = recordingDirectory.appendingPathComponent("\(baseName).json")
        
        guard let data = try? Data(contentsOf: metadataURL),
              var metadata = try? JSONDecoder().decode(iPhoneRecordingSessionMetadata.self, from: data) else {
            return
        }
        
        metadata.segments.removeAll { $0.segmentIndex == segmentIndex }
        
        if metadata.segments.isEmpty {
            try? FileManager.default.removeItem(at: metadataURL)
        } else if let encoded = try? JSONEncoder().encode(metadata) {
            try? encoded.write(to: metadataURL, options: .atomic)
        }
    }
    
    // MARK: - 4.1 Audio Interruption
    
    @objc private func handleAudioInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        
        switch type {
        case .began:
            logger.info("Audio interruption began")
            iPhoneLogger.shared.warn("音频中断开始, isRecording=\(isRecording), segment=\(sessionSegmentIndex)", category: "Interruption")
            guard isRecording else { return }
            stopRecordingForInterruption()
            
            DispatchQueue.main.async {
                self.showInterruptionWarning = true
                self.interruptionMessage = "音频被中断"
            }
            
            if autoResumeAfterInterruption {
                wasInterrupted = true
                startMicAvailabilityCheck()
            }
            
        case .ended:
            logger.info("Audio interruption ended")
            iPhoneLogger.shared.info("音频中断结束, wasInterrupted=\(wasInterrupted)", category: "Interruption")
            
            if autoResumeAfterInterruption && wasInterrupted {
                stopMicAvailabilityCheck()
                dismissWarningAndResume()
            }
            
        @unknown default:
            break
        }
    }
    
    private func stopRecordingForInterruption() {
        guard isRecording else { return }
        logger.info("Stopping recording for interruption")
        iPhoneLogger.shared.warn("因中断停止当前录音段", category: "Interruption")
        finalizeCurrentSegment(reason: .interrupted)
    }
    
    // MARK: - 4.2 Mic Availability Check
    
    private func startMicAvailabilityCheck() {
        autoResumeRetryCount = 0
        micIdleStartTime = nil
        micCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.checkMicAvailability()
        }
        logger.info("Started mic availability check")
    }
    
    private func stopMicAvailabilityCheck() {
        micCheckTimer?.invalidate()
        micCheckTimer = nil
        micIdleStartTime = nil
    }
    
    private func checkMicAvailability() {
        let session = AVAudioSession.sharedInstance()
        let isOccupied = session.isOtherAudioPlaying || session.secondaryAudioShouldBeSilencedHint
        
        if isOccupied {
            micIdleStartTime = nil
            return
        }
        
        if micIdleStartTime == nil {
            micIdleStartTime = Date()
            return
        }
        
        if let idleStart = micIdleStartTime,
           Date().timeIntervalSince(idleStart) >= micIdleRequiredSeconds {
            do {
                try session.setActive(true)
                stopMicAvailabilityCheck()
                dismissWarningAndResume()
            } catch {
                logger.warning("Failed to activate audio session: \(error)")
                micIdleStartTime = nil
            }
        }
    }
    
    // MARK: - 4.4 Dismiss Warning and Resume
    
    func dismissWarningAndResume() {
        stopMicAvailabilityCheck()
        iPhoneLogger.shared.info("中断恢复, 准备开始下一段", category: "Interruption")
        
        DispatchQueue.main.async {
            self.showInterruptionWarning = false
            self.wasInterrupted = false
            self.startNextSegment()
        }
    }
    
    // MARK: - 4.5 Auto Resume Retry
    
    private func handleAutoResumeFailure() {
        autoResumeRetryCount += 1
        if autoResumeRetryCount >= autoResumeMaxRetries {
            stopMicAvailabilityCheck()
            sendResumeNotification()
        }
    }
    
    private func sendResumeNotification() {
        let content = UNMutableNotificationContent()
        content.title = "录音已中断"
        content.body = "点击恢复录音"
        content.sound = .default
        
        let request = UNNotificationRequest(identifier: "recording.resume", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
        logger.info("Sent resume notification after \(self.autoResumeMaxRetries) retries")
    }
    
    // MARK: - 4.6 User Manual Actions
    
    func dismissWarningAndStop() {
        stopMicAvailabilityCheck()
        
        DispatchQueue.main.async {
            self.showInterruptionWarning = false
            self.wasInterrupted = false
            
            // Finalize session: mark last pending segment or call finalize API directly
            if let baseName = self.sessionBaseFileName {
                let convId = "conv_\(baseName)"
                iPhoneVaultUploader.shared.finalizeConversation(convId: convId, baseName: baseName)
            }
            
            self.resetSessionState()
        }
    }
    
    // MARK: - 5.1 Fix Orphaned Recordings
    
    private func fixOrphanedRecordings() {
        Task.detached(priority: .utility) { [weak self] in
            guard let self = self else { return }
            let dir = self.recordingDirectory
            let currentTempName: String? = await MainActor.run { self.pendingFileName.map { "_\($0)" } }
            
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
                await MainActor.run { self.isInitialized = true }
                return
            }
            
            let orphans = files.filter { name in
                name.hasPrefix("_") && name.hasSuffix(".aac") && name != currentTempName
            }
            
            for orphan in orphans {
                let fileURL = dir.appendingPathComponent(orphan)
                
                guard let recovered = ADTSVerificationServiceiOS.recoverADTSFile(fileURL) else {
                    try? FileManager.default.removeItem(at: fileURL)
                    self.logger.warning("Deleted unrecoverable orphan: \(orphan)")
                    continue
                }
                
                let finalName = String(orphan.dropFirst())
                let finalURL = dir.appendingPathComponent(finalName)
                
                do {
                    if FileManager.default.fileExists(atPath: finalURL.path) {
                        try FileManager.default.removeItem(at: finalURL)
                    }
                    try FileManager.default.moveItem(at: recovered, to: finalURL)
                    self.logger.info("Recovered orphaned recording: \(finalName)")
                } catch {
                    self.logger.error("Failed to move recovered file: \(error)")
                    continue
                }
                
                let rec = iPhoneRecording(fileName: finalName, duration: 0, fileSize: 0, crc32: nil)
                let baseName = rec.baseName
                let segIndex = rec.segmentIndex
                
                // 从音频文件读取实际时长
                var durationSec: Int = 0
                do {
                    let asset = AVURLAsset(url: finalURL)
                    let cmDuration = try await asset.load(.duration)
                    durationSec = Int(CMTimeGetSeconds(cmDuration))
                } catch {
                    self.logger.warning("Failed to read duration for \(finalName): \(error)")
                }
                
                let attrs = try? FileManager.default.attributesOfItem(atPath: finalURL.path)
                let fileSize = (attrs?[.size] as? Int64) ?? 0
                
                // 读取已有 JSON 或创建新的
                let metadataURL = dir.appendingPathComponent("\(baseName).json")
                var metadata: iPhoneRecordingSessionMetadata
                if let data = try? Data(contentsOf: metadataURL),
                   let existing = try? JSONDecoder().decode(iPhoneRecordingSessionMetadata.self, from: data) {
                    metadata = existing
                } else {
                    let nameFormatter = DateFormatter()
                    nameFormatter.dateFormat = "yyyyMMdd_HHmmss"
                    let startTime = nameFormatter.date(from: baseName) ?? Date()
                    metadata = iPhoneRecordingSessionMetadata(sessionId: baseName, sessionStartTime: startTime)
                }
                
                // 更新对应段的 duration/fileSize/status
                if let idx = metadata.segments.firstIndex(where: { $0.segmentIndex == segIndex }) {
                    metadata.segments[idx].duration = durationSec
                    metadata.segments[idx].fileSize = fileSize
                    metadata.segments[idx].status = .completed
                } else {
                    metadata.segments.append(iPhoneSegmentMetadata(
                        segmentIndex: segIndex,
                        fileName: finalName,
                        createdAt: Date(),
                        duration: durationSec,
                        fileSize: fileSize,
                        status: .completed
                    ))
                }
                
                // 写入 JSON
                if let data = try? JSONEncoder().encode(metadata) {
                    try? data.write(to: metadataURL, options: .atomic)
                }
                
                // 入队上传
                let convId = "conv_\(baseName)"
                let sessionStart = metadata.sessionStartTime
                let finalDurationMs = durationSec * 1000
                await MainActor.run {
                    iPhoneVaultUploader.shared.enqueueUpload(
                        convId: convId,
                        segmentIndex: segIndex,
                        fileName: finalName,
                        recordedAt: sessionStart,
                        durationMs: finalDurationMs,
                        source: "iphone_recorded",
                        isLastSegment: true
                    )
                }
            }
            
            await MainActor.run {
                self.isInitialized = true
                self.logger.info("Orphan recovery complete, processed \(orphans.count) files")
            }
        }
    }
    
    // MARK: - 6.1-6.2 Battery Monitoring
    
    private func startSafetyTimer() {
        safetyTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.checkBatteryAndDuration()
        }
    }
    
    private func checkBatteryAndDuration() {
        let level = UIDevice.current.batteryLevel
        if level >= 0 {
            if level <= criticalBatteryThreshold {
                logger.warning("Critical battery (\(level)), stopping recording")
                iPhoneLogger.shared.warn("电量极低 (\(Int(level * 100))%), 停止录音", category: "Battery")
                stopRecording()
                return
            }
            if level <= lowBatteryThreshold {
                iPhoneLogger.shared.warn("电量低 (\(Int(level * 100))%)", category: "Battery")
                DispatchQueue.main.async {
                    self.showLowBatteryWarning = true
                }
            }
        }
        // 分段由 record(forDuration:) 自动触发，无需 Timer 检查
    }
    
    // MARK: - Timer
    
    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, !self.isPaused else { return }
            self.elapsedSeconds += 1
            
            // 每 5 秒同步一次灵动岛（避免每秒更新的性能开销）
            if self.elapsedSeconds % 5 == 0 {
                ListeningActivityManager.shared.updateActivity(
                    elapsedSeconds: self.totalSessionElapsedSeconds,
                    segmentIndex: self.sessionSegmentIndex,
                    isPaused: false
                )
            }
            
            // 每 60 秒用真实时钟校准一次，防止后台 timer 漂移
            if self.elapsedSeconds % 60 == 0, let startTime = self.recordingStartTime {
                let realElapsed = Int(Date().timeIntervalSince(startTime))
                if abs(realElapsed - self.elapsedSeconds) > 5 {
                    iPhoneLogger.shared.debug("Timer 校准: timer=\(self.elapsedSeconds)s -> real=\(realElapsed)s", category: "Timer")
                    self.elapsedSeconds = realElapsed
                }
            }
        }
        startMeteringTimer()
    }
    
    private func startMeteringTimer() {
        meteringTimer?.invalidate()
        meteringTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self, !self.isPaused, let recorder = self.audioRecorder else { return }
            recorder.updateMeters()
            self.audioMeter.level = recorder.averagePower(forChannel: 0)
        }
    }
    
    // MARK: - State Reset
    
    private func resetRecordingState() {
        iPhoneLogger.shared.info("resetRecordingState: 录音会话结束, totalDuration=\(previousSegmentsDuration + elapsedSeconds)s, segments=\(sessionSegmentIndex + 1)", category: "Recording")
        ListeningActivityManager.shared.endActivity()
        DispatchQueue.main.async {
            self.isRecording = false
            self.isSessionActive = false
            self.isPaused = false
            self.isPreparing = false
            self.elapsedSeconds = 0
            self.currentSegmentIndex = 0
            self.audioRecorder = nil
            self.pendingFileName = nil
            self.timer?.invalidate()
            self.timer = nil
            self.meteringTimer?.invalidate()
            self.meteringTimer = nil
            self.safetyTimer?.invalidate()
            self.safetyTimer = nil
        }
        resetSessionState()
    }
    
    private func resetSessionState() {
        sessionBaseFileName = nil
        sessionSegmentIndex = 0
        previousSegmentsDuration = 0
        sessionStartTime = nil
    }
}
