//
//  RecordingViewModel.swift
//  Hemory Watch App
//

import Foundation
import SwiftUI
import AVFoundation
import Combine
import WatchKit
import WidgetKit

class RecordingViewModel: NSObject, ObservableObject, AVAudioRecorderDelegate {
    
    @Published var isRecording = false
    @Published var isPaused = false
    @Published var elapsedSeconds = 0
    @Published var currentRecordingID: UUID?
    @Published var showLowBatteryWarning = false
    @Published var showInterruptionWarning = false
    @Published private(set) var isInitialized = false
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
    
    // Schedule stop overlay
    @Published var showScheduleStopOverlay = false
    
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
    private var runtimeRestartCount = 0  // ExtendedRuntime 重启计数，防止无限循环
    private var isSplittingSegment = false  // 标记是否正在切分 segment（避免 delegate 干扰）
    private var splitCompletionHandler: (() -> Void)?  // delegate 回调后执行的后续操作
    private var splitTimeoutWorkItem: DispatchWorkItem?  // delegate 超时保护
    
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
    private var rebuildGroupsWorkItem: DispatchWorkItem?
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
        setupScheduleObservers()
        
        // 延迟执行后台任务，避免与 UI 首帧渲染争抢内存
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            self?.fixOrphanedRecordings()
        }
    }
    
    private func setupScheduleObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScheduledStart),
            name: .scheduledRecordingStart,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScheduledStop),
            name: .scheduledRecordingStop,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStopBeforeMigration),
            name: .stopRecordingBeforeMigration,
            object: nil
        )
    }
    
    @objc private func handleScheduledStart() {
        DispatchQueue.main.async { [weak self] in
            self?.startScheduledRecording()
        }
    }
    
    @objc private func handleScheduledStop() {
        DispatchQueue.main.async { [weak self] in
            self?.requestScheduledStop()
        }
    }
    
    @objc private func handleStopBeforeMigration() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isRecording else { return }
            LogManager.shared.info(.recording, "RecordingViewModel: stopping recording before migration")
            self.stopRecording()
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
        // Session 即将过期时（剩余 ~30s）：先续期 session，再切分录音
        // 关键：必须在旧 session 过期前启动新 session，否则后台执行权限丢失
        extendedRuntimeManager.onSessionWillExpire = { [weak self] in
            guard let self = self, self.isRecording else { return }
            LogManager.shared.warning(.runtime, "RecordingViewModel: extended runtime session expiring (~30s left), renewing session FIRST then splitting...")
            // 1. 强制启动新 session（旧 session 还有 ~30s，足够完成切分）
            self.extendedRuntimeManager.startSession(force: true)
            // 2. 执行无缝切分
            self.seamlessSplitRecording()
        }
        
        // Session 意外结束时尝试重启（限制重试次数，避免无限循环）
        extendedRuntimeManager.onSessionDidEnd = { [weak self] error in
            guard let self = self, self.isRecording else { return }
            self.runtimeRestartCount += 1
            let maxRetries = 3
            guard self.runtimeRestartCount <= maxRetries else {
                LogManager.shared.warning(.runtime, "RecordingViewModel: extended runtime restart limit reached (\(maxRetries)), giving up")
                return
            }
            let delay = Double(self.runtimeRestartCount) * 2.0
            LogManager.shared.warning(.runtime, "RecordingViewModel: extended runtime session ended, retry \(self.runtimeRestartCount)/\(maxRetries) in \(Int(delay))s")
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, self.isRecording else { return }
                self.extendedRuntimeManager.startSession()
            }
        }
    }
    
    private func setupRecordingManagerObserver() {
        // 订阅 RecordingManager 的变化，触发 UI 刷新 + 重建分组缓存
        recordingManager.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
                // 防抖：延迟重建分组，避免频繁计算
                self?.scheduleRebuildRecordingGroups()
            }
            .store(in: &cancellables)
        
        // 初始构建
        rebuildRecordingGroups()
    }
    
    /// 防抖：延迟重建录音分组，避免批量更新时频繁计算
    private func scheduleRebuildRecordingGroups() {
        // 取消之前的任务
        rebuildGroupsWorkItem?.cancel()
        
        // 创建新任务，延迟 0.3 秒执行
        let workItem = DispatchWorkItem { [weak self] in
            self?.rebuildRecordingGroups()
        }
        rebuildGroupsWorkItem = workItem
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }
    
    func startRecording(retryCount: Int = 0) {
        guard !isRecording && !isPreparing else {
            LogManager.shared.warning(.recording, "startRecording called but already recording or preparing")
            return
        }
        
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
            LogManager.shared.info(.recording, "startRecording: NEW SESSION - baseName=\(sessionBaseFileName!), fileName=\(fileName)")
        } else {
            // 分段录音 - 使用 _01, _02 后缀
            sessionSegmentIndex += 1
            fileName = "\(sessionBaseFileName!)_\(String(format: "%02d", sessionSegmentIndex)).aac"
            LogManager.shared.info(.recording, "startRecording: SEGMENT - baseName=\(sessionBaseFileName!), segment=\(sessionSegmentIndex), fileName=\(fileName)")
        }
        
        pendingRecordingID = recordingID
        pendingFileName = fileName
        currentRecordingID = recordingID
        currentSegmentIndex = sessionSegmentIndex
        
        let fileURL = storage.tempRecordingURL(for: fileName)
        LogManager.shared.info(.recording, "startRecording: recordingID=\(recordingID.uuidString), fileName=\(fileName), segment=\(sessionSegmentIndex), retry=\(retryCount), fileURL=\(fileURL.path)")
        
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
            
            LogManager.shared.info(.recording, "startRecording: audioSession state - category=\(audioSession.category.rawValue), mode=\(audioSession.mode.rawValue), isOtherAudioPlaying=\(audioSession.isOtherAudioPlaying), sampleRate=\(audioSession.sampleRate), inputAvailable=\(audioSession.isInputAvailable), currentRoute.inputs=\(audioSession.currentRoute.inputs.map { "\($0.portType.rawValue)(\($0.portName))" }), currentRoute.outputs=\(audioSession.currentRoute.outputs.map { "\($0.portType.rawValue)(\($0.portName))" })")
            
            // segment split 时音频会话已在正确状态，跳过重配置避免后台 activate 失败
            if isNewSession || audioSession.category != .playAndRecord {
                try audioSession.setCategory(.playAndRecord, mode: .default, options: [])
                try audioSession.setActive(true, options: [])
                LogManager.shared.debug(.recording, "startRecording: audioSession activated, inputAvailable=\(audioSession.isInputAvailable)")
            } else {
                LogManager.shared.debug(.recording, "startRecording: reusing active audioSession for segment split")
            }
            
            let recorder = try AVAudioRecorder(url: fileURL, settings: settings)
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            
            let prepareOK = recorder.prepareToRecord()
            let recordOK = prepareOK ? recorder.record() : false
            LogManager.shared.info(.recording, "startRecording: prepareToRecord=\(prepareOK), record=\(recordOK)")
            
            if prepareOK && recordOK {
                audioRecorder = recorder
                recordingStartTime = startTime
                isRecording = true
                isPaused = false
                isPreparing = false  // 准备完成
                wasInterrupted = false  // 成功开始录音，重置中断标志
                
                // 清理旧告警状态，避免残留的中断警告触发假恢复
                showInterruptionWarning = false
                interruptionMessage = ""
                NotificationHelper.cancelResumeNotification()
                
                elapsedSeconds = 0
                pausedDuration = 0
                
                WidgetSharedState.write(state: .recording, startTime: startTime, elapsed: previousSegmentsDuration)
                startTimer()
                startSafetyTimer()
                // startFileSizeTimer() 已停用 - ADTS 不需要 sidecar
                // 启动 ExtendedRuntimeSession 保持后台运行
                runtimeRestartCount = 0
                extendedRuntimeManager.startSession()
                WKInterfaceDevice.current().play(.start)
                LogManager.shared.info(.recording, "Recording started successfully: \(fileName)")
                
                // 写入元数据文件
                writeRecordingMetadata()
            } else {
                let audioSession = AVAudioSession.sharedInstance()
                LogManager.shared.error(.recording, "startRecording FAILED: prepareToRecord=\(prepareOK), record=\(recordOK), fileExists=\(FileManager.default.fileExists(atPath: fileURL.path)), inputAvailable=\(audioSession.isInputAvailable), isOtherAudioPlaying=\(audioSession.isOtherAudioPlaying), category=\(audioSession.category.rawValue), route.inputs=\(audioSession.currentRoute.inputs.map { $0.portType.rawValue }), wasInterrupted=\(wasInterrupted), isSplittingSegment=\(isSplittingSegment)")
                throw NSError(domain: "RecordingError", code: -1)
            }
        } catch {
            let nsError = error as NSError
            LogManager.shared.error(.recording, "Start recording failed: \(nsError.domain) code=\(nsError.code) - \(error.localizedDescription), isNewSession=\(isNewSession), wasInterrupted=\(wasInterrupted), sessionBase=\(sessionBaseFileName ?? "nil"), segment=\(sessionSegmentIndex), retryCount=\(retryCount)")
            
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
                    LogManager.shared.warning(.recording, "Auto-resume failed after \(autoResumeRetryCount) retries, sending notification. Session preserved: base=\(sessionBaseFileName ?? "nil"), segment=\(sessionSegmentIndex)")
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
                // 非中断恢复场景：对 session activation 失败、prepareToRecord 失败、segment split 失败均重试
                let maxRetries = 3
                let isSegmentSplit = !isNewSession && sessionBaseFileName != nil
                let isRetryableError = nsError.code == 560557684 || nsError.code == -1 || isSegmentSplit
                if isRetryableError && retryCount < maxRetries {
                    let reason = isSegmentSplit ? "Segment start failed" : (nsError.code == -1 ? "prepareToRecord/record failed" : "Session activation failed")
                    // 递增延迟：1.0s, 2.0s, 3.0s，给 watchOS 足够时间释放音频硬件
                    let delay: TimeInterval = Double(retryCount + 1) * 1.0
                    LogManager.shared.warning(.recording, "\(reason), will retry in \(delay)s (attempt \(retryCount + 1)/\(maxRetries))")
                    isPreparing = false
                    // 清理失败的临时文件，为重试创造干净环境（不 deactivate 音频会话，后台无法重新 activate）
                    if isSegmentSplit, let fn = pendingFileName {
                        let tempURL = storage.tempRecordingURL(for: fn)
                        try? FileManager.default.removeItem(at: tempURL)
                        LogManager.shared.debug(.recording, "Retry cleanup: removed temp file \(fn)")
                    }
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
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.startRecording(retryCount: retryCount + 1)
                    }
                } else {
                    LogManager.shared.error(.recording, "Start recording GIVING UP: retryCount=\(retryCount), errorCode=\(nsError.code), isSegmentSplit=\(isSegmentSplit), sessionBase=\(sessionBaseFileName ?? "nil"), segment=\(sessionSegmentIndex) — resetting state")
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
        WidgetSharedState.write(state: .paused, elapsed: totalSessionElapsedSeconds)
        WKInterfaceDevice.current().play(.click)
    }
    
    func resumeRecording() {
        guard isPaused else { return }
        isPaused = false
        if let pauseStart = pauseStartTime {
            pausedDuration += Date().timeIntervalSince(pauseStart)
        }
        audioRecorder?.record()
        WidgetSharedState.write(state: .recording, startTime: Date(), elapsed: totalSessionElapsedSeconds)
        startTimer()
        WKInterfaceDevice.current().play(.click)
    }
    
    func stopRecording() {
        guard isRecording else {
            LogManager.shared.warning(.recording, "stopRecording called but not recording")
            return
        }
        LogManager.shared.info(.recording, "stopRecording called - pendingRecordingID=\(pendingRecordingID?.uuidString ?? "nil"), pendingFileName=\(pendingFileName ?? "nil"), elapsedSeconds=\(elapsedSeconds), totalSession=\(totalSessionElapsedSeconds)")
        isRecording = false
        isPaused = false
        stopTimer()
        stopSafetyTimer()
        stopFileSizeTimer()  // 停止文件大小采样
        
        // 停止录音 ExtendedRuntimeSession（上传 session 在 enqueueUpload 时自动启动）
        extendedRuntimeManager.stopSession()
        audioRecorder?.stop()
        // 注意：不在这里重置 sessionBaseFileName / sessionSegmentIndex
        // 因为 audioRecorder.stop() 会触发 delegate 回调 → finalizeRecording()
        // finalizeRecording() 需要这些字段来生成正确的 conv_id 和 segment_index
        // 会话状态在 resetRecordingState() 中统一重置
        WKInterfaceDevice.current().play(.stop)
        
        // 如果在调度时段内手动停止，标记避免自动重启
        RecordingScheduleService.shared.markManualStop()
    }
    
    // MARK: - Scheduled Recording
    
    /// 调度触发的录音启动入口 — 等待初始化完成后再启动
    func startScheduledRecording() {
        guard !isRecording, !isPreparing else {
            LogManager.shared.debug(.recording, "startScheduledRecording: already recording or preparing, skip")
            return
        }
        
        if isInitialized {
            LogManager.shared.info(.recording, "startScheduledRecording: starting scheduled recording")
            startRecording()
        } else {
            LogManager.shared.info(.recording, "startScheduledRecording: waiting for initialization...")
            waitForInitializationThenRecord()
        }
    }
    
    /// 等待初始化完成后启动录音，最多等 8 秒
    private func waitForInitializationThenRecord() {
        let maxWait: TimeInterval = 8.0
        let interval: TimeInterval = 0.5
        let startTime = Date()
        
        func check() {
            guard !isRecording, !isPreparing else {
                LogManager.shared.debug(.recording, "startScheduledRecording: already recording during wait, skip")
                return
            }
            if isInitialized {
                LogManager.shared.info(.recording, "startScheduledRecording: initialization complete, starting recording")
                startRecording()
            } else if Date().timeIntervalSince(startTime) >= maxWait {
                LogManager.shared.warning(.recording, "startScheduledRecording: initialization timeout, starting anyway")
                startRecording()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
                    check()
                }
            }
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            check()
        }
    }
    
    /// 调度触发的停止请求 — 显示倒计时覆盖层
    func requestScheduledStop() {
        guard isRecording else {
            LogManager.shared.debug(.recording, "requestScheduledStop: not recording, skip")
            return
        }
        LogManager.shared.info(.recording, "requestScheduledStop: showing stop overlay")
        showScheduleStopOverlay = true
    }
    
    /// 中断时停止录音，但保留会话状态以便恢复为子录音
    private func stopRecordingForInterruption() {
        guard isRecording else {
            LogManager.shared.warning(.recording, "stopRecordingForInterruption: not recording, skip")
            return
        }
        let device = WKInterfaceDevice.current()
        LogManager.shared.info(.recording, "=== STOP FOR INTERRUPTION === base=\(sessionBaseFileName ?? "nil"), segment=\(sessionSegmentIndex), elapsed=\(elapsedSeconds)s, totalSession=\(totalSessionElapsedSeconds)s, battery=\(Int(device.batteryLevel * 100))%, runtimeActive=\(extendedRuntimeManager.isRunning), interruptionType=\(interruptionType.title)")
        
        // 保存当前会话状态
        previousSegmentsDuration += elapsedSeconds
        
        // 保存当前文件名用于上传
        let currentFileName = pendingFileName
        
        // 标记正在切分，避免 delegate 干扰
        isSplittingSegment = true
        
        // 先清除 handler 和超时保护，再 stop()——因为 stop() 可能同步触发 delegate
        splitCompletionHandler = nil
        splitTimeoutWorkItem?.cancel()
        splitTimeoutWorkItem = nil
        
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
        LogManager.shared.info(.recording, "=== DELEGATE: audioRecorderDidFinishRecording === success=\(flag), isSplittingSegment=\(isSplittingSegment), hasCompletionHandler=\(splitCompletionHandler != nil), isRecording=\(isRecording), pendingFileName=\(pendingFileName ?? "nil"), isCurrentRecorder=\(recorder === audioRecorder)")
        
        // 无缝切分场景：旧 recorder 的回调，self.audioRecorder 已指向新 recorder
        // 直接忽略，不要清除 audioRecorder 引用
        if recorder !== audioRecorder && audioRecorder != nil {
            LogManager.shared.info(.recording, "DELEGATE: old recorder callback during seamless split - ignoring (new recorder already active)")
            // 清理 split 状态（如果还在）
            if isSplittingSegment {
                splitTimeoutWorkItem?.cancel()
                splitTimeoutWorkItem = nil
                isSplittingSegment = false
                let handler = splitCompletionHandler
                splitCompletionHandler = nil
                if let handler = handler {
                    DispatchQueue.main.async { handler() }
                }
            }
            return
        }
        
        // Legacy split 场景：isSplittingSegment 标记下的旧流程
        guard !isSplittingSegment else {
            LogManager.shared.info(.recording, "DELEGATE: legacy split mode - releasing recorder, keeping audio session active")
            audioRecorder = nil
            splitTimeoutWorkItem?.cancel()
            splitTimeoutWorkItem = nil
            isSplittingSegment = false
            let handler = splitCompletionHandler
            splitCompletionHandler = nil
            DispatchQueue.main.async { handler?() }
            return
        }
        
        DispatchQueue.main.async { self.finalizeRecording(success: flag) }
    }
    
    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        let nsError = error as? NSError
        LogManager.shared.error(.recording, "=== ENCODE ERROR === error=\(error?.localizedDescription ?? "nil"), domain=\(nsError?.domain ?? "nil"), code=\(nsError?.code ?? 0), isRecording=\(isRecording), pendingFileName=\(pendingFileName ?? "nil"), sessionBase=\(sessionBaseFileName ?? "nil"), segment=\(sessionSegmentIndex)")
        DispatchQueue.main.async {
            self.showInterruptionWarning = true
            self.interruptionMessage = "Encoding error occurred"
            self.finalizeRecording(success: false)
        }
    }
    
    private func finalizeRecording(success: Bool) {
        LogManager.shared.info(.recording, "finalizeRecording called - success=\(success), fileName=\(pendingFileName ?? "nil"), elapsed=\(elapsedSeconds)s, segment=\(sessionSegmentIndex)")
        
        guard let recordingID = pendingRecordingID,
              let fileName = pendingFileName else {
            LogManager.shared.warning(.recording, "finalizeRecording: no pending recording to finalize (pendingRecordingID=\(pendingRecordingID?.uuidString ?? "nil"), pendingFileName=\(pendingFileName ?? "nil"))")
            resetRecordingState()
            return
        }
        
        let tempURL = storage.tempRecordingURL(for: fileName)
        
        if elapsedSeconds < minimumRecordingDuration {
            LogManager.shared.warning(.recording, "finalizeRecording: recording too short (\(elapsedSeconds)s < \(minimumRecordingDuration)s), discarding \(fileName)")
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
            LogManager.shared.error(.recording, "finalizeRecording: failed to finalize \(fileName): \(error.localizedDescription)")
            cleanupFrameIndex(for: fileName)
            resetRecordingState()
            return
        }
        
        let finalURL = storage.recordingURL(for: fileName)
        
        guard let fileSize = storage.fileSize(for: fileName) else {
            LogManager.shared.error(.recording, "finalizeRecording: failed to get file size for \(fileName)")
            cleanupFrameIndex(for: fileName)
            resetRecordingState()
            return
        }
        
        LogManager.shared.info(.recording, "finalizeRecording: \(fileName) finalized, fileSize=\(fileSize) bytes (\(String(format: "%.2f", Double(fileSize) / 1024.0)) KB)")
        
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
        
        // 在后台线程完成录音注册（CRC32 在 uploadToVault 时计算，避免重复 IO）
        Task.detached { [weak self] in
            let baseName = capturedSessionBaseFileName ?? capturedFileName.replacingOccurrences(of: ".aac", with: "")
            let convId = "conv_\(baseName)"
            await VaultUploader.shared.enqueueUpload(
                convId: convId,
                segmentIndex: capturedSessionSegmentIndex,
                fileName: capturedFileName,
                recordedAt: capturedRecordingStartTime,
                durationMs: capturedElapsedSeconds * 1000,
                isLastSegment: true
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
                crc32: nil,
                userId: (try? WatchKeychainService.shared.getUserData()?.appleUserId) ?? "unassigned"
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
        LogManager.shared.info(.recording, "=== RESET RECORDING STATE === previous: sessionBase=\(sessionBaseFileName ?? "nil"), segment=\(sessionSegmentIndex), elapsed=\(elapsedSeconds)s, wasInterrupted=\(wasInterrupted), pendingFileName=\(pendingFileName ?? "nil")")
        elapsedSeconds = 0
        recordingStartTime = nil
        pausedDuration = 0
        pauseStartTime = nil
        pendingRecordingID = nil
        pendingFileName = nil
        currentRecordingID = nil
        isPreparing = false
        audioRecorder = nil
        // 清理 split 相关状态
        splitTimeoutWorkItem?.cancel()
        splitTimeoutWorkItem = nil
        splitCompletionHandler = nil
        isSplittingSegment = false
        // 重置会话状态（分段录音相关）
        sessionBaseFileName = nil
        sessionSegmentIndex = 0
        sessionStartTime = nil
        previousSegmentsDuration = 0
        wasInterrupted = false
        WidgetSharedState.write(state: .ready)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    
    /// 将已完成的录音文件加入 Vault 上传队列，并注册到本地录音列表
    /// 使用显式参数，避免在无缝切分时读到已被覆盖的实例变量
    private func enqueueCompletedSegment(
        fileName: String,
        recordingID: UUID? = nil,
        startTime: Date? = nil,
        duration: Int? = nil,
        segmentIndex: Int? = nil
    ) {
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
        
        let actualID = recordingID ?? pendingRecordingID ?? UUID()
        let actualStartTime = startTime ?? recordingStartTime ?? Date()
        let actualDuration = duration ?? elapsedSeconds
        let actualSegmentIndex = segmentIndex ?? sessionSegmentIndex
        
        let recording = Recording(
            id: actualID,
            fileName: fileName,
            createdAt: actualStartTime,
            duration: TimeInterval(actualDuration),
            sampleRate: Int(sampleRate),
            bitRate: bitRate,
            codec: "aac-lc",
            channels: channels,
            fileSize: fileSize,
            crc32: nil,
            userId: (try? WatchKeychainService.shared.getUserData()?.appleUserId) ?? "unassigned"
        )
        recordingManager.add(recording)
        
        // 更新元数据：标记 segment 完成
        updateMetadataSegmentCompleted(duration: actualDuration, fileSize: fileSize, segmentIdx: actualSegmentIndex)
        
        // 加入 Vault 上传队列
        let baseName = sessionBaseFileName ?? fileName.replacingOccurrences(of: ".aac", with: "")
        let convId = "conv_\(baseName)"
        let uploadRecordedAt = sessionStartTime ?? Date()
        let uploadDurationMs = actualDuration * 1000
        Task {
            await VaultUploader.shared.enqueueUpload(
                convId: convId,
                segmentIndex: actualSegmentIndex,
                fileName: fileName,
                recordedAt: uploadRecordedAt,
                durationMs: uploadDurationMs,
                isLastSegment: false
            )
        }
        LogManager.shared.info(.recording, "Enqueued segment for Vault upload: \(fileName)")
    }
    
    /// 无缝切分录音：先创建新 recorder 并开始录音，再停止旧 recorder
    /// 这样音频会话始终保持 active，避免后台 setActive 失败
    private func seamlessSplitRecording() {
        guard isRecording else { return }
        
        // 防重入
        guard !isSplittingSegment else {
            LogManager.shared.warning(.recording, "seamlessSplitRecording: already splitting, skip")
            return
        }
        
        let device = WKInterfaceDevice.current()
        LogManager.shared.info(.recording, "=== SEAMLESS SPLIT BEGIN === elapsed=\(elapsedSeconds)s, segment=\(sessionSegmentIndex), baseName=\(sessionBaseFileName ?? "nil"), totalSession=\(totalSessionElapsedSeconds)s, battery=\(Int(device.batteryLevel * 100))%, runtimeActive=\(extendedRuntimeManager.isRunning)")
        
        isSplittingSegment = true
        
        // 1. 保存旧 recorder 和文件信息
        let oldRecorder = audioRecorder
        let oldFileName = pendingFileName
        let oldElapsed = elapsedSeconds
        let oldRecordingID = pendingRecordingID
        let oldStartTime = recordingStartTime
        let oldSegmentIndex = sessionSegmentIndex
        previousSegmentsDuration += oldElapsed
        
        // 2. 准备新 segment 的文件名
        let savedBase = sessionBaseFileName
        let savedStartTime = sessionStartTime
        sessionSegmentIndex += 1
        let newFileName = "\(sessionBaseFileName!)_\(String(format: "%02d", sessionSegmentIndex)).aac"
        let newFileURL = storage.tempRecordingURL(for: newFileName)
        let newRecordingID = UUID()
        
        LogManager.shared.info(.recording, "seamlessSplit: creating new recorder for segment \(sessionSegmentIndex), file=\(newFileName)")
        
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: bitRate,
            AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_VariableConstrained,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        
        do {
            // 3. 创建新 recorder（音频会话已 active，无需重新配置）
            let newRecorder = try AVAudioRecorder(url: newFileURL, settings: settings)
            newRecorder.delegate = self
            newRecorder.isMeteringEnabled = true
            
            let prepareOK = newRecorder.prepareToRecord()
            let recordOK = prepareOK ? newRecorder.record() : false
            
            LogManager.shared.info(.recording, "seamlessSplit: new recorder prepareToRecord=\(prepareOK), record=\(recordOK)")
            
            guard prepareOK && recordOK else {
                throw NSError(domain: "SeamlessSplit", code: -1, userInfo: [NSLocalizedDescriptionKey: "New recorder failed to start"])
            }
            
            // 4. 新 recorder 已在录音，现在安全地停止旧 recorder
            //    设置 delegate 忽略旧 recorder 的回调
            audioRecorder = newRecorder
            pendingRecordingID = newRecordingID
            pendingFileName = newFileName
            currentRecordingID = newRecordingID
            currentSegmentIndex = sessionSegmentIndex
            recordingStartTime = Date()
            elapsedSeconds = 0
            pausedDuration = 0
            
            // 停止旧 recorder（delegate 回调会被 isSplittingSegment 拦截）
            LogManager.shared.info(.recording, "seamlessSplit: stopping old recorder")
            oldRecorder?.stop()
            
            // 5. 重启 timer 和 safety timer
            stopTimer()
            stopSafetyTimer()
            startTimer()
            startSafetyTimer()
            
            // 6. 续期 ExtendedRuntimeSession（如果不是从 onSessionWillExpire 调用的话）
            runtimeRestartCount = 0
            
            // 7. 将旧文件加入上传队列（异步，不阻塞切分）
            isSplittingSegment = false
            splitCompletionHandler = nil
            splitTimeoutWorkItem?.cancel()
            splitTimeoutWorkItem = nil
            
            if let fileName = oldFileName {
                enqueueCompletedSegment(
                    fileName: fileName,
                    recordingID: oldRecordingID,
                    startTime: oldStartTime,
                    duration: oldElapsed,
                    segmentIndex: oldSegmentIndex
                )
            }
            
            // 写入新 segment 的元数据
            writeRecordingMetadata()
            
            WidgetSharedState.write(state: .recording, startTime: Date(), elapsed: previousSegmentsDuration)
            
            LogManager.shared.info(.recording, "=== SEAMLESS SPLIT SUCCESS === new segment=\(sessionSegmentIndex), file=\(newFileName), totalSession=\(totalSessionElapsedSeconds)s")
            
        } catch {
            // 无缝切分失败，回退 segment index 并尝试旧方式
            LogManager.shared.error(.recording, "seamlessSplit FAILED: \(error.localizedDescription), falling back to legacy split")
            sessionSegmentIndex -= 1
            isSplittingSegment = false
            sessionBaseFileName = savedBase
            sessionStartTime = savedStartTime
            
            // 回退：用旧的 stop-then-restart 方式，但加强重试
            legacySplitRecording(oldRecorder: oldRecorder, oldFileName: oldFileName)
        }
    }
    
    /// 旧方式切分（仅作为 seamlessSplit 失败时的 fallback）
    /// 停止旧 recorder 后重启新录音，带增强重试
    private func legacySplitRecording(oldRecorder: AVAudioRecorder?, oldFileName: String?) {
        let savedBase = sessionBaseFileName
        let savedStartTime = sessionStartTime
        
        LogManager.shared.warning(.recording, "legacySplit: stopping old recorder and restarting")
        
        isRecording = false
        isPaused = false
        stopTimer()
        stopSafetyTimer()
        
        isSplittingSegment = true
        splitCompletionHandler = nil
        splitTimeoutWorkItem?.cancel()
        splitTimeoutWorkItem = nil
        
        oldRecorder?.stop()
        audioRecorder = nil
        
        if let fileName = oldFileName {
            enqueueCompletedSegment(fileName: fileName)
        }
        
        sessionBaseFileName = savedBase
        sessionStartTime = savedStartTime
        isSplittingSegment = false
        
        // 立即尝试重启（不等 delegate），后台场景下越快越好
        LogManager.shared.info(.recording, "legacySplit: attempting startRecording immediately")
        startRecording()
    }
    
    /// 兼容旧调用点（timer 触发）
    private func autoSplitRecording() {
        seamlessSplitRecording()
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
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            LogManager.shared.warning(.recording, "handleAudioInterruption: invalid notification, userInfo=\(notification.userInfo?.keys.map { String(describing: $0) } ?? [])")
            return
        }
        
        let audioSession = AVAudioSession.sharedInstance()
        
        if type == .began && isRecording {
            let wasSuspendedValue = userInfo[AVAudioSessionInterruptionWasSuspendedKey] as? Bool
            LogManager.shared.warning(.recording, "=== AUDIO INTERRUPTION BEGAN === isRecording=\(isRecording), isPaused=\(isPaused), pendingFileName=\(pendingFileName ?? "nil"), sessionBase=\(sessionBaseFileName ?? "nil"), segment=\(sessionSegmentIndex), elapsed=\(elapsedSeconds)s, totalSession=\(totalSessionElapsedSeconds)s, keys=\(userInfo.keys.map { String(describing: $0) }.joined(separator: ", ")), wasSuspended=\(wasSuspendedValue.map { String($0) } ?? "nil")")
            
            let reasonValue = userInfo[AVAudioSessionInterruptionReasonKey] as? UInt
            let reason = AudioInterruptionReason(from: reasonValue)
            
            LogManager.shared.warning(.recording, "Interrupt reason: value=\(reasonValue.map { String($0) } ?? "nil"), parsed=\(reason.displayName)")
            
            let device = WKInterfaceDevice.current()
            let batteryLevel = device.batteryLevel
            let isCharging = device.batteryState == .charging || device.batteryState == .full
            
            LogManager.shared.info(.recording, "Interrupt context: battery=\(Int(batteryLevel * 100))%, charging=\(isCharging), runtimeActive=\(extendedRuntimeManager.isRunning), inputAvailable=\(audioSession.isInputAvailable), isOtherAudioPlaying=\(audioSession.isOtherAudioPlaying), route.inputs=\(audioSession.currentRoute.inputs.map { "\($0.portType.rawValue)(\($0.portName))" })")
            
            if !isCharging && batteryLevel >= 0 && batteryLevel <= lowBatteryThreshold {
                LogManager.shared.warning(.recording, "Interrupt resolved: low battery caused interruption")
                interruptionType = .lowBattery
            } else if reason == .appWasSuspended {
                interruptionType = .audioInterrupted(reason: .appWasSuspended)
            } else {
                interruptionType = .audioInterrupted(reason: reason)
            }
            
            LogManager.shared.warning(.recording, "Interrupt decision: finalType=\(interruptionType.title), canAutoResume=\(interruptionType.canAutoResume), autoResumeAfterInterruption=\(autoResumeAfterInterruption), wasInterrupted(before)=\(wasInterrupted)")
            
            showInterruptionWarning = true
            
            // 根据是否可自动恢复决定如何停止
            if autoResumeAfterInterruption && interruptionType.canAutoResume {
                LogManager.shared.info(.recording, "Interrupt: WILL auto-resume — stopping for interruption, then starting mic check")
                stopRecordingForInterruption()
                LogManager.shared.info(.recording, "Interrupt: stopRecordingForInterruption done, starting mic availability check")
                wasInterrupted = true
                autoResumeRetryCount = 0
                startMicAvailabilityCheck()
            } else {
                LogManager.shared.info(.recording, "Interrupt: will NOT auto-resume (autoResume=\(autoResumeAfterInterruption), canAutoResume=\(interruptionType.canAutoResume)) — fully stopping recording")
                stopRecording()
            }
            LogManager.shared.warning(.recording, "=== INTERRUPTION HANDLING DONE === isRecording=\(isRecording), wasInterrupted=\(wasInterrupted)")
            
        } else if type == .ended {
            LogManager.shared.info(.recording, "=== AUDIO INTERRUPTION ENDED === isRecording=\(isRecording), showInterruptionWarning=\(showInterruptionWarning), micCheckTimer=\(micCheckTimer != nil), wasInterrupted=\(wasInterrupted), inputAvailable=\(audioSession.isInputAvailable), isOtherAudioPlaying=\(audioSession.isOtherAudioPlaying)")
            
            if let options = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                let interruptionOptions = AVAudioSession.InterruptionOptions(rawValue: options)
                LogManager.shared.info(.recording, "Interrupt ended: shouldResume=\(interruptionOptions.contains(.shouldResume))")
                if interruptionOptions.contains(.shouldResume) {
                    LogManager.shared.info(.recording, "Interrupt ended: calling handleMicBecameAvailable from .ended")
                    handleMicBecameAvailable()
                }
            } else {
                LogManager.shared.info(.recording, "Interrupt ended: no options provided, calling handleMicBecameAvailable")
                handleMicBecameAvailable()
            }
            LogManager.shared.info(.recording, "=== INTERRUPTION END HANDLING DONE ===")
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
        LogManager.shared.info(.recording, "dismissWarning called (user cancelled, resetting session)")
        stopMicAvailabilityCheck()
        
        // 用户放弃恢复，会话结束 — 触发 finalize 让服务端开始处理已上传的 segments
        let baseName = sessionBaseFileName
        if let baseName = baseName {
            LogManager.shared.info(.recording, "dismissWarning: finalizing session \(baseName) on server")
            Task {
                await VaultUploader.shared.finalizeSession(baseName: baseName)
            }
        }
        
        // 重置会话状态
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
        let audioSession = AVAudioSession.sharedInstance()
        LogManager.shared.info(.recording, "=== DISMISS WARNING AND RESUME === autoResume=\(autoResumeAfterInterruption), canAutoResume=\(interruptionType.canAutoResume), interruptionType=\(interruptionType.title), isRecording=\(isRecording), sessionBase=\(sessionBaseFileName ?? "nil"), segment=\(sessionSegmentIndex), inputAvailable=\(audioSession.isInputAvailable), runtimeActive=\(extendedRuntimeManager.isRunning)")
        
        // 防重入：如果已经在录音或准备中，只清告警并返回
        if isRecording || isPreparing {
            LogManager.shared.info(.recording, "dismissWarningAndResume: already recording/preparing, clearing warning only")
            showInterruptionWarning = false
            interruptionMessage = ""
            NotificationHelper.cancelResumeNotification()
            return
        }
        
        wasInterrupted = true  // 标记为中断恢复（用于发送通知）
        NotificationHelper.cancelResumeNotification()  // 取消已发送的通知
        
        let shouldResume = autoResumeAfterInterruption && interruptionType.canAutoResume
        showInterruptionWarning = false
        interruptionMessage = ""
        
        LogManager.shared.info(.recording, "dismissWarningAndResume: shouldResume=\(shouldResume)")
        
        if shouldResume {
            // 只停 Timer，保持 ExtendedRuntimeSession 运行直到 startRecording() 接管
            stopMicCheckTimerOnly()
            LogManager.shared.info(.recording, "Auto-resume: will restart recording in 0.5s (ExtendedRuntimeSession kept alive)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                LogManager.shared.info(.recording, "Auto-resume: now calling startRecording")
                self?.startRecording()
            }
        } else {
            // 不恢复，完全停止
            stopMicAvailabilityCheck()
            LogManager.shared.warning(.recording, "Auto-resume skipped: shouldResume=false")
        }
        LogManager.shared.info(.recording, "=== DISMISS DONE ===")
    }
    
    // MARK: - Mic Availability Check
    
    private func startMicAvailabilityCheck() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.micCheckTimer == nil else {
                LogManager.shared.debug(.recording, "startMicAvailabilityCheck skipped (timer already running or self nil)")
                return
            }
            LogManager.shared.info(.recording, "=== START MIC AVAILABILITY CHECK === starting ExtendedRuntimeSession for background timer")
            
            // 保持 ExtendedRuntimeSession 运行，以便 Timer 在后台工作
            self.extendedRuntimeManager.startSession()
            
            LogManager.shared.debug(.recording, "MicCheck: starting 1s interval timer")
            self.micCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.checkMicAvailability()
            }
            LogManager.shared.info(.recording, "=== MIC CHECK STARTED ===")
        }
    }
    
    private func stopMicAvailabilityCheck() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            
            let wasRunning = self.micCheckTimer != nil
            LogManager.shared.info(.recording, "stopMicAvailabilityCheck called, wasRunning=\(wasRunning)")
            
            self.micCheckTimer?.invalidate()
            self.micCheckTimer = nil
            self.micIdleStartTime = nil
            
            // 如果不在录音，停止 ExtendedRuntimeSession
            if !self.isRecording {
                LogManager.shared.debug(.recording, "MicCheck: not recording, stopping ExtendedRuntimeSession")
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
            LogManager.shared.debug(.recording, "stopMicCheckTimerOnly called, wasRunning=\(wasRunning)")
            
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
            LogManager.shared.debug(.recording, "MicCheck: other audio playing, resetting idle timer")
            micIdleStartTime = nil
            return
        }
        
        // 检查当前 audio session 是否被中断
        if shouldSilence {
            LogManager.shared.debug(.recording, "MicCheck: should silence hint, resetting idle timer")
            micIdleStartTime = nil
            return
        }
        
        // 麦克风当前空闲，开始或继续计时
        if micIdleStartTime == nil {
            micIdleStartTime = Date()
            LogManager.shared.debug(.recording, "MicCheck: mic appears idle, starting \(Int(micIdleRequiredSeconds))s countdown")
            return
        }
        
        // 检查是否已持续空闲足够时间
        let idleDuration = Date().timeIntervalSince(micIdleStartTime!)
        if idleDuration < micIdleRequiredSeconds {
            LogManager.shared.debug(.recording, "MicCheck: idle \(String(format: "%.1f", idleDuration))s / \(Int(micIdleRequiredSeconds))s")
            return
        }
        
        // 持续空闲足够时间，尝试激活确认
        LogManager.shared.info(.recording, "MicCheck: idle time reached (\(String(format: "%.1f", idleDuration))s), attempting session activation, inputAvailable=\(session.isInputAvailable), route.inputs=\(session.currentRoute.inputs.map { "\($0.portType.rawValue)(\($0.portName))" })")
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [])
            try session.setActive(true, options: [])
            try session.setActive(false, options: .notifyOthersOnDeactivation)
            
            LogManager.shared.info(.recording, "MicCheck: session activation SUCCESS — mic confirmed available after \(String(format: "%.1f", idleDuration))s idle, triggering auto-resume")
            DispatchQueue.main.async { [weak self] in
                self?.handleMicBecameAvailable()
            }
        } catch {
            LogManager.shared.warning(.recording, "MicCheck: session activation FAILED: \(error.localizedDescription), inputAvailable=\(session.isInputAvailable), resetting idle timer")
            micIdleStartTime = nil
        }
    }
    
    private func handleMicBecameAvailable() {
        let audioSession = AVAudioSession.sharedInstance()
        LogManager.shared.info(.recording, "=== HANDLE MIC BECAME AVAILABLE === micCheckTimer=\(micCheckTimer != nil), showInterruptionWarning=\(showInterruptionWarning), autoResume=\(autoResumeAfterInterruption), canAutoResume=\(interruptionType.canAutoResume), isRecording=\(isRecording), inputAvailable=\(audioSession.isInputAvailable), isOtherAudioPlaying=\(audioSession.isOtherAudioPlaying), runtimeActive=\(extendedRuntimeManager.isRunning), sessionBase=\(sessionBaseFileName ?? "nil"), segment=\(sessionSegmentIndex)")
        
        // 防止重复调用：检查 timer 是否还在运行
        guard micCheckTimer != nil || showInterruptionWarning else {
            LogManager.shared.debug(.recording, "MicAvail: guard failed - no timer and no warning, returning")
            return
        }
        
        // 只停 Timer，保持 ExtendedRuntimeSession 运行
        // 确保后台场景下 startRecording() 能成功启动
        stopMicCheckTimerOnly()
        
        guard showInterruptionWarning,
              autoResumeAfterInterruption,
              interruptionType.canAutoResume else {
            LogManager.shared.info(.recording, "MicAvail: conditions not met, not resuming")
            // 条件不满足时才完全停止 session
            extendedRuntimeManager.stopSession()
            return
        }
        
        LogManager.shared.info(.recording, "MicAvail: all conditions met, calling dismissWarningAndResume")
        dismissWarningAndResume()
        LogManager.shared.info(.recording, "=== MIC AVAILABLE HANDLING DONE ===")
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
    /// 显示当前用户的录音 + 野录音（未分配用户的）
    private func rebuildRecordingGroups() {
        let currentUserId = try? WatchKeychainService.shared.getUserData()?.appleUserId
        
        var groupedByBase: [String: [Recording]] = [:]
        for recording in recordings {
            // 显示当前用户的录音 + 野录音（userId == "unassigned"）
            let isCurrentUser = recording.userId == currentUserId
            let isUnassigned = recording.userId == "unassigned"
            guard isCurrentUser || isUnassigned else { continue }
            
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
    
    /// 刷新上传状态（下拉刷新 / 登录后自动调用）
    @Published var isRefreshingUploadStatus = false
    
    func refreshUploadStatus() async {
        await MainActor.run { isRefreshingUploadStatus = true }
        await VaultUploader.shared.syncUploadStatus()
        await MainActor.run { isRefreshingUploadStatus = false }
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
                // 如果录音已经开始或正在准备，跳过预热（避免竞争）
                guard !self.isRecording && !self.isPreparing && !(self.audioRecorder?.isRecording ?? false) else {
                    LogManager.shared.debug(.recording, "Audio session warm-up skipped: recording or preparing")
                    DispatchQueue.main.async { self.isAudioSessionWarmedUp = true }
                    return
                }
                
                try audioSession.setCategory(.playAndRecord, mode: .default, options: [])
                try audioSession.setActive(true, options: [])
                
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
                
                // 再次检查：如果在预热过程中录音已启动或正在准备，不要 deactivate session
                if self.isRecording || self.isPreparing || (self.audioRecorder?.isRecording ?? false) {
                    LogManager.shared.info(.recording, "Audio session warm-up: skipping deactivate — recording/preparing active during warm-up")
                } else {
                    try audioSession.setActive(false, options: .notifyOthersOnDeactivation)
                }
                
                if #available(watchOS 10.0, *) {
                    AVAudioApplication.requestRecordPermission { _ in }
                } else {
                    audioSession.requestRecordPermission { _ in }
                }
                
                DispatchQueue.main.async {
                    self.isAudioSessionWarmedUp = true
                    LogManager.shared.debug(.recording, "Audio session warm-up complete (deactivated=\(!self.isRecording))")
                }
                
            } catch {
                if !self.isRecording && !self.isPreparing {
                    try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
                }
                LogManager.shared.warning(.recording, "Audio session warm-up failed: \(error.localizedDescription)")
            }
        }
    }
    
    // MARK: - Orphaned Recording Recovery
    
    private func fixOrphanedRecordings() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            
            // 获取当前正在录音的临时文件名，避免误删
            let currentTempName: String? = self.pendingFileName.map { "_" + $0 }
            
            let fileManager = FileManager.default
            let tempDir = self.storage.tempDirectory
            
            guard fileManager.fileExists(atPath: tempDir.path) else {
                LogManager.shared.debug(.recording, "fixOrphanedRecordings: temp directory does not exist, skipping")
                DispatchQueue.main.async { self.isInitialized = true }
                return
            }
            
            do {
                let files = try fileManager.contentsOfDirectory(
                    at: tempDir,
                    includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
                    options: [.skipsHiddenFiles]
                )
                
                // 临时文件以 _ 开头，排除当前正在录音的文件
                let orphanedFiles = files.filter { 
                    $0.pathExtension == "aac" && $0.lastPathComponent.hasPrefix("_")
                    && $0.lastPathComponent != currentTempName
                }
                
                if orphanedFiles.isEmpty {
                    LogManager.shared.debug(.recording, "fixOrphanedRecordings: no orphaned files found")
                    DispatchQueue.main.async { self.isInitialized = true }
                    return
                }
                
                LogManager.shared.info(.recording, "fixOrphanedRecordings: found \(orphanedFiles.count) orphaned file(s)")
                
                for tempURL in orphanedFiles {
                    autoreleasepool {
                        let tempFileName = tempURL.lastPathComponent
                        let fileName = String(tempFileName.dropFirst())
                        
                        let attrs = try? fileManager.attributesOfItem(atPath: tempURL.path)
                        let fileSize = (attrs?[.size] as? Int64) ?? 0
                        let createdAt = attrs?[.creationDate] as? Date
                        let modifiedAt = attrs?[.modificationDate] as? Date
                        
                        LogManager.shared.info(.recording, "fixOrphanedRecordings: processing \(tempFileName), size=\(fileSize) bytes, created=\(createdAt?.description ?? "unknown"), modified=\(modifiedAt?.description ?? "unknown")")
                        LogManager.shared.warning(.recording, "fixOrphanedRecordings: possible cause - app force-killed, system terminated, or device powered off during recording")
                        
                        if let recoveredURL = ADTSVerificationService.recoverADTSFile(tempURL) {
                            LogManager.shared.info(.recording, "fixOrphanedRecordings: ADTS recovery successful for \(tempFileName)")
                            self.finalizeOrphanedFile(tempURL: recoveredURL, fileName: fileName)
                        } else {
                            LogManager.shared.error(.recording, "fixOrphanedRecordings: ADTS recovery FAILED for \(tempFileName), DELETING orphaned file (\(fileSize) bytes)")
                            try? fileManager.removeItem(at: tempURL)
                        }
                    }
                }
                
                LogManager.shared.info(.recording, "fixOrphanedRecordings: processed \(orphanedFiles.count) orphaned recording(s)")
                DispatchQueue.main.async { self.isInitialized = true }
                
            } catch {
                LogManager.shared.error(.recording, "fixOrphanedRecordings: failed to scan temp directory: \(error.localizedDescription)")
                DispatchQueue.main.async { self.isInitialized = true }
            }
        }
    }
    
    private func finalizeOrphanedFile(tempURL: URL, fileName: String) {
        let fileManager = FileManager.default
        
        do {
            try self.storage.finalizeRecording(fileName: fileName)
            
            let finalURL = self.storage.recordingURL(for: fileName)
            guard let fileSize = self.storage.fileSize(for: fileName), fileSize > 0 else {
                LogManager.shared.warning(.recording, "finalizeOrphanedFile: file empty or unreadable for \(fileName), deleting")
                try? fileManager.removeItem(at: self.storage.recordingURL(for: fileName))
                return
            }
            
            let attrs = try fileManager.attributesOfItem(atPath: finalURL.path)
            let createdAt = attrs[.creationDate] as? Date ?? Date()
            
            // 使用 AVAudioFile 获取时长（不加载音频数据到内存）
            var duration: TimeInterval = 0
            if let audioFile = try? AVAudioFile(forReading: finalURL) {
                duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate
            } else {
                duration = TimeInterval(fileSize) / TimeInterval(self.bitRate / 8)
                LogManager.shared.warning(.recording, "finalizeOrphanedFile: AVAudioFile failed for \(fileName), estimated duration=\(String(format: "%.1f", duration))s from fileSize")
            }
            
            LogManager.shared.info(.recording, "finalizeOrphanedFile: \(fileName) - fileSize=\(fileSize) bytes, duration=\(String(format: "%.1f", duration))s")
            
            // CRC32 在 uploadToVault 时计算，避免重复 IO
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
                crc32: nil,
                uploadStatus: .pending,
                userId: (try? WatchKeychainService.shared.getUserData()?.appleUserId) ?? "unassigned"
            )
            
            DispatchQueue.main.async {
                self.recordingManager.add(recording)
            }
            LogManager.shared.info(.recording, "finalizeOrphanedFile: recovered and registered \(fileName)")
            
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
                    durationMs: durationMs,
                    isLastSegment: true
                )
            }
            LogManager.shared.info(.recording, "finalizeOrphanedFile: enqueued \(fileName) for Vault upload (convId=\(convId), segment=\(recording.segmentIndex), durationMs=\(durationMs))")
            
        } catch {
            LogManager.shared.error(.recording, "finalizeOrphanedFile: FAILED for \(fileName): \(error.localizedDescription)")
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
    private func updateMetadataSegmentCompleted(duration: Int, fileSize: Int64, segmentIdx: Int? = nil) {
        guard let baseName = sessionBaseFileName,
              var metadata = storage.readMetadata(for: baseName) else { return }
        
        let targetIdx = segmentIdx ?? sessionSegmentIndex
        if let index = metadata.segments.firstIndex(where: { $0.segmentIndex == targetIdx }) {
            metadata.segments[index].duration = duration
            metadata.segments[index].fileSize = fileSize
            metadata.segments[index].status = .completed
            storage.writeMetadata(metadata)
            LogManager.shared.info(.recording, "Updated segment \(targetIdx) status=completed in \(baseName).json")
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
