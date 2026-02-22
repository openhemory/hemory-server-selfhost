//
//  RecordingViewModel.swift
//  Hemory Watch App
//

import Foundation
import SwiftUI
import AVFoundation
import Combine
import WatchKit

class RecordingViewModel: NSObject, ObservableObject, AVAudioRecorderDelegate {
    
    @Published var isRecording = false
    @Published var isPaused = false
    @Published var elapsedSeconds = 0
    @Published var currentRecordingID: UUID?
    @Published var showLowBatteryWarning = false
    @Published var showInterruptionWarning = false
    @Published var interruptionMessage = ""
    @Published var warningMessage = ""
    
    // Long press to stop
    @Published var isPreparingToStop = false
    @Published var stopProgress: Double = 0
    private var stopHoldTimer: Timer?
    private let stopHoldDuration: Double = 2.0
    
    // Too short recording hint
    @Published var showTooShortHint = false
    
    // Preparing state for UI feedback
    @Published var isPreparing = false
    
    // Current segment index for UI display
    @Published private(set) var currentSegmentIndex: Int = 0
    
    // Interruption type for warning display
    @Published var interruptionType: InterruptionType = .audioInterrupted(reason: .unknown)
    
    // Auto-resume setting: controls both mic detection and actual resume
    var autoResumeAfterInterruption: Bool {
        get { UserDefaults.standard.object(forKey: "autoResumeAfterInterruption") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoResumeAfterInterruption") }
    }
    
    // Auto-resume retry counter: tracks retry attempts during auto-resume after interruption
    // When retry count reaches autoResumeMaxRetries (30), a notification is sent to user
    private var autoResumeRetryCount: Int = 0
    private let autoResumeMaxRetries: Int = 30
    
    private var micCheckTimer: Timer?
    private var micIdleStartTime: Date?  // 麦克风开始空闲的时间
    private let micIdleRequiredSeconds: TimeInterval = 5.0  // 需要持续空闲的秒数
    private var wasInterrupted = false  // 标记是否因中断而尝试恢复
    private var isSplittingSegment = false  // 标记是否正在切分 segment（避免 delegate 干扰）
    private var splitCompletionHandler: (() -> Void)?  // delegate 回调后执行的后续操作
    
    private let recordingManager = RecordingManager.shared
    private let storage = StorageManager.shared
    private let extendedRuntimeManager = ExtendedRuntimeManager.shared
    
    private var audioRecorder: AVAudioRecorder?
    private var timer: Timer?
    private var safetyTimer: Timer?
    private var fileSizeTimer: Timer?  // 文件大小采样 timer（用于帧索引 sidecar）
    private var lastFileSizeSnapshot: Int64 = 0  // 上次采样的文件大小
    private var recordingStartTime: Date?
    private var pausedDuration: TimeInterval = 0
    private var pauseStartTime: Date?
    private var pendingRecordingID: UUID?
    private var pendingFileName: String?
    
    private let sampleRate: Double = 16000
    private let channels: Int = 1
    private let bitRate: Int = 48000
    
    private let lowBatteryThreshold: Float = 0.15
    private let criticalBatteryThreshold: Float = 0.01
    private let minimumRecordingDuration: Int = 10
    private let maxRecordingDurationSeconds: Int = 30 * 60  // 30分钟自动切分
    
    // 会话相关：基础文件名（不含扩展名），分段索引，累计时长
    private var sessionBaseFileName: String?  // e.g., "20260129_143000"
    private var sessionSegmentIndex: Int = 0  // 0=主文件, 1+=分段 _01, _02...
    private var previousSegmentsDuration: Int = 0
    private var sessionStartTime: Date?  // 录音会话开始时间
    private var cancellables = Set<AnyCancellable>()
    private var isAudioSessionWarmedUp = false  // 音频会话预热标志
    
    var totalSessionElapsedSeconds: Int {
        previousSegmentsDuration + elapsedSeconds
    }
    
    var recordings: [Recording] {
        recordingManager.recordings
    }
    
    var recordingState: RecordingViewState {
        if isRecording && !isPaused { return .recording }
        else if isPaused { return .paused }
        else { return .ready }
    }
    
    override init() {
        super.init()
        setupAudioSession()
        setupSafetyMonitoring()
        setupExtendedRuntimeCallbacks()
        setupRecordingManagerObserver()
        
        // 延迟执行后台任务，避免阻塞启动
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.fixOrphanedRecordings()
        }
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        stopMicAvailabilityCheck()
        extendedRuntimeManager.stopSession()
    }
    
    private func setupAudioSession() {
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playAndRecord, mode: .default, options: [])
        
        if #available(watchOS 10.0, *) {
            AVAudioApplication.requestRecordPermission { _ in }
        } else {
            audioSession.requestRecordPermission { _ in }
        }
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioInterruption),
            name: AVAudioSession.interruptionNotification,
            object: audioSession
        )
    }
    

    
    private func setupSafetyMonitoring() {
        // 电量监控仅在录音时开启，不录音时关闭以省电
        // 在 startRecording() 中开启，stopRecording() 中关闭
    }
    
    private func setupExtendedRuntimeCallbacks() {
        // Session 即将过期时自动切分录音
        extendedRuntimeManager.onSessionWillExpire = { [weak self] in
            guard let self = self, self.isRecording else { return }
            print("⚠️ [RecordingVM] Extended runtime session expiring, auto-splitting...")
            self.autoSplitRecording()
        }
        
        // Session 意外结束时尝试重启
        extendedRuntimeManager.onSessionDidEnd = { [weak self] error in
            guard let self = self, self.isRecording else { return }
            print("⚠️ [RecordingVM] Extended runtime session ended, restarting...")
            self.extendedRuntimeManager.startSession()
        }
    }
    
    private func setupRecordingManagerObserver() {
        // 订阅 RecordingManager 的变化，触发 UI 刷新 + 重建分组缓存
        recordingManager.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
                // 延迟到下一个 RunLoop，确保 recordings 已更新
                DispatchQueue.main.async {
                    self?.rebuildRecordingGroups()
                }
            }
            .store(in: &cancellables)
        
        // 初始构建
        rebuildRecordingGroups()
    }
    
    func startRecording(retryCount: Int = 0) {
        guard !isRecording && !isPreparing else { return }
        
        // 立即设置准备状态，提供 UI 反馈
        isPreparing = true
        if retryCount == 0 {
            WKInterfaceDevice.current().play(.start)  // 只在首次触觉反馈
        }
        
        let recordingID = UUID()
        let startTime = Date()
        
        // 生成时间戳文件名
        // 新会话：主文件不带后缀 (yyyyMMdd_HHmmss.aac)
        // 分段：后续文件加 _01, _02 后缀 (yyyyMMdd_HHmmss_01.aac)
        let fileName: String
        let isNewSession = sessionBaseFileName == nil
        if isNewSession {
            // 新录音会话 - 生成基础文件名（不含扩展名）
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd_HHmmss"
            sessionBaseFileName = formatter.string(from: startTime)
            sessionSegmentIndex = 0
            sessionStartTime = startTime
            previousSegmentsDuration = 0
            // 主文件不带后缀
            fileName = "\(sessionBaseFileName!).aac"
        } else {
            // 分段录音 - 使用 _01, _02 后缀
            sessionSegmentIndex += 1
            fileName = "\(sessionBaseFileName!)_\(String(format: "%02d", sessionSegmentIndex)).aac"
        }
        
        pendingRecordingID = recordingID
        pendingFileName = fileName
        currentRecordingID = recordingID
        currentSegmentIndex = sessionSegmentIndex
        
        let fileURL = storage.tempRecordingURL(for: fileName)
        LogManager.shared.info(.recording, "Starting recording: \(fileName) (segment \(sessionSegmentIndex)), retry=\(retryCount)")
        
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: bitRate,
            AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_VariableConstrained,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        
        do {
            let audioSession = AVAudioSession.sharedInstance()
            
            LogManager.shared.debug(.recording, "Audio session category: \(audioSession.category.rawValue)")
            
            // 确保设置正确的 category
            try audioSession.setCategory(.playAndRecord, mode: .default, options: [])
            try audioSession.setActive(true, options: [])
            
            let recorder = try AVAudioRecorder(url: fileURL, settings: settings)
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            
            if recorder.prepareToRecord() && recorder.record() {
                audioRecorder = recorder
                recordingStartTime = startTime
                isRecording = true
                isPaused = false
                isPreparing = false  // 准备完成
                wasInterrupted = false  // 成功开始录音，重置中断标志
                
                elapsedSeconds = 0
                pausedDuration = 0
                
                startTimer()
                startSafetyTimer()
                // startFileSizeTimer() 已停用 - ADTS 不需要 sidecar
                // 启动 ExtendedRuntimeSession 保持后台运行
                extendedRuntimeManager.startSession()
                WKInterfaceDevice.current().play(.start)
                LogManager.shared.info(.recording, "Recording started successfully: \(fileName)")
                
                // 写入元数据文件
                writeRecordingMetadata()
            } else {
                LogManager.shared.error(.recording, "prepareToRecord or record() returned false")
                throw NSError(domain: "RecordingError", code: -1)
            }
        } catch {
            let nsError = error as NSError
            LogManager.shared.error(.recording, "Start recording failed: \(nsError.domain) code=\(nsError.code) - \(error.localizedDescription)")
            
            // 如果是从中断恢复，使用增强的重试机制
            if wasInterrupted {
                autoResumeRetryCount += 1
                LogManager.shared.warning(.recording, "Auto-resume retry \(autoResumeRetryCount)/\(autoResumeMaxRetries)")
                isPreparing = false
                
                // 回滚会话状态，避免索引跳跃
                if isNewSession {
                    sessionBaseFileName = nil
                    sessionSegmentIndex = 0
                    sessionStartTime = nil
                    previousSegmentsDuration = 0
                    LogManager.shared.debug(.recording, "Rolled back new session state for retry")
                } else {
                    sessionSegmentIndex -= 1
                    LogManager.shared.debug(.recording, "Rolled back segment index to \(sessionSegmentIndex) for retry")
                }
                
                if autoResumeRetryCount >= autoResumeMaxRetries {
                    // 超过阈值，发送通知让用户手动恢复
                    print("🔔 [StartRec] Auto-resume failed after \(autoResumeRetryCount) retries, sending notification")
                    print("🔔 [StartRec] Session preserved: base=\(sessionBaseFileName ?? "nil"), segment=\(sessionSegmentIndex)")
                    LogManager.shared.warning(.recording, "Auto-resume exhausted \(autoResumeMaxRetries) retries, sending notification")
                    NotificationHelper.sendResumeNotification()
                    stopMicAvailabilityCheck()
                    // 保留会话状态，用户点击通知后仍可作为子录音恢复
                } else {
                    // 继续重试
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                        self?.startRecording(retryCount: retryCount + 1)
                    }
                }
            } else {
                // 非中断恢复场景：使用原有的 3 次重试逻辑
                let maxRetries = 3
                if nsError.code == 560557684 && retryCount < maxRetries {
                    LogManager.shared.warning(.recording, "Session activation failed, will retry in 1s (attempt \(retryCount + 1)/\(maxRetries))")
                    isPreparing = false
                    if isNewSession {
                        sessionBaseFileName = nil
                        sessionSegmentIndex = 0
                        sessionStartTime = nil
                        previousSegmentsDuration = 0
                        LogManager.shared.debug(.recording, "Rolled back new session state for retry")
                    } else {
                        sessionSegmentIndex -= 1
                        LogManager.shared.debug(.recording, "Rolled back segment index to \(sessionSegmentIndex) for retry")
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                        self?.startRecording(retryCount: retryCount + 1)
                    }
                } else {
                    showRecordingError(error.localizedDescription)
                    resetRecordingState()
                }
            }
        }
    }
    
    func pauseRecording() {
        guard isRecording && !isPaused else { return }
        isPaused = true
        pauseStartTime = Date()
        audioRecorder?.pause()
        stopTimer()
        WKInterfaceDevice.current().play(.click)
    }
    
    func resumeRecording() {
        guard isPaused else { return }
        isPaused = false
        if let pauseStart = pauseStartTime {
            pausedDuration += Date().timeIntervalSince(pauseStart)
        }
        audioRecorder?.record()
        startTimer()
        WKInterfaceDevice.current().play(.click)
    }
    
    func stopRecording() {
        guard isRecording else { return }
        print("🛑 [RecordingVM] stopRecording called")
        print("   pendingRecordingID: \(pendingRecordingID?.uuidString ?? "nil")")
        print("   pendingFileName: \(pendingFileName ?? "nil")")
        print("   elapsedSeconds: \(elapsedSeconds)")
        isRecording = false
        isPaused = false
        stopTimer()
        stopSafetyTimer()
        stopFileSizeTimer()  // 停止文件大小采样
        
        // 停止 ExtendedRuntimeSession
        extendedRuntimeManager.stopSession()
        audioRecorder?.stop()
        // 注意：不在这里重置 sessionBaseFileName / sessionSegmentIndex
        // 因为 audioRecorder.stop() 会触发 delegate 回调 → finalizeRecording()
        // finalizeRecording() 需要这些字段来生成正确的 conv_id 和 segment_index
        // 会话状态在 resetRecordingState() 中统一重置
        WKInterfaceDevice.current().play(.stop)
    }
    
    /// 中断时停止录音，但保留会话状态以便恢复为子录音
    private func stopRecordingForInterruption() {
        guard isRecording else { return }
        LogManager.shared.info(.recording, "stopRecordingForInterruption called (preserving session)")
        LogManager.shared.debug(.recording, "Session state - base: \(sessionBaseFileName ?? "nil"), segment: \(sessionSegmentIndex), elapsed: \(elapsedSeconds)s")
        
        // 保存当前会话状态
        previousSegmentsDuration += elapsedSeconds
        
        // 保存当前文件名用于上传
        let currentFileName = pendingFileName
        
        // 标记正在切分，避免 delegate 干扰
        isSplittingSegment = true
        
        // 先清除 handler，再 stop()——因为 stop() 可能同步触发 delegate
        splitCompletionHandler = nil
        
        isRecording = false
        isPaused = false
        stopTimer()
        stopSafetyTimer()
        // stopFileSizeTimer() 已停用 - ADTS 不需要 sidecar
        extendedRuntimeManager.stopSession()
        audioRecorder?.stop()
        
        // 等待录音器完成写入，然后处理文件
        // enqueueCompletedSegment 内部会调用 finalizeRecording
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, let fileName = currentFileName else { return }
            
            // 将中断时的录音加入 Vault 上传队列（内部会 finalize 文件）
            self.enqueueCompletedSegment(fileName: fileName)
            
            // 更新元数据：标记为中断状态（覆盖 enqueueCompletedSegment 中的 completed）
            self.updateMetadataSegmentInterrupted()
        }
        
        // 不重置 sessionBaseFileName, sessionSegmentIndex, sessionStartTime
        // 这样恢复时会继续作为子录音
        WKInterfaceDevice.current().play(.stop)
    }
    
    func handleRecordButtonTap() {
        if !isRecording && !isPaused { startRecording() }
        else if isPaused { resumeRecording() }
        else { stopRecording() }
    }
    
    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        LogManager.shared.info(.recording, "audioRecorderDidFinishRecording called, success: \(flag), isSplittingSegment: \(isSplittingSegment)")
        
        // 如果是 segment 切分触发的，不执行 finalizeRecording
        guard !isSplittingSegment else {
            LogManager.shared.debug(.recording, "Skipping finalizeRecording (segment splitting in progress)")
            // 事件驱动：在 delegate 真正回调时才释放标志
            isSplittingSegment = false
            let handler = splitCompletionHandler
            splitCompletionHandler = nil
            DispatchQueue.main.async { handler?() }
            return
        }
        
        DispatchQueue.main.async { self.finalizeRecording(success: flag) }
    }
    
    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        DispatchQueue.main.async {
            self.showInterruptionWarning = true
            self.interruptionMessage = "Encoding error occurred"
            self.finalizeRecording(success: false)
        }
    }
    
    private func finalizeRecording(success: Bool) {
        LogManager.shared.info(.recording, "finalizeRecording called, success: \(success), fileName: \(pendingFileName ?? "nil"), elapsed: \(elapsedSeconds)s")
        
        guard let recordingID = pendingRecordingID,
              let fileName = pendingFileName else {
            LogManager.shared.warning(.recording, "No pending recording to finalize")
            resetRecordingState()
            return
        }
        
        let tempURL = storage.tempRecordingURL(for: fileName)
        
        if elapsedSeconds < minimumRecordingDuration {
            try? FileManager.default.removeItem(at: tempURL)
            // 回滚已写入的会话元数据，避免脏数据残留
            rollbackMetadataForCurrentSegment()
            // 清理帧索引文件
            cleanupFrameIndex(for: fileName)
            showTooShortWarning()
            resetRecordingState()
            return
        }
        
        do {
            try storage.finalizeRecording(fileName: fileName)
        } catch {
            LogManager.shared.error(.recording, "Failed to finalize recording: \(error)")
            cleanupFrameIndex(for: fileName)
            resetRecordingState()
            return
        }
        
        let finalURL = storage.recordingURL(for: fileName)
        
        guard let fileSize = storage.fileSize(for: fileName) else {
            LogManager.shared.error(.recording, "Failed to get file size")
            cleanupFrameIndex(for: fileName)
            resetRecordingState()
            return
        }
        
        // 立即重置录音状态，避免 UI 卡顿
        let capturedRecordingID = recordingID
        let capturedFileName = fileName
        let capturedRecordingStartTime = recordingStartTime ?? Date()
        let capturedElapsedSeconds = elapsedSeconds
        let capturedSessionBaseFileName = sessionBaseFileName
        let capturedSessionSegmentIndex = sessionSegmentIndex
        let capturedSampleRate = sampleRate
        let capturedBitRate = bitRate
        let capturedChannels = channels
        
        // 正常结束：清理帧索引文件（不需要修复）
        cleanupFrameIndex(for: fileName)
        
        resetRecordingState()
        
        // 在后台线程计算 CRC32 并完成录音注册
        Task.detached { [weak self] in
            let crc32 = CRC32.calculate(at: finalURL) ?? 0
            
            // 上传到 Vault
            let baseName = capturedSessionBaseFileName ?? capturedFileName.replacingOccurrences(of: ".aac", with: "")
            let convId = "conv_\(baseName)"
            await VaultUploader.shared.enqueueUpload(
                convId: convId,
                segmentIndex: capturedSessionSegmentIndex,
                fileName: capturedFileName,
                recordedAt: capturedRecordingStartTime,
                durationMs: capturedElapsedSeconds * 1000
            )
            LogManager.shared.info(.recording, "Enqueued final segment for Vault upload: \(capturedFileName) (\(fileSize) bytes)")
            
            let recording = Recording(
                id: capturedRecordingID,
                fileName: capturedFileName,
                createdAt: capturedRecordingStartTime,
                duration: TimeInterval(capturedElapsedSeconds),
                sampleRate: Int(capturedSampleRate),
                bitRate: capturedBitRate,
                codec: "aac-lc",
                channels: capturedChannels,
                fileSize: fileSize,
                crc32: crc32
            )
            
            await MainActor.run {
                guard let self = self else { return }
                self.recordingManager.add(recording)
                LogManager.shared.info(.recording, "Recording finalized: \(capturedFileName), duration: \(capturedElapsedSeconds)s")
                
                // 更新元数据：标记 segment 完成
                self.updateMetadataSegmentCompleted(duration: capturedElapsedSeconds, fileSize: fileSize)
            }
        }
    }
    
    private func cleanupFrameIndex(for fileName: String) {
        let finalURL = storage.recordingURL(for: fileName)
        let indexURL = M4ARepairService.frameIndexURLFor(finalURL)
        try? FileManager.default.removeItem(at: indexURL)
    }
    
    private func resetRecordingState() {
        elapsedSeconds = 0
        recordingStartTime = nil
        pausedDuration = 0
        pauseStartTime = nil
        pendingRecordingID = nil
        pendingFileName = nil
        currentRecordingID = nil
        isPreparing = false
        audioRecorder = nil
        // 重置会话状态（分段录音相关）
        sessionBaseFileName = nil
        sessionSegmentIndex = 0
        sessionStartTime = nil
        previousSegmentsDuration = 0
        wasInterrupted = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    
    /// 将已完成的录音文件加入 Vault 上传队列，并注册到本地录音列表
    private func enqueueCompletedSegment(fileName: String) {
        // 先 finalize 临时文件
        do {
            try storage.finalizeRecording(fileName: fileName)
        } catch {
            LogManager.shared.error(.recording, "Failed to finalize segment for upload: \(error)")
            return
        }
        
        let finalURL = storage.recordingURL(for: fileName)
        
        guard let fileSize = storage.fileSize(for: fileName) else {
            LogManager.shared.error(.recording, "Failed to get file size for segment: \(fileName)")
            return
        }
        
        let crc32 = CRC32.calculate(at: finalURL) ?? 0
        
        // 注册到本地录音列表
        let recording = Recording(
            id: pendingRecordingID ?? UUID(),
            fileName: fileName,
            createdAt: recordingStartTime ?? Date(),
            duration: TimeInterval(elapsedSeconds),
            sampleRate: Int(sampleRate),
            bitRate: bitRate,
            codec: "aac-lc",
            channels: channels,
            fileSize: fileSize,
            crc32: crc32
        )
        recordingManager.add(recording)
        
        // 更新元数据：标记 segment 完成
        updateMetadataSegmentCompleted(duration: elapsedSeconds, fileSize: fileSize)
        
        // 加入 Vault 上传队列
        let baseName = sessionBaseFileName ?? fileName.replacingOccurrences(of: ".aac", with: "")
        let convId = "conv_\(baseName)"
        let uploadRecordedAt = sessionStartTime ?? Date()
        let uploadDurationMs = elapsedSeconds * 1000
        let uploadSegmentIndex = sessionSegmentIndex
        Task {
            await VaultUploader.shared.enqueueUpload(
                convId: convId,
                segmentIndex: uploadSegmentIndex,
                fileName: fileName,
                recordedAt: uploadRecordedAt,
                durationMs: uploadDurationMs
            )
        }
        LogManager.shared.info(.recording, "Enqueued segment for Vault upload: \(fileName)")
    }
    
    private func autoSplitRecording() {
        guard isRecording else { return }
        print("🔄 [RecordingVM] Auto-splitting at \(elapsedSeconds)s (segment \(sessionSegmentIndex))")
        previousSegmentsDuration += elapsedSeconds
        
        // 保存当前会话状态（不重置 sessionBaseFileName）
        let savedBase = sessionBaseFileName
        let savedStartTime = sessionStartTime
        let savedFileName = pendingFileName
        
        // 标记正在切分，避免 delegate 干扰
        isSplittingSegment = true
        
        // 先设置 completion handler，再 stop()——因为 stop() 可能同步触发 delegate
        splitCompletionHandler = { [weak self] in
            self?.startRecording()
        }
        
        // 停止当前录音但不重置会话
        isRecording = false
        isPaused = false
        stopTimer()
        stopSafetyTimer()
        audioRecorder?.stop()
        
        // 将已完成的文件加入 Vault 上传队列
        if let fileName = savedFileName {
            enqueueCompletedSegment(fileName: fileName)
        }
        
        // 恢复会话状态
        sessionBaseFileName = savedBase
        sessionStartTime = savedStartTime
    }
    
    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, let startTime = self.recordingStartTime else { return }
            let totalElapsed = Date().timeIntervalSince(startTime) - self.pausedDuration
            self.elapsedSeconds = Int(totalElapsed)
            
            if self.elapsedSeconds >= self.maxRecordingDurationSeconds {
                self.autoSplitRecording()
            }
        }
    }
    
    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
    
    private func startFileSizeTimer() {
        guard let fileName = pendingFileName else { return }
        let tempURL = storage.tempRecordingURL(for: fileName)
        let indexURL = M4ARepairService.frameIndexURLFor(storage.recordingURL(for: fileName))
        
        lastFileSizeSnapshot = 0
        
        fileSizeTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            
            // 读取当前文件大小
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path),
                  let currentSize = attrs[.size] as? Int64 else { return }
            
            // 计算增量
            let delta = currentSize - self.lastFileSizeSnapshot
            if delta > 0 && delta < 65536 {  // 合理范围：0 < delta < 64KB
                // 写入增量到索引文件（UInt16，最大 65535 字节）
                let frameSize = UInt16(min(delta, 65535))
                M4ARepairService.appendFrameSize(frameSize, to: indexURL)
            }
            
            self.lastFileSizeSnapshot = currentSize
        }
    }
    
    private func stopFileSizeTimer() {
        fileSizeTimer?.invalidate()
        fileSizeTimer = nil
        lastFileSizeSnapshot = 0
    }
    
    private func startSafetyTimer() {
        // 每 30 秒检查一次电量（原 5 秒过于频繁）
        WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
        safetyTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            self?.checkSafetyConditions()
        }
    }
    
    private func stopSafetyTimer() {
        safetyTimer?.invalidate()
        safetyTimer = nil
        WKInterfaceDevice.current().isBatteryMonitoringEnabled = false
    }
    
    private func checkSafetyConditions() {
        let device = WKInterfaceDevice.current()
        let batteryLevel = device.batteryLevel
        let isCharging = device.batteryState == .charging || device.batteryState == .full
        
        if !isCharging && batteryLevel >= 0 && batteryLevel <= criticalBatteryThreshold {
            LogManager.shared.warning(.recording, "Critical battery (\(Int(batteryLevel * 100))%), stopping recording")
            interruptionType = .lowBattery
            showInterruptionWarning = true
            interruptionMessage = "Critical battery - recording saved"
            stopRecording()
            return
        }
        
        showLowBatteryWarning = !isCharging && batteryLevel >= 0 && batteryLevel <= lowBatteryThreshold
        
        if showLowBatteryWarning {
            warningMessage = "Low battery: \(Int(batteryLevel * 100))%"
        } else {
            warningMessage = ""
        }
    }
    
    @objc private func handleAudioInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        
        if type == .began && isRecording {
            print("⚠️ ========== AUDIO INTERRUPTION BEGAN ==========")
            print("⚠️ [Interrupt] isRecording=\(isRecording), isPaused=\(isPaused)")
            print("⚠️ [Interrupt] Available keys: \(userInfo.keys.map { String(describing: $0) }.joined(separator: ", "))")
            
            let reasonValue = userInfo[AVAudioSessionInterruptionReasonKey] as? UInt
            let reason = AudioInterruptionReason(from: reasonValue)
            
            print("⚠️ [Interrupt] Reason value: \(reasonValue.map { String($0) } ?? "nil")")
            
            let device = WKInterfaceDevice.current()
            let batteryLevel = device.batteryLevel
            let isCharging = device.batteryState == .charging || device.batteryState == .full
            
            print("⚠️ [Interrupt] Battery: \(Int(batteryLevel * 100))%, charging: \(isCharging)")
            
            if !isCharging && batteryLevel >= 0 && batteryLevel <= lowBatteryThreshold {
                print("⚠️ [Interrupt] Resolved: Low battery caused interruption")
                interruptionType = .lowBattery
            } else if reason == .appWasSuspended {
                interruptionType = .audioInterrupted(reason: .appWasSuspended)
            } else {
                interruptionType = .audioInterrupted(reason: reason)
            }
            
            print("⚠️ [Interrupt] Final type: \(interruptionType.title)")
            print("⚠️ [Interrupt] canAutoResume: \(interruptionType.canAutoResume)")
            print("⚠️ [Interrupt] autoResumeAfterInterruption setting: \(autoResumeAfterInterruption)")
            
            showInterruptionWarning = true
            
            // 根据是否可自动恢复决定如何停止
            if autoResumeAfterInterruption && interruptionType.canAutoResume {
                // 可恢复的中断：保留会话状态，恢复时作为子录音
                // 自动恢复流程：
                // 1. 停止录音并保存文件（stopRecordingForInterruption）
                // 2. 启动麦克风可用性检测（startMicAvailabilityCheck）
                // 3. 麦克风空闲 5 秒后自动调用 dismissWarningAndResume()
                // 4. dismissWarningAndResume() 自动触发 startRecording() 恢复录音
                stopRecordingForInterruption()
                print("⚠️ [Interrupt] Will start mic availability check")
                wasInterrupted = true  // 标记为中断恢复
                autoResumeRetryCount = 0  // 重置重试计数器
                startMicAvailabilityCheck()
            } else {
                // 不可恢复的中断：完全停止
                stopRecording()
                print("⚠️ [Interrupt] Will NOT start mic check (autoResume=\(autoResumeAfterInterruption), canAutoResume=\(interruptionType.canAutoResume))")
            }
            print("⚠️ ========== INTERRUPTION HANDLING DONE ==========")
            
        } else if type == .ended {
            print("✅ ========== AUDIO INTERRUPTION ENDED ==========")
            print("✅ [Interrupt] showInterruptionWarning=\(showInterruptionWarning)")
            print("✅ [Interrupt] micCheckTimer running: \(micCheckTimer != nil)")
            
            if let options = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                let interruptionOptions = AVAudioSession.InterruptionOptions(rawValue: options)
                print("✅ [Interrupt] Options: shouldResume=\(interruptionOptions.contains(.shouldResume))")
                if interruptionOptions.contains(.shouldResume) {
                    print("✅ [Interrupt] Calling handleMicBecameAvailable from .ended")
                    handleMicBecameAvailable()
                }
            } else {
                print("✅ [Interrupt] No options provided, calling handleMicBecameAvailable")
                handleMicBecameAvailable()
            }
            print("✅ ========== INTERRUPTION END HANDLING DONE ==========")
        }
    }
    
    private func showTooShortWarning() {
        warningMessage = "Recording too short (min 10s)"
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.warningMessage = ""
        }
    }
    
    private func showRecordingError(_ message: String) {
        showInterruptionWarning = true
        interruptionMessage = message
        WKInterfaceDevice.current().play(.failure)
    }
    
    func dismissWarning() {
        print("🔕 [Dismiss] dismissWarning called (user cancelled, resetting session)")
        stopMicAvailabilityCheck()
        // 用户选择不恢复，重置会话状态
        sessionBaseFileName = nil
        sessionSegmentIndex = 0
        sessionStartTime = nil
        previousSegmentsDuration = 0
        wasInterrupted = false
        autoResumeRetryCount = 0
        NotificationHelper.cancelResumeNotification()
        showInterruptionWarning = false
        interruptionMessage = ""
    }
    
    func dismissWarningAndResume() {
        print("🔄 ========== DISMISS WARNING AND RESUME ==========")
        print("🔄 [Resume] autoResumeAfterInterruption=\(autoResumeAfterInterruption)")
        print("🔄 [Resume] interruptionType.canAutoResume=\(interruptionType.canAutoResume)")
        
        wasInterrupted = true  // 标记为中断恢复（用于发送通知）
        NotificationHelper.cancelResumeNotification()  // 取消已发送的通知
        
        let shouldResume = autoResumeAfterInterruption && interruptionType.canAutoResume
        showInterruptionWarning = false
        interruptionMessage = ""
        
        print("🔄 [Resume] shouldResume=\(shouldResume)")
        
        if shouldResume {
            // 只停 Timer，保持 ExtendedRuntimeSession 运行直到 startRecording() 接管
            stopMicCheckTimerOnly()
            print("🔄 [Resume] Will call startRecording in 0.5s (ExtendedRuntimeSession kept alive)")
            LogManager.shared.info(.recording, "Auto-resume: will restart recording in 0.5s")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                print("🔄 [Resume] Now calling startRecording")
                self?.startRecording()
            }
        } else {
            // 不恢复，完全停止
            stopMicAvailabilityCheck()
            print("🔄 [Resume] Not resuming")
            LogManager.shared.warning(.recording, "Auto-resume skipped: shouldResume=false")
        }
        print("🔄 ========== DISMISS DONE ==========")
    }
    
    // MARK: - Mic Availability Check
    
    private func startMicAvailabilityCheck() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.micCheckTimer == nil else {
                print("🎤 [MicCheck] startMicAvailabilityCheck skipped (timer already running or self nil)")
                return
            }
            print("🎤 ========== START MIC AVAILABILITY CHECK ==========")
            print("🎤 [MicCheck] Starting ExtendedRuntimeSession for background timer")
            
            // 保持 ExtendedRuntimeSession 运行，以便 Timer 在后台工作
            self.extendedRuntimeManager.startSession()
            
            print("🎤 [MicCheck] Starting 1s interval timer")
            self.micCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.checkMicAvailability()
            }
            print("🎤 ========== MIC CHECK STARTED ==========")
        }
    }
    
    private func stopMicAvailabilityCheck() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            
            let wasRunning = self.micCheckTimer != nil
            print("🎤 [MicCheck] stopMicAvailabilityCheck called, wasRunning=\(wasRunning)")
            
            self.micCheckTimer?.invalidate()
            self.micCheckTimer = nil
            self.micIdleStartTime = nil
            
            // 如果不在录音，停止 ExtendedRuntimeSession
            if !self.isRecording {
                print("🎤 [MicCheck] Not recording, stopping ExtendedRuntimeSession")
                self.extendedRuntimeManager.stopSession()
            }
        }
    }
    
    /// 只停止麦克风检测 Timer，但保持 ExtendedRuntimeSession 运行
    /// 用于自动恢复场景：需要 session 保活直到 startRecording() 接管
    private func stopMicCheckTimerOnly() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            
            let wasRunning = self.micCheckTimer != nil
            print("🎤 [MicCheck] stopMicCheckTimerOnly called, wasRunning=\(wasRunning)")
            
            self.micCheckTimer?.invalidate()
            self.micCheckTimer = nil
            self.micIdleStartTime = nil
            // 不停止 ExtendedRuntimeSession，让 startRecording() 接管
        }
    }
    
    private func checkMicAvailability() {
        let session = AVAudioSession.sharedInstance()
        
        let isOtherPlaying = session.isOtherAudioPlaying
        let shouldSilence = session.secondaryAudioShouldBeSilencedHint
        
        // 检查是否有其他音频在播放（表示麦克风仍被占用）
        if isOtherPlaying {
            print("🎤 [MicCheck] Other audio playing, resetting idle timer")
            micIdleStartTime = nil
            return
        }
        
        // 检查当前 audio session 是否被中断
        if shouldSilence {
            print("🎤 [MicCheck] Should silence hint, resetting idle timer")
            micIdleStartTime = nil
            return
        }
        
        // 麦克风当前空闲，开始或继续计时
        if micIdleStartTime == nil {
            micIdleStartTime = Date()
            print("🎤 [MicCheck] Mic appears idle, starting \(Int(micIdleRequiredSeconds))s countdown")
            return
        }
        
        // 检查是否已持续空闲足够时间
        let idleDuration = Date().timeIntervalSince(micIdleStartTime!)
        if idleDuration < micIdleRequiredSeconds {
            print("🎤 [MicCheck] Idle \(String(format: "%.1f", idleDuration))s / \(Int(micIdleRequiredSeconds))s")
            return
        }
        
        // 持续空闲足够时间，尝试激活确认
        print("🎤 [MicCheck] Idle time reached, attempting session activation")
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [])
            print("🎤 [MicCheck] setCategory succeeded")
            try session.setActive(true, options: [])
            print("🎤 [MicCheck] setActive(true) succeeded")
            try session.setActive(false, options: .notifyOthersOnDeactivation)
            print("🎤 [MicCheck] setActive(false) succeeded")
            
            print("✅ [MicCheck] Mic confirmed available after \(Int(micIdleRequiredSeconds))s idle")
            LogManager.shared.info(.recording, "Mic available after \(Int(micIdleRequiredSeconds))s idle, triggering auto-resume")
            DispatchQueue.main.async { [weak self] in
                self?.handleMicBecameAvailable()
            }
        } catch {
            print("❌ [MicCheck] Session activation failed: \(error.localizedDescription)")
            print("❌ [MicCheck] Resetting idle timer, will retry")
            micIdleStartTime = nil
        }
    }
    
    private func handleMicBecameAvailable() {
        print("🎤 ========== HANDLE MIC BECAME AVAILABLE ==========")
        print("🎤 [MicAvail] micCheckTimer running: \(micCheckTimer != nil)")
        print("🎤 [MicAvail] showInterruptionWarning: \(showInterruptionWarning)")
        print("🎤 [MicAvail] autoResumeAfterInterruption: \(autoResumeAfterInterruption)")
        print("🎤 [MicAvail] interruptionType.canAutoResume: \(interruptionType.canAutoResume)")
        
        // 防止重复调用：检查 timer 是否还在运行
        guard micCheckTimer != nil || showInterruptionWarning else {
            print("🎤 [MicAvail] Guard failed: no timer and no warning, returning")
            return
        }
        
        // 只停 Timer，保持 ExtendedRuntimeSession 运行
        // 确保后台场景下 startRecording() 能成功启动
        stopMicCheckTimerOnly()
        
        guard showInterruptionWarning,
              autoResumeAfterInterruption,
              interruptionType.canAutoResume else {
            print("🎤 [MicAvail] Conditions not met, not resuming")
            // 条件不满足时才完全停止 session
            extendedRuntimeManager.stopSession()
            return
        }
        
        print("🎤 [MicAvail] All conditions met, calling dismissWarningAndResume")
        LogManager.shared.info(.recording, "Auto-resume conditions met, automatically triggering resume button")
        dismissWarningAndResume()
        print("🎤 ========== MIC AVAILABLE HANDLING DONE ==========")
    }
    
    // MARK: - Long Press to Stop
    
    func startLongPressTimer() {
        guard isRecording && !isPreparingToStop else { return }
        
        isPreparingToStop = true
        stopProgress = 0
        
        stopHoldTimer?.invalidate()
        let startTime = Date()
        stopHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self = self, self.isPreparingToStop else {
                timer.invalidate()
                return
            }
            
            let elapsed = Date().timeIntervalSince(startTime)
            self.stopProgress = min(elapsed / self.stopHoldDuration, 1.0)
            
            if self.stopProgress >= 1.0 {
                timer.invalidate()
                self.completeLongPress()
            }
        }
    }
    
    func cancelLongPress() {
        guard isPreparingToStop else { return }
        stopHoldTimer?.invalidate()
        stopHoldTimer = nil
        isPreparingToStop = false
        stopProgress = 0
    }
    
    func completeLongPress() {
        stopHoldTimer?.invalidate()
        stopHoldTimer = nil
        isPreparingToStop = false
        stopProgress = 0
        stopRecording()
    }
    
    // MARK: - Recording Groups (cached for UI display)
    
    @Published private(set) var recordingGroups: [RecordingGroup] = []
    
    /// 重新计算录音分组（仅在 recordings 变化时调用）
    private func rebuildRecordingGroups() {
        var groupedByBase: [String: [Recording]] = [:]
        for recording in recordings {
            let base = recording.baseName
            groupedByBase[base, default: []].append(recording)
        }
        
        var groups: [RecordingGroup] = []
        for (_, recordingsInGroup) in groupedByBase {
            let sorted = recordingsInGroup.sorted { $0.segmentIndex < $1.segmentIndex }
            guard let main = sorted.first else { continue }
            let segments = Array(sorted.dropFirst())
            groups.append(RecordingGroup(mainRecording: main, segments: segments))
        }
        
        recordingGroups = groups.sorted { $0.mainRecording.createdAt > $1.mainRecording.createdAt }
    }
    
    func deleteRecordingGroup(_ group: RecordingGroup) {
        deleteRecording(group.mainRecording)
        for segment in group.segments {
            deleteRecording(segment)
        }
    }
    
    func deleteRecording(_ recording: Recording) {
        recordingManager.delete(recordingID: recording.id)
    }
    
    func getRecordingURL(for recording: Recording) -> URL {
        return storage.recordingURL(for: recording.fileName)
    }
    
    // MARK: - Upload Status
    
    /// 与服务端同步上传状态（下拉刷新 / 登录后自动调用）
    @Published var isSyncingUploadStatus = false
    
    func syncUploadStatus() async {
        await MainActor.run { isSyncingUploadStatus = true }
        await VaultUploader.shared.syncUploadStatus()
        await MainActor.run { isSyncingUploadStatus = false }
    }
    
    /// 查询录音上传状态
    func uploadStatus(for recording: Recording) -> UploadStatus {
        recording.uploadStatus
    }
    
    /// 查询录音是否已上传
    func isRecordingUploaded(_ recording: Recording) -> Bool {
        recording.uploadStatus == .uploaded
    }
    
    /// 手动重新触发录音上传（重置状态为 pending 并重新入队）
    func retryUpload(for recording: Recording) {
        RecordingManager.shared.updateUploadStatus(fileName: recording.fileName, status: .pending)
        VaultUploader.shared.retryUpload(fileName: recording.fileName)
    }
    
    /// 手动重新触发整个录音组的上传（所有未上传的子录音）
    func retryUploadGroup(_ group: RecordingGroup) {
        for recording in group.allRecordings where recording.uploadStatus != .uploaded {
            RecordingManager.shared.updateUploadStatus(fileName: recording.fileName, status: .pending)
            VaultUploader.shared.retryUpload(fileName: recording.fileName)
        }
    }
    
    // MARK: - Scene Phase Handling
    
    func handleScenePhaseChange(to newPhase: ScenePhase) {
        switch newPhase {
        case .active:
            if isRecording && isPaused {
                // Optionally auto-resume when app becomes active
            }
        case .inactive:
            break
        case .background:
            // Recording continues in background with extended runtime
            break
        @unknown default:
            break
        }
    }
    
    // MARK: - Startup Optimization
    
    /// 预热音频会话 - 在视图出现时调用，减少首次录音延迟
    /// 预热后立即释放音频会话，避免持续占用音频硬件耗电
    func warmUpAudioSession() {
        guard !isAudioSessionWarmedUp else { return }
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            let audioSession = AVAudioSession.sharedInstance()
            
            do {
                // 1. 设置并激活音频会话
                try audioSession.setCategory(.playAndRecord, mode: .default, options: [])
                try audioSession.setActive(true, options: [])
                
                // 2. 预热 AAC 编码器 - 创建临时 recorder
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("warmup_\(UUID().uuidString).aac")
                let settings: [String: Any] = [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: self.sampleRate,
                    AVNumberOfChannelsKey: self.channels,
                    AVEncoderBitRateKey: self.bitRate,
                    AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_VariableConstrained,
                    AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
                ]
                
                if let recorder = try? AVAudioRecorder(url: tempURL, settings: settings) {
                    recorder.prepareToRecord()
                    recorder.stop()
                }
                try? FileManager.default.removeItem(at: tempURL)
                
                // 3. 释放音频会话，避免持续占用音频硬件
                try audioSession.setActive(false, options: .notifyOthersOnDeactivation)
                
                // 4. 请求麦克风权限（不需要激活的音频会话）
                if #available(watchOS 10.0, *) {
                    AVAudioApplication.requestRecordPermission { _ in }
                } else {
                    audioSession.requestRecordPermission { _ in }
                }
                
                DispatchQueue.main.async {
                    self.isAudioSessionWarmedUp = true
                    print("✅ [RecordingVM] Audio session warm-up complete (session deactivated)")
                }
                
            } catch {
                // 预热失败也要尝试释放会话
                try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
                print("⚠️ [RecordingVM] Audio session warm-up failed: \(error)")
            }
        }
    }
    
    // MARK: - Orphaned Recording Recovery
    
    private func fixOrphanedRecordings() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            
            let fileManager = FileManager.default
            let tempDir = self.storage.tempDirectory
            
            guard fileManager.fileExists(atPath: tempDir.path) else { return }
            
            do {
                let files = try fileManager.contentsOfDirectory(
                    at: tempDir,
                    includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
                    options: [.skipsHiddenFiles]
                )
                
                // 临时文件以 _ 开头
                let orphanedFiles = files.filter { 
                    $0.pathExtension == "aac" && $0.lastPathComponent.hasPrefix("_")
                }
                
                for tempURL in orphanedFiles {
                    let tempFileName = tempURL.lastPathComponent
                    let fileName = String(tempFileName.dropFirst())
                    
                    // 获取文件信息用于诊断
                    let attrs = try? fileManager.attributesOfItem(atPath: tempURL.path)
                    let fileSize = (attrs?[.size] as? Int64) ?? 0
                    let createdAt = attrs?[.creationDate] as? Date
                    let modifiedAt = attrs?[.modificationDate] as? Date
                    
                    print("🔧 [RecordingVM] Found orphaned recording: \(tempFileName)")
                    print("   📊 Size: \(fileSize) bytes, Created: \(createdAt?.description ?? "unknown"), Modified: \(modifiedAt?.description ?? "unknown")")
                    print("   ⚠️ Possible cause: App was force-killed, system terminated, or device powered off during recording")
                    
                    // ADTS 恢复：截断尾部不完整帧
                    if let recoveredURL = ADTSVerificationService.recoverADTSFile(tempURL) {
                        print("   ✅ ADTS recovery successful: \(tempFileName)")
                        self.finalizeOrphanedFile(tempURL: recoveredURL, fileName: fileName)
                    } else {
                        print("   ❌ ADTS recovery failed, removing: \(tempFileName)")
                        try? fileManager.removeItem(at: tempURL)
                    }
                }
                
                if orphanedFiles.count > 0 {
                    print("✅ [RecordingVM] Processed \(orphanedFiles.count) orphaned recording(s)")
                }
                
            } catch {
                print("❌ [RecordingVM] Failed to scan for orphaned recordings: \(error)")
            }
        }
    }
    
    private func finalizeOrphanedFile(tempURL: URL, fileName: String) {
        let fileManager = FileManager.default
        
        do {
            try self.storage.finalizeRecording(fileName: fileName)
            
            let finalURL = self.storage.recordingURL(for: fileName)
            guard let fileSize = self.storage.fileSize(for: fileName) else {
                print("⚠️ [RecordingVM] Cannot get file size for orphaned: \(fileName)")
                return
            }
            
            let crc32 = CRC32.calculate(at: finalURL) ?? 0
            
            let attrs = try fileManager.attributesOfItem(atPath: finalURL.path)
            let createdAt = attrs[.creationDate] as? Date ?? Date()
            
            // 尝试获取实际时长
            var duration: TimeInterval = 0
            if let player = try? AVAudioPlayer(contentsOf: finalURL) {
                duration = player.duration
            } else {
                duration = TimeInterval(fileSize) / TimeInterval(self.bitRate / 8)
            }
            
            let recording = Recording(
                id: UUID(),
                fileName: fileName,
                createdAt: createdAt,
                duration: max(duration, 1),
                sampleRate: Int(self.sampleRate),
                bitRate: self.bitRate,
                codec: "aac-lc",
                channels: self.channels,
                fileSize: fileSize,
                crc32: crc32,
                uploadStatus: .pending
            )
            
            DispatchQueue.main.async {
                self.recordingManager.add(recording)
            }
            print("✅ [RecordingVM] Recovered orphaned recording: \(fileName)")
            
            // 加入 Vault 上传队列
            let baseName = recording.baseName
            let convId = "conv_\(baseName)"
            let durationMs = Int(max(duration, 1)) * 1000
            Task {
                await VaultUploader.shared.enqueueUpload(
                    convId: convId,
                    segmentIndex: recording.segmentIndex,
                    fileName: fileName,
                    recordedAt: createdAt,
                    durationMs: durationMs
                )
            }
            print("📤 [RecordingVM] Enqueued orphaned recording for Vault upload: \(fileName)")
            
        } catch {
            print("❌ [RecordingVM] Failed to finalize orphaned: \(error)")
        }
    }
    
    // MARK: - Session Metadata
    
    /// 写入或更新录音会话元数据（新会话创建文件，分段追加 segment）
    private func writeRecordingMetadata() {
        guard let baseName = sessionBaseFileName,
              let fileName = pendingFileName else { return }
        
        let now = Date()
        
        if sessionSegmentIndex == 0 {
            // 新会话：创建元数据文件
            let segment = SegmentMetadata(
                segmentIndex: 0,
                fileName: fileName,
                createdAt: now,
                status: .recording
            )
            let metadata = RecordingSessionMetadata(
                sessionId: baseName,
                sessionStartTime: sessionStartTime ?? now,
                segments: [segment]
            )
            storage.writeMetadata(metadata)
            LogManager.shared.info(.recording, "Created session metadata: \(baseName).json")
        } else {
            // 分段：追加 segment 到已有元数据
            guard var metadata = storage.readMetadata(for: baseName) else {
                LogManager.shared.warning(.recording, "Metadata not found for \(baseName), creating new")
                let segment = SegmentMetadata(
                    segmentIndex: sessionSegmentIndex,
                    fileName: fileName,
                    createdAt: now,
                    status: .recording
                )
                let metadata = RecordingSessionMetadata(
                    sessionId: baseName,
                    sessionStartTime: sessionStartTime ?? now,
                    segments: [segment]
                )
                storage.writeMetadata(metadata)
                return
            }
            let segment = SegmentMetadata(
                segmentIndex: sessionSegmentIndex,
                fileName: fileName,
                createdAt: now,
                status: .recording
            )
            metadata.segments.append(segment)
            storage.writeMetadata(metadata)
            LogManager.shared.info(.recording, "Appended segment \(sessionSegmentIndex) to metadata: \(baseName).json")
        }
    }
    
    /// 更新元数据中指定 segment 的完成信息
    private func updateMetadataSegmentCompleted(duration: Int, fileSize: Int64) {
        guard let baseName = sessionBaseFileName,
              var metadata = storage.readMetadata(for: baseName) else { return }
        
        if let index = metadata.segments.firstIndex(where: { $0.segmentIndex == sessionSegmentIndex }) {
            metadata.segments[index].duration = duration
            metadata.segments[index].fileSize = fileSize
            metadata.segments[index].status = .completed
            storage.writeMetadata(metadata)
            LogManager.shared.info(.recording, "Updated segment \(sessionSegmentIndex) status=completed in \(baseName).json")
        }
    }
    
    /// 回滚当前 segment 的元数据（录音太短被丢弃时调用）
    /// - segment 0 且无其他 segment：删除整个元数据文件
    /// - segment N：从 segments 数组中移除该条目
    private func rollbackMetadataForCurrentSegment() {
        guard let baseName = sessionBaseFileName else { return }
        
        guard var metadata = storage.readMetadata(for: baseName) else {
            // 元数据文件不存在，无需回滚
            return
        }
        
        // 移除当前 segment
        metadata.segments.removeAll { $0.segmentIndex == sessionSegmentIndex }
        
        if metadata.segments.isEmpty {
            // 没有任何有效 segment，删除整个元数据文件
            storage.deleteMetadata(for: baseName)
            LogManager.shared.info(.recording, "Rolled back metadata: deleted \(baseName).json (no segments left)")
        } else {
            // 还有其他 segment，保存更新后的元数据
            storage.writeMetadata(metadata)
            LogManager.shared.info(.recording, "Rolled back segment \(sessionSegmentIndex) from \(baseName).json")
        }
    }
    
    /// 更新元数据中指定 segment 的中断状态
    private func updateMetadataSegmentInterrupted() {
        guard let baseName = sessionBaseFileName,
              var metadata = storage.readMetadata(for: baseName) else { return }
        
        if let index = metadata.segments.firstIndex(where: { $0.segmentIndex == sessionSegmentIndex }) {
            metadata.segments[index].status = .interrupted
            storage.writeMetadata(metadata)
            LogManager.shared.info(.recording, "Updated segment \(sessionSegmentIndex) status=interrupted in \(baseName).json")
        }
    }
}

enum RecordingViewState {
    case ready
    case recording
    case paused
}

// MARK: - Interruption Type

enum InterruptionType: Equatable {
    case audioInterrupted(reason: AudioInterruptionReason)
    case lowBattery
    case lowStorage
    case encodeError
    case tooShort
    case forceKilled  // App 被强制终止
    case systemTerminated  // 系统终止（内存压力等）
    case devicePoweredOff  // 设备关机/没电
    
    var title: String {
        switch self {
        case .audioInterrupted: return "RECORDING INTERRUPTED"
        case .lowBattery: return "LOW BATTERY"
        case .lowStorage: return "STORAGE FULL"
        case .encodeError: return "ENCODE ERROR"
        case .tooShort: return "TOO SHORT"
        case .forceKilled: return "APP TERMINATED"
        case .systemTerminated: return "SYSTEM INTERRUPTED"
        case .devicePoweredOff: return "DEVICE POWERED OFF"
        }
    }
    
    var message: String {
        switch self {
        case .audioInterrupted(let reason):
            return "Reason: \(reason.displayName)\nAudio saved automatically"
        case .lowBattery:
            return "Battery critically low\nRecording auto-saved"
        case .lowStorage:
            return "Storage space full\nRecording auto-saved"
        case .encodeError:
            return "Encoding failed\nPartial data recovered"
        case .tooShort:
            return "Recording must be\nat least 10 seconds"
        case .forceKilled:
            return "App was closed\nRecording recovered"
        case .systemTerminated:
            return "System freed resources\nRecording recovered"
        case .devicePoweredOff:
            return "Device powered off\nRecording recovered"
        }
    }
    
    var canAutoResume: Bool {
        switch self {
        case .audioInterrupted(let reason):
            // 仅特定中断原因支持自动恢复
            return reason.canAutoResume
        default:
            return false
        }
    }
    
    var recordingSaved: Bool {
        switch self {
        case .tooShort:
            return false
        default:
            return true
        }
    }
}

// MARK: - Audio Interruption Reason

/// 音频中断原因
/// 注意：Apple 官方 AVAudioSession.InterruptionReason 只有以下几个值：
/// - default (0): 系统激活另一个音频会话（Siri、电话、闹钟等都是这个）
/// - builtInMicMuted (1): 内置麦克风被静音（如 iPad Smart Folio 盖上）
/// - routeDisconnected (2): 音频路由断开（iOS 17+/watchOS 10+）
/// - sceneWasBackgrounded (3): 场景进入后台（仅 visionOS）
/// - appWasSuspended: App 被挂起（已废弃，用 wasSuspendedKey 代替）
enum AudioInterruptionReason: Equatable {
    case unknown              // 未提供原因值
    case `default`            // rawValue=0: 另一个音频会话激活（Siri/电话/闹钟/音乐等）
    case builtInMicMuted      // rawValue=1: 内置麦克风被静音
    case routeDisconnected    // rawValue=2: 音频路由断开
    case sceneWasBackgrounded // rawValue=3: 场景进入后台（visionOS）
    case appWasSuspended      // 从 wasSuspendedKey 获取，App 被挂起
    case other(code: UInt)    // 未知的 rawValue
    
    var displayName: String {
        switch self {
        case .unknown: return "Unknown"
        case .default: return "Another Audio Session"  // Siri/电话/闹钟等
        case .builtInMicMuted: return "Mic Muted"
        case .routeDisconnected: return "Route Disconnected"
        case .sceneWasBackgrounded: return "Scene Backgrounded"
        case .appWasSuspended: return "App Suspended"
        case .other(let code): return "System (\(code))"
        }
    }
    
    /// 是否支持自动恢复（含通知回退）
    var canAutoResume: Bool {
        switch self {
        case .default, .unknown:
            // default 包含 Siri/电话/闹钟等，这些结束后通常可以恢复
            return true
        case .builtInMicMuted, .routeDisconnected, .sceneWasBackgrounded, .appWasSuspended, .other:
            // 这些情况大概率无法自动恢复
            return false
        }
    }
    
    init(from reasonValue: UInt?) {
        guard let value = reasonValue else {
            self = .unknown
            return
        }
        // 根据 Apple 官方文档的 rawValue 定义
        switch value {
        case 0: self = .default
        case 1: self = .builtInMicMuted
        case 2: self = .routeDisconnected
        case 3: self = .sceneWasBackgrounded
        default: self = .other(code: value)
        }
    }
}

// MARK: - Recording Group

struct RecordingGroup: Identifiable {
    let id: UUID
    let mainRecording: Recording
    var segments: [Recording]
    
    init(mainRecording: Recording, segments: [Recording] = []) {
        self.id = mainRecording.id
        self.mainRecording = mainRecording
        self.segments = segments
    }
    
    var totalDuration: Int {
        Int(mainRecording.duration) + segments.reduce(0) { $0 + Int($1.duration) }
    }
    
    var totalCount: Int {
        1 + segments.count
    }
    
    var allRecordings: [Recording] {
        [mainRecording] + segments
    }
}
