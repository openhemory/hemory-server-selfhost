//
//  RecordingViewModel.swift
//  hearme Watch App
//
//  Recording view model with state management
//  Records in WAV format (header at start) to prevent data loss, converts to M4A for transfer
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
    @Published var recordings: [Recording] = []
    @Published var syncingFileName: String?
    @Published var syncProgress: Double = 0
    
    // MARK: - Current Recording Session Info (for UI display)
    
    /// Current segment index (0 = first segment, 1+ = subsequent segments)
    @Published private(set) var currentSegmentIndex: Int = 0
    
    /// Cumulative duration of all previous segments in the current session (seconds)
    @Published private(set) var previousSegmentsDuration: Int = 0
    
    /// Total elapsed time across all segments in current session
    var totalSessionElapsedSeconds: Int {
        previousSegmentsDuration + elapsedSeconds
    }
    
    // MARK: - Grouped Recordings (for display)
    
    /// Group recordings by session (main file + segments)
    var recordingGroups: [RecordingGroup] {
        // First pass: separate main files and segments
        var mainFiles: [String: Recording] = [:]
        var segmentsByBase: [String: [Recording]] = [:]
        
        for recording in recordings {
            let baseName = recording.baseName
            
            if recording.isSegment {
                // This is a segment
                if segmentsByBase[baseName] == nil {
                    segmentsByBase[baseName] = []
                }
                segmentsByBase[baseName]?.append(recording)
            } else {
                // This is a main file
                mainFiles[baseName] = recording
            }
        }
        
        // Second pass: create groups
        var groups: [RecordingGroup] = []
        
        // Process all main files
        for (baseName, mainRecording) in mainFiles {
            let segments = (segmentsByBase[baseName] ?? []).sorted { $0.segmentIndex < $1.segmentIndex }
            groups.append(RecordingGroup(
                id: baseName,
                mainRecording: mainRecording,
                segments: segments
            ))
        }
        
        // Handle orphaned segments (segments without main file)
        // Use the first segment as the "main" recording
        for (baseName, segments) in segmentsByBase {
            if mainFiles[baseName] == nil && !segments.isEmpty {
                let sortedSegments = segments.sorted { $0.segmentIndex < $1.segmentIndex }
                // Use first segment as main, rest as segments
                groups.append(RecordingGroup(
                    id: baseName,
                    mainRecording: sortedSegments[0],
                    segments: Array(sortedSegments.dropFirst())
                ))
            }
        }
        
        // Sort groups by main recording start time (newest first)
        return groups.sorted { $0.mainRecording.startTime > $1.mainRecording.startTime }
    }

    // MARK: - Long Press Stop
    @Published var isPreparingToStop = false  // User tapped to stop, counting down
    @Published var stopProgress: Double = 0   // 0.0 - 1.0, progress of countdown
    private var stopHoldTimer: Timer?
    private let stopHoldDuration: Double = 2.0  // 2 seconds to confirm stop

    // MARK: - Safety Monitoring
    @Published var batteryLevel: Float = 1.0  // 0.0 - 1.0
    @Published var isCharging = false
    @Published var availableStorageMB: Double = 1000  // Available storage in MB
    @Published var showLowBatteryWarning = false
    @Published var showLowStorageWarning = false
    @Published var warningMessage: String = ""

    // Interruption warning (sci-fi style alert)
    @Published var showInterruptionWarning = false
    @Published var interruptionType: InterruptionType = .micPreempted

    // Too short recording hint (simple bottom text)
    @Published var showTooShortHint = false

    // Auto-resume setting (default: true)
    var autoResumeAfterInterruption: Bool {
        get { UserDefaults.standard.object(forKey: "autoResumeAfterInterruption") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoResumeAfterInterruption") }
    }

    enum InterruptionType {
        case micPreempted       // Another app took the mic
        case deviceDisconnected // Audio device was removed
        case lowBattery         // Critical battery level
        case lowStorage         // Critical storage level
        case encodeError        // Recording encode error
        case tooShort           // Recording too short (< 5 seconds)

        var title: String {
            switch self {
            case .micPreempted: return "HEMORY INTERRUPTED"
            case .deviceDisconnected: return "HEMORY INTERRUPTED"
            case .lowBattery: return "LOW BATTERY"
            case .lowStorage: return "STORAGE FULL"
            case .encodeError: return "ENCODE ERROR"
            case .tooShort: return "TOO SHORT"
            }
        }

        var message: String {
            switch self {
            case .micPreempted: return "Audio channel preempted\nby another app"
            case .deviceDisconnected: return "Audio device\ndisconnected"
            case .lowBattery: return "Battery critically low\nRecording auto-saved"
            case .lowStorage: return "Storage space full\nRecording auto-saved"
            case .encodeError: return "Encoding failed\nPartial data recovered"
            case .tooShort: return "Recording must be\nat least 10 seconds"
            }
        }

        /// Whether this interruption type allows auto-resume
        var canAutoResume: Bool {
            switch self {
            case .micPreempted, .deviceDisconnected, .encodeError:
                return true  // Temporary issues, can resume
            case .lowBattery, .lowStorage, .tooShort:
                return false // Critical resource issues or user action needed
            }
        }

        /// Whether recording was saved (for status indicator text)
        var recordingSaved: Bool {
            switch self {
            case .tooShort:
                return false  // Recording was discarded
            default:
                return true   // Recording was saved
            }
        }
    }

    /// Dismiss warning and optionally resume recording as a new segment in the same session
    func dismissWarningAndResume() {
        let shouldResume = autoResumeAfterInterruption && interruptionType.canAutoResume

        showInterruptionWarning = false

        if shouldResume {
            // Small delay to let UI update
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self = self else { return }
                
                // Continue in the same session with a new segment
                if self.sessionBaseFileName != nil {
                    // Increment segment index for the new segment
                    self.sessionSegmentIndex += 1
                    print("🔄 Resuming recording as segment \(self.sessionSegmentIndex) in session \(self.sessionBaseFileName ?? "")")
                }
                
                self.startRecording()
                print("🔄 Auto-resumed recording after interruption")
            }
        }
    }

    /// Dismiss warning without resuming
    func dismissWarningOnly() {
        showInterruptionWarning = false
    }

    // Safety thresholds
    private let lowBatteryThreshold: Float = 0.15      // 15% - show warning
    private let criticalBatteryThreshold: Float = 0.05 // 5% - auto stop
    private let lowStorageThresholdMB: Double = 50     // 50MB - show warning
    private let criticalStorageThresholdMB: Double = 10 // 10MB - auto stop

    // Segment recording for safety (save every N seconds)
    private let segmentDurationSeconds: Int = 60  // Flush to disk every 60 seconds
    private var lastSegmentTime: Int = 0
    
    // Auto-split recording every hour to match extended runtime session limit
    private let maxRecordingDurationSeconds: Int = 55 * 60  // 55 minutes (leave 5min buffer before session expires)
    private var shouldAutoRestartAfterSave: Bool = false  // Flag to restart recording after auto-save
    
    // Recording session naming (for auto-split)
    private var sessionBaseFileName: String?  // Base name without extension, e.g., "rec_20260122_143000"
    private var sessionSegmentIndex: Int = 0  // 0 = first segment (no suffix), 1+ = "_01", "_02", etc.

    private var audioRecorder: AVAudioRecorder?
    private var preparedRecorder: AVAudioRecorder?  // Pre-prepared recorder for instant start
    private var preparedRecorderURL: URL?
    private var isAudioSessionActive = false  // Track if audio session is already active
    
    private var timer: Timer?
    private var safetyTimer: Timer?  // Timer for battery/storage monitoring
    private var recordingStartTime: Date?
    private var pausedDuration: TimeInterval = 0
    private var pauseStartTime: Date?
    private var currentRecordingURL: URL?
    private var cancellables = Set<AnyCancellable>()
    
    // Extended Runtime for background recording
    private let extendedRuntimeManager = ExtendedRuntimeManager.shared

    // Audio format settings
    // 8000 Hz is telephone quality, excellent for voice/speech recognition
    // Reduces file size by 50% (from ~1.9 MB/min to ~0.96 MB/min)
    private let sampleRate: Double = 8000
    private let channels: Int = 1

    /// rec_files 目录路径
    private var recFilesDirectory: URL {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("rec_files", isDirectory: true)
    }

    var recordingState: RecordingState {
        if isRecording && !isPaused {
            return .recording
        } else if isPaused {
            return .paused
        } else {
            return .ready
        }
    }

    // Recording completion state (for delegate-based safe file handling)
    private var pendingRecordingInfo: (startTime: Date, tempURL: URL, duration: Int)?

    override init() {
        super.init()
        createRecFilesDirectoryIfNeeded()
        fixOrphanedRecordings()  // Fix any incomplete recordings from crash
        loadRecordingsFromDisk()
        setupSyncCallback()
        setupProgressObserver()
        setupBatteryMonitoring()
        setupAudioSessionInterruptionObserver()  // Handle mic preemption
        setupExtendedRuntimeCallbacks()  // Handle background session events
        updateStorageInfo()
        cleanupOldSyncedRecordings()  // Auto cleanup on launch

        // Warm up audio session in background to avoid first-recording delay
        warmUpAudioSession()
    }

    // MARK: - Audio Session Warm-up (Reduce First Recording Delay)

    /// Pre-initialize audio session and recorder to avoid delay on first recording
    private func warmUpAudioSession() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let audioSession = AVAudioSession.sharedInstance()

            do {
                // Pre-configure audio session
                // Use .playAndRecord to allow playback without interrupting recording
                try audioSession.setCategory(.playAndRecord, mode: .default, options: [])

                // Request microphone permission early using AVAudioApplication (watchOS 10.0+)
                if #available(watchOS 10.0, *) {
                    AVAudioApplication.requestRecordPermission { [weak self] granted in
                        guard let self = self else { return }
                        if granted {
                            print("🎤 Microphone permission granted")
                            self.prepareRecorderForInstantStart()
                        } else {
                            print("⚠️ Microphone permission denied")
                            DispatchQueue.main.async {
                                self.warningMessage = "MICROPHONE ACCESS DENIED"
                            }
                        }
                    }
                } else {
                    audioSession.requestRecordPermission { [weak self] granted in
                        guard let self = self else { return }
                        if granted {
                            print("🎤 Microphone permission granted")
                            self.prepareRecorderForInstantStart()
                        } else {
                            print("⚠️ Microphone permission denied")
                            DispatchQueue.main.async {
                                self.warningMessage = "MICROPHONE ACCESS DENIED"
                            }
                        }
                    }
                }
            } catch {
                print("⚠️ Audio session pre-configuration failed: \(error)")
            }
        }
    }
    
    /// Pre-prepare a recorder so recording can start instantly
    private func prepareRecorderForInstantStart() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            do {
                let audioSession = AVAudioSession.sharedInstance()
                
                // Activate audio session and keep it active
                try audioSession.setActive(true, options: [])
                self.isAudioSessionActive = true
                
                // Generate a temp file for pre-prepared recorder
                let tempFileName = "_prepared_temp.wav"
                let tempURL = self.recFilesDirectory.appendingPathComponent(tempFileName)
                
                // Use Linear PCM (WAV) format
                let settings: [String: Any] = [
                    AVFormatIDKey: Int(kAudioFormatLinearPCM),
                    AVSampleRateKey: self.sampleRate,
                    AVNumberOfChannelsKey: self.channels,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
                ]
                
                let recorder = try AVAudioRecorder(url: tempURL, settings: settings)
                recorder.isMeteringEnabled = true
                
                // Prepare to record - this initializes the hardware
                if recorder.prepareToRecord() {
                    DispatchQueue.main.async {
                        self.preparedRecorder = recorder
                        self.preparedRecorderURL = tempURL
                        print("✅ Recorder pre-prepared for instant start")
                    }
                }
            } catch {
                print("⚠️ Failed to pre-prepare recorder: \(error)")
            }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        extendedRuntimeManager.stopSession()
    }

    // MARK: - Extended Runtime Session (Background Recording)
    
    /// Setup callbacks for extended runtime session events
    private func setupExtendedRuntimeCallbacks() {
        // Called ~30 seconds before session expires
        // Try to restart session to continue background recording
        extendedRuntimeManager.onSessionWillExpire = { [weak self] in
            guard let self = self else { return }
            print("⚠️ [BACKGROUND] Extended session will expire - attempting to extend")
            
            if self.isRecording {
                // Save current segment for safety
                self.saveCurrentSegment()
                
                // Try to start a new session to continue recording
                // The current session will end, but we'll start a new one
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    guard let self = self, self.isRecording else { return }
                    self.extendedRuntimeManager.startSession()
                    print("🔄 [BACKGROUND] Attempting to restart extended session")
                }
            }
        }
        
        // Called when session ends (interrupted, expired, or system suppressed)
        extendedRuntimeManager.onSessionDidEnd = { [weak self] error in
            guard let self = self else { return }
            print("🔴 [BACKGROUND] Extended session ended - error: \(error?.localizedDescription ?? "none")")
            
            if self.isRecording {
                // Session ended while recording - try to restart immediately
                // Don't stop recording, just try to get a new session
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self = self, self.isRecording else { return }
                    self.extendedRuntimeManager.startSession()
                    print("🔄 [BACKGROUND] Restarting extended session after end")
                }
            }
        }
        
        print("🕐 Extended runtime callbacks configured")
    }
    
    // MARK: - Scene Phase Handling (App Lifecycle)
    
    /// Call this when app enters background
    func handleScenePhaseChange(to phase: ScenePhase) {
        switch phase {
        case .active:
            print("📱 [LIFECYCLE] App became active")
            // If we were recording and session expired, the recording was already saved
            
        case .inactive:
            print("📱 [LIFECYCLE] App became inactive")
            // App is transitioning - could be entering background or returning from control center
            
        case .background:
            print("📱 [LIFECYCLE] App entered background")
            // Extended runtime session keeps recording alive
            // If session wasn't started, recording will be interrupted by system
            if isRecording && !extendedRuntimeManager.isRunning {
                print("⚠️ [LIFECYCLE] Recording active but no extended session - starting one")
                extendedRuntimeManager.startSession()
            }
            
        @unknown default:
            break
        }
    }

    // MARK: - Audio Session Interruption Handling (Apple Recommended)

    /// Setup observer for audio session interruption (mic preemption by other apps)
    /// Apple Doc: https://developer.apple.com/documentation/avfaudio/handling_audio_interruptions
    private func setupAudioSessionInterruptionObserver() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioSessionInterruption),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )

        // Also observe route changes (headphones disconnected, etc.)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance()
        )

        print("🎧 Audio session interruption observer setup complete")
    }

    /// Handle audio session interruption (mic preempted by phone call, Siri, etc.)
    @objc private func handleAudioSessionInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }

        switch type {
        case .began:
            // Interruption began - another app took the mic
            print("⚠️ [INTERRUPTION] Audio session interrupted - saving recording immediately")

            // Immediately save current recording to prevent data loss
            if isRecording {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }

                    // Show sci-fi warning (tap to dismiss)
                    self.interruptionType = .micPreempted
                    self.showInterruptionWarning = true

                    // Haptic feedback for warning
                    WKInterfaceDevice.current().play(.failure)

                    // Force save
                    self.emergencyStopRecording()
                }
            }

        case .ended:
            // Interruption ended - we could resume, but it's safer to stay stopped
            print("ℹ️ [INTERRUPTION] Audio session interruption ended")

            // Check if we should resume (optional - currently we don't auto-resume)
            if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                if options.contains(.shouldResume) {
                    print("ℹ️ [INTERRUPTION] System suggests we can resume, but staying stopped for safety")
                    // User can manually start a new recording
                }
            }

        @unknown default:
            print("⚠️ [INTERRUPTION] Unknown interruption type")
        }
    }

    /// Handle audio route changes (device disconnected, etc.)
    @objc private func handleAudioRouteChange(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
            return
        }

        switch reason {
        case .oldDeviceUnavailable:
            // Audio device was removed (e.g., headphones unplugged)
            print("⚠️ [ROUTE] Audio device unavailable - saving recording")
            if isRecording {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }

                    // Show sci-fi warning (tap to dismiss)
                    self.interruptionType = .deviceDisconnected
                    self.showInterruptionWarning = true

                    // Haptic feedback
                    WKInterfaceDevice.current().play(.failure)

                    self.emergencyStopRecording()
                }
            }

        case .categoryChange:
            // Another app changed the audio category
            print("ℹ️ [ROUTE] Audio category changed")

        default:
            print("ℹ️ [ROUTE] Route change: \(reason.rawValue)")
        }
    }

    // MARK: - Auto Cleanup Synced Recordings

    /// Clean up synced recordings based on user settings
    func cleanupOldSyncedRecordings() {
        // Get auto-delete setting from UserDefaults
        let autoDeleteOption = UserDefaults.standard.string(forKey: "autoDeleteSyncedFiles") ?? "3天前"

        // Parse the option to get days
        let daysToKeep: Int?
        switch autoDeleteOption {
        case "1天前":
            daysToKeep = 1
        case "3天前":
            daysToKeep = 3
        case "1周前":
            daysToKeep = 7
        case "从不":
            daysToKeep = nil
        default:
            daysToKeep = 3  // Default to 3 days
        }

        guard let days = daysToKeep else {
            print("ℹ️ Auto-delete disabled")
            return
        }

        let cutoffDate = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        print("🧹 Cleaning up synced recordings older than \(days) days (before \(cutoffDate))")

        var deletedCount = 0

        // Find synced recordings older than cutoff date
        for (index, recording) in recordings.enumerated().reversed() {
            if recording.isSynced && recording.startTime < cutoffDate {
                // Delete file
                let fileURL = recFilesDirectory.appendingPathComponent(recording.fileName)
                do {
                    if FileManager.default.fileExists(atPath: fileURL.path) {
                        try FileManager.default.removeItem(at: fileURL)
                        recordings.remove(at: index)
                        deletedCount += 1
                        print("🗑️ Auto-deleted: \(recording.fileName)")
                    }
                } catch {
                    print("❌ Failed to delete \(recording.fileName): \(error)")
                }
            }
        }

        if deletedCount > 0 {
            print("✅ Auto-deleted \(deletedCount) old synced recordings")
        }
    }

    // MARK: - Safety Monitoring Setup

    private func setupBatteryMonitoring() {
        // Enable battery monitoring on Watch
        WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
        updateBatteryInfo()
    }

    private func updateBatteryInfo() {
        let device = WKInterfaceDevice.current()
        let level = device.batteryLevel
        // batteryLevel returns -1 on simulator or when battery state is unknown
        // In that case, assume full battery to avoid false warnings
        batteryLevel = level < 0 ? 1.0 : level
        isCharging = device.batteryState == .charging || device.batteryState == .full
    }

    private func updateStorageInfo() {
        if let attributes = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let freeSize = attributes[.systemFreeSize] as? Int64 {
            availableStorageMB = Double(freeSize) / (1024 * 1024)
        }
    }

    /// Start safety monitoring timer (runs every 5 seconds during recording)
    private func startSafetyMonitoring() {
        stopSafetyMonitoring()

        safetyTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.checkSafetyConditions()
        }

        // Initial check
        checkSafetyConditions()
    }

    private func stopSafetyMonitoring() {
        safetyTimer?.invalidate()
        safetyTimer = nil
    }

    /// Check battery and storage, show warnings or auto-stop if critical
    private func checkSafetyConditions() {
        updateBatteryInfo()
        updateStorageInfo()

        // Check critical conditions (auto-stop)
        if !isCharging && batteryLevel <= criticalBatteryThreshold {
            interruptionType = .lowBattery
            showInterruptionWarning = true
            WKInterfaceDevice.current().play(.failure)
            emergencyStopRecording()
            return
        }

        if availableStorageMB <= criticalStorageThresholdMB {
            interruptionType = .lowStorage
            showInterruptionWarning = true
            WKInterfaceDevice.current().play(.failure)
            emergencyStopRecording()
            return
        }

        // Check warning conditions (just show status, don't interrupt)
        if !isCharging && batteryLevel <= lowBatteryThreshold {
            showLowBatteryWarning = true
            warningMessage = "LOW POWER: \(Int(batteryLevel * 100))%"
        } else {
            showLowBatteryWarning = false
        }

        if availableStorageMB <= lowStorageThresholdMB {
            showLowStorageWarning = true
            warningMessage = "LOW STORAGE: \(Int(availableStorageMB))MB"
        } else {
            showLowStorageWarning = false
        }

        // Clear warning message if no warnings
        if !showLowBatteryWarning && !showLowStorageWarning {
            warningMessage = ""
        }

        // Auto-save segment for safety
        checkAndSaveSegment()
    }

    /// Emergency stop - save current recording immediately
    private func emergencyStopRecording() {
        guard isRecording else { return }

        print("⚠️ Emergency stop triggered: \(interruptionType.title)")
        stopRecording()
    }

    /// Check if we need to save a segment (for crash safety) or auto-split (for background session)
    private func checkAndSaveSegment() {
        guard isRecording && !isPaused else { return }

        // Check if we need to auto-split recording (every ~55 minutes to stay within session limit)
        if elapsedSeconds >= maxRecordingDurationSeconds {
            print("⏰ [AUTO-SPLIT] Recording reached \(elapsedSeconds)s, auto-splitting...")
            autoSplitRecording()
            return
        }

        // Save segment every segmentDurationSeconds (flush to disk for safety)
        if elapsedSeconds > 0 && elapsedSeconds - lastSegmentTime >= segmentDurationSeconds {
            saveCurrentSegment()
            lastSegmentTime = elapsedSeconds
        }
    }
    
    /// Auto-split recording: save current recording and immediately start a new one
    private func autoSplitRecording() {
        guard isRecording else { return }
        
        print("🔄 [AUTO-SPLIT] Saving segment \(sessionSegmentIndex) and starting new one...")
        
        // Track cumulative duration before splitting
        previousSegmentsDuration += elapsedSeconds
        
        // Increment segment index for next recording
        sessionSegmentIndex += 1
        currentSegmentIndex = sessionSegmentIndex  // Update published property
        
        // Set flag to auto-restart after save
        shouldAutoRestartAfterSave = true
        
        // Stop current recording (will trigger delegate callback)
        stopRecording()
        
        // Haptic feedback to notify user
        WKInterfaceDevice.current().play(.notification)
    }

    /// Save current recording segment without stopping
    private func saveCurrentSegment() {
        guard let recorder = audioRecorder, recorder.isRecording else { return }

        // Force recorder to flush data to disk
        recorder.updateMeters()

        print("💾 Auto-saved segment at \(elapsedSeconds)s")
    }

    // MARK: - Sync Setup

    private func setupSyncCallback() {
        WatchSessionManager.shared.onSyncComplete = { [weak self] fileName, success in
            DispatchQueue.main.async {
                self?.handleSyncComplete(fileName: fileName, success: success)
            }
        }
    }

    private func setupProgressObserver() {
        // Observe sync progress from WatchSessionManager
        WatchSessionManager.shared.$syncProgress
            .receive(on: DispatchQueue.main)
            .sink { [weak self] progress in
                self?.syncProgress = progress
            }
            .store(in: &cancellables)
    }

    private func handleSyncComplete(fileName: String, success: Bool) {
        syncingFileName = nil

        if success {
            // Find and update the recording's sync status
            if let index = recordings.firstIndex(where: { $0.fileName == fileName }) {
                recordings[index].isSynced = true
                print("✅ Marked as synced: \(fileName)")
            }
        } else {
            print("❌ Sync failed for: \(fileName)")
        }
    }

    // MARK: - Sync Recording

    /// Sync a recording to iPhone
    func syncRecording(at index: Int) {
        guard index < recordings.count else { return }

        let recording = recordings[index]

        // Skip if already synced
        guard !recording.isSynced else {
            print("ℹ️ Already synced: \(recording.fileName)")
            return
        }

        // Skip if already syncing
        guard syncingFileName == nil else {
            print("ℹ️ Another sync in progress")
            return
        }

        let fileURL = recFilesDirectory.appendingPathComponent(recording.fileName)

        // Check if file exists
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            print("❌ File not found: \(fileURL.path)")
            return
        }

        syncingFileName = recording.fileName
        WatchSessionManager.shared.transferRecording(fileURL: fileURL, fileName: recording.fileName)
    }

    /// Sync a recording by Recording object
    func syncRecording(_ recording: Recording) {
        if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
            syncRecording(at: index)
        }
    }

    /// Check if a recording is currently syncing
    func isSyncing(_ recording: Recording) -> Bool {
        return syncingFileName == recording.fileName
    }

    // MARK: - Directory Management

    private func createRecFilesDirectoryIfNeeded() {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: recFilesDirectory.path) {
            do {
                try fileManager.createDirectory(at: recFilesDirectory, withIntermediateDirectories: true)
                print("Created rec_files directory at: \(recFilesDirectory.path)")
            } catch {
                print("Failed to create rec_files directory: \(error)")
            }
        }
    }

    // MARK: - Recording Controls

    func handleRecordButtonTap() {
        if !isRecording && !isPaused {
            startRecording()
        } else if isPaused {
            resumeRecording()
        } else {
            stopRecording()
        }
    }

    func startRecording() {
        // Update UI state immediately for responsiveness
        recordingStartTime = Date()
        isRecording = true
        isPaused = false
        elapsedSeconds = 0
        pausedDuration = 0
        lastSegmentTime = 0  // Reset segment tracking

        // Haptic feedback in background (don't block recording start)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.playExtendedHaptic(.notification, count: 2, interval: 0.3)
        }

        // Generate filename
        let baseName = self.generateFileName()
        let tempFileName = "_" + baseName
        let audioFileURL = self.recFilesDirectory.appendingPathComponent(tempFileName)
        self.currentRecordingURL = audioFileURL

        // Try to use pre-prepared recorder for instant start
        if let preparedRecorder = preparedRecorder, isAudioSessionActive {
            // Rename the prepared temp file to actual recording file
            let preparedURL = preparedRecorderURL
            
            // Stop and release the prepared recorder
            preparedRecorder.stop()
            self.preparedRecorder = nil
            self.preparedRecorderURL = nil
            
            // Delete the temp file if it exists
            if let url = preparedURL {
                try? FileManager.default.removeItem(at: url)
            }
            
            // Create new recorder with actual filename (fast since session is already active)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else { return }
                self.createAndStartRecorder(at: audioFileURL)
            }
        } else {
            // Fallback: full initialization (slower)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else { return }
                self.initializeAndStartRecording(at: audioFileURL)
            }
        }
    }
    
    /// Create recorder and start recording (audio session already active)
    private func createAndStartRecorder(at audioFileURL: URL) {
        do {
            // Use Linear PCM (WAV) format
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: self.sampleRate,
                AVNumberOfChannelsKey: self.channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]

            let recorder = try AVAudioRecorder(url: audioFileURL, settings: settings)
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            _ = recorder.prepareToRecord()

            if recorder.record() {
                DispatchQueue.main.async {
                    self.audioRecorder = recorder
                    self.startTimer()
                    self.startSafetyMonitoring()
                    self.extendedRuntimeManager.startSession()
                    print("🎙️ [FAST] Started WAV recording to: \(audioFileURL.path)")
                }
            } else {
                throw NSError(domain: "RecordingError", code: -1)
            }
        } catch {
            print("❌ Failed to start recording: \(error)")
            // Fallback to full initialization
            self.initializeAndStartRecording(at: audioFileURL)
        }
    }
    
    /// Full initialization and start recording (slower, used as fallback)
    private func initializeAndStartRecording(at audioFileURL: URL) {
        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.playAndRecord, mode: .default, options: [])
            try audioSession.setActive(true, options: [])
            self.isAudioSessionActive = true

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: self.sampleRate,
                AVNumberOfChannelsKey: self.channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]

            let recorder = try AVAudioRecorder(url: audioFileURL, settings: settings)
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            _ = recorder.prepareToRecord()

            if recorder.record() {
                DispatchQueue.main.async {
                    self.audioRecorder = recorder
                    self.startTimer()
                    self.startSafetyMonitoring()
                    self.extendedRuntimeManager.startSession()
                    print("🎙️ [FULL] Started WAV recording to: \(audioFileURL.path)")
                }
            } else {
                throw NSError(domain: "RecordingError", code: -1)
            }
        } catch {
            print("❌ Failed to start recording: \(error)")
            DispatchQueue.main.async {
                self.isRecording = false
                self.warningMessage = "RECORDING FAILED"
            }
        }
    }

    func pauseRecording() {
        guard isRecording && !isPaused else { return }

        isPaused = true
        pauseStartTime = Date()
        audioRecorder?.pause()
        stopTimer()
    }

    func resumeRecording() {
        guard isPaused else { return }

        isPaused = false

        // Calculate paused duration
        if let pauseStart = pauseStartTime {
            pausedDuration += Date().timeIntervalSince(pauseStart)
        }

        audioRecorder?.record()
        startTimer()
    }

    func stopRecording() {
        guard isRecording else { return }

        // Haptic feedback for recording stop (long vibration) - only if not auto-split
        if !shouldAutoRestartAfterSave {
            playExtendedHaptic(.notification, count: 4, interval: 0.15)
        }

        isRecording = false
        isPaused = false
        stopTimer()
        stopSafetyMonitoring()  // Stop battery/storage monitoring
        
        // Only stop extended session if not auto-splitting
        if !shouldAutoRestartAfterSave {
            extendedRuntimeManager.stopSession()  // Stop background session
        }

        // Store pending info for delegate callback
        if let startTime = recordingStartTime,
           let tempURL = currentRecordingURL,
           elapsedSeconds > 0 {
            pendingRecordingInfo = (startTime, tempURL, elapsedSeconds)
        }

        // Stop recording - delegate will be called when file is safely closed
        // Apple recommended: let the delegate handle file finalization
        audioRecorder?.stop()

        print("🛑 Recording stopped, waiting for delegate callback...")
    }

    // MARK: - AVAudioRecorderDelegate (Apple Recommended Safe File Handling)

    /// Called when recording finishes - this is the SAFE point to process the file
    /// Apple Doc: https://developer.apple.com/documentation/avfaudio/avaudiorecorderdelegate
    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        print("📁 [DELEGATE] audioRecorderDidFinishRecording - success: \(flag)")

        DispatchQueue.main.async { [weak self] in
            self?.finalizeRecording(success: flag)
        }
    }

    /// Called when an encoding error occurs during recording
    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        print("❌ [DELEGATE] Encode error: \(error?.localizedDescription ?? "unknown")")

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }

            // Show sci-fi warning (tap to dismiss)
            self.interruptionType = .encodeError
            self.showInterruptionWarning = true
            WKInterfaceDevice.current().play(.failure)

            // Still try to save what we have
            self.finalizeRecording(success: false)
        }
    }

    /// Minimum recording duration in seconds (recordings shorter than this will be discarded)
    private let minimumRecordingDuration: Int = 10

    /// Finalize recording after delegate confirms file is closed
    private func finalizeRecording(success: Bool) {
        guard let info = pendingRecordingInfo else {
            print("⚠️ No pending recording info")
            resetRecordingState()
            return
        }

        let tempURL = info.tempURL
        let startTime = info.startTime
        let duration = info.duration

        // Check if recording is too short (< 10 seconds)
        if duration < minimumRecordingDuration {
            print("⚠️ Recording too short (\(duration)s < \(minimumRecordingDuration)s), discarding...")

            // Delete the temp file
            do {
                if FileManager.default.fileExists(atPath: tempURL.path) {
                    try FileManager.default.removeItem(at: tempURL)
                    print("🗑️ Deleted short recording: \(tempURL.lastPathComponent)")
                }
            } catch {
                print("❌ Failed to delete short recording: \(error)")
            }

            // Show simple hint at bottom (not popup)
            showTooShortHint = true
            WKInterfaceDevice.current().play(.failure)

            // Auto-hide hint after 3 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.showTooShortHint = false
            }

            // Reset state
            resetRecordingState()
            return
        }

        // Fix WAV header (in case it has incorrect duration)
        fixWAVHeader(at: tempURL)

        // Rename from _xxx.wav to xxx.wav
        let tempFileName = tempURL.lastPathComponent
        let finalFileName = String(tempFileName.dropFirst())  // Remove leading "_"
        let finalURL = recFilesDirectory.appendingPathComponent(finalFileName)

        do {
            // Remove existing file if any
            if FileManager.default.fileExists(atPath: finalURL.path) {
                try FileManager.default.removeItem(at: finalURL)
            }
            try FileManager.default.moveItem(at: tempURL, to: finalURL)
            print("✅ Renamed \(tempFileName) -> \(finalFileName)")
        } catch {
            print("❌ Failed to rename file: \(error)")
            // Use temp file name if rename fails
        }

        let actualURL = FileManager.default.fileExists(atPath: finalURL.path) ? finalURL : tempURL
        let fileSize = getFileSize(url: actualURL)

        let recording = Recording(
            fileName: actualURL.lastPathComponent,
            duration: duration,
            startTime: startTime,
            fileSize: fileSize,
            isSynced: false
        )

        recordings.insert(recording, at: 0)
        print("✅ Saved WAV recording: \(recording.fileName), size: \(fileSize), success: \(success)")

        // Check if we should auto-restart (for auto-split functionality)
        let needsAutoRestart = shouldAutoRestartAfterSave
        shouldAutoRestartAfterSave = false
        
        // HIGH-SPEED MODE: Auto-sync newly completed recording immediately
        // This uses push mode (Watch initiates transfer) instead of pull mode (iPhone requests)
        // Push mode is significantly faster as it eliminates request-response overhead
        // Note: Also sync intermediate segments during auto-split to avoid data loss
        WatchSessionManager.shared.autoSyncNewRecording(fileURL: actualURL, fileName: recording.fileName)

        // Reset state (but preserve session naming if auto-splitting)
        resetRecordingState(preserveSessionNaming: needsAutoRestart)
        
        // Auto-restart recording if this was an auto-split
        if needsAutoRestart {
            print("🔄 [AUTO-SPLIT] Auto-restarting recording with segment \(sessionSegmentIndex)...")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.startRecording()
            }
        }
    }

    /// Reset all recording state
    /// - Parameter preserveSessionNaming: If true, keeps sessionBaseFileName and sessionSegmentIndex for auto-split continuation
    private func resetRecordingState(preserveSessionNaming: Bool = false) {
        elapsedSeconds = 0
        recordingStartTime = nil
        pausedDuration = 0
        pauseStartTime = nil
        currentRecordingURL = nil
        lastSegmentTime = 0
        pendingRecordingInfo = nil
        
        // Reset session naming only if not continuing (not auto-split)
        if !preserveSessionNaming {
            sessionBaseFileName = nil
            sessionSegmentIndex = 0
            currentSegmentIndex = 0
            previousSegmentsDuration = 0
        }

        // Deactivate audio session with notification to other apps
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            print("✅ Audio session deactivated with notification")
        } catch {
            print("⚠️ Failed to deactivate audio session: \(error)")
        }
    }

    // MARK: - Long Press to Stop (hold for 3 seconds)

    /// Start the long press timer and animation (user started pressing)
    func startLongPressTimer() {
        guard isRecording && !isPreparingToStop else {
            print("⏱️ [TIMER] startLongPressTimer ignored - isRecording:\(isRecording), isPreparingToStop:\(isPreparingToStop)")
            return
        }

        print("⏱️ [TIMER] Starting long press timer")
        isPreparingToStop = true
        stopProgress = 0

        // Start progress timer for animation
        stopHoldTimer?.invalidate()
        let startTime = Date()
        stopHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self = self, self.isPreparingToStop else {
                print("⏱️ [TIMER] Timer tick ignored - self nil or not preparing")
                timer.invalidate()
                return
            }

            let elapsed = Date().timeIntervalSince(startTime)
            self.stopProgress = min(elapsed / self.stopHoldDuration, 1.0)

            // Log progress every 0.5 seconds
            if Int(elapsed * 2) != Int((elapsed - 0.05) * 2) {
                print("⏱️ [TIMER] Progress: \(String(format: "%.1f", elapsed))s / \(self.stopHoldDuration)s = \(String(format: "%.0f", self.stopProgress * 100))%")
            }

            // 进度到100%时自动停止录音，无需等待松手
            if self.stopProgress >= 1.0 {
                print("✅ [TIMER] Progress reached 100% - auto stopping")
                timer.invalidate()
                self.completeLongPress()
            }
        }
    }

    /// Cancel the long press (user released before 3 seconds)
    func cancelLongPress() {
        guard isPreparingToStop else {
            print("❌ [TIMER] cancelLongPress ignored - not preparing to stop")
            return
        }

        print("❌ [TIMER] Canceling long press, progress was: \(String(format: "%.0f", stopProgress * 100))%")
        stopHoldTimer?.invalidate()
        stopHoldTimer = nil
        isPreparingToStop = false
        stopProgress = 0
    }

    /// Complete the long press - stop recording (called when LongPressGesture completes)
    func completeLongPress() {
        print("✅ [TIMER] Completing long press - stopping recording")
        stopHoldTimer?.invalidate()
        stopHoldTimer = nil
        isPreparingToStop = false
        stopProgress = 0

        stopRecording()
    }

    func deleteRecording(at index: Int) {
        guard index < recordings.count else { return }

        let recording = recordings[index]
        let fileURL = recFilesDirectory.appendingPathComponent(recording.fileName)

        // Delete file from disk
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
                print("Deleted file: \(fileURL.path)")
            }
        } catch {
            print("Failed to delete file: \(error)")
        }

        // Remove from list
        recordings.remove(at: index)
    }
    
    /// Delete an entire recording group (main file + all segments)
    func deleteRecordingGroup(_ group: RecordingGroup) {
        for recording in group.allRecordings {
            let fileURL = recFilesDirectory.appendingPathComponent(recording.fileName)
            
            // Delete file from disk
            do {
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try FileManager.default.removeItem(at: fileURL)
                    print("Deleted file: \(fileURL.path)")
                }
            } catch {
                print("Failed to delete file: \(error)")
            }
            
            // Remove from list
            if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
                recordings.remove(at: index)
            }
        }
        print("✅ Deleted recording group: \(group.id) (\(group.totalCount) files)")
    }
    
    /// Sync an entire recording group (main file + all segments)
    func syncRecordingGroup(_ group: RecordingGroup) {
        // Sync all recordings in the group, starting with main
        for recording in group.allRecordings {
            if !recording.isSynced {
                if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
                    syncRecording(at: index)
                    return  // Only start one sync at a time
                }
            }
        }
    }
    
    /// Check if any recording in the group is currently syncing
    func isGroupSyncing(_ group: RecordingGroup) -> Bool {
        return group.allRecordings.contains { syncingFileName == $0.fileName }
    }

    // MARK: - Load Recordings from Disk

    func loadRecordingsFromDisk() {
        let fileManager = FileManager.default

        do {
            let files = try fileManager.contentsOfDirectory(
                at: recFilesDirectory,
                includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )

            // Filter WAV files only, exclude temp files (starting with "_")
            let audioFiles = files.filter {
                let ext = $0.pathExtension.lowercased()
                let fileName = $0.lastPathComponent
                // Skip temp files - they are incomplete recordings being processed
                return ext == "wav" && !fileName.hasPrefix("_")
            }

            var loadedRecordings: [Recording] = []

            for fileURL in audioFiles {
                if let recording = createRecording(from: fileURL) {
                    loadedRecordings.append(recording)
                }
            }

            // Sort by start time (newest first)
            loadedRecordings.sort { $0.startTime > $1.startTime }

            recordings = loadedRecordings
            print("Loaded \(recordings.count) recordings from rec_files")

        } catch {
            print("Failed to load recordings: \(error)")
            recordings = []
        }
    }

    private func createRecording(from fileURL: URL) -> Recording? {
        let fileManager = FileManager.default

        do {
            let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
            let creationDate = attributes[.creationDate] as? Date ?? Date()
            let fileSize = attributes[.size] as? Int64 ?? 0

            // Get audio duration
            let duration = getAudioDuration(url: fileURL)

            return Recording(
                fileName: fileURL.lastPathComponent,
                duration: duration,
                startTime: creationDate,
                fileSize: formatFileSize(bytes: fileSize),
                isSynced: false
            )
        } catch {
            print("Failed to get file attributes: \(error)")
            return nil
        }
    }

    // MARK: - Timer

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }

            if let startTime = self.recordingStartTime {
                let totalElapsed = Date().timeIntervalSince(startTime) - self.pausedDuration
                self.elapsedSeconds = Int(totalElapsed)
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - WAV Header Fix & Orphaned Files Recovery

    /// Fix WAV header to have correct file size and data size
    /// Uses FileHandle to avoid loading entire file into memory (critical for watchOS memory limits)
    /// WAV files may have variable header structure, need to find "data" chunk position
    private func fixWAVHeader(at url: URL) {
        do {
            // Get file size without loading entire file
            let fileAttributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let fileSizeNumber = fileAttributes[.size] as? Int64 else {
                print("⚠️ Could not get file size")
                return
            }
            let fileSize = Int(fileSizeNumber)

            guard fileSize > 44 else {
                print("⚠️ WAV file too small: \(fileSize) bytes")
                return
            }

            // Open file for reading and writing
            let fileHandle = try FileHandle(forUpdating: url)
            defer { try? fileHandle.close() }

            // Read first 12 bytes to verify RIFF header
            let headerData = try fileHandle.read(upToCount: 12) ?? Data()
            guard headerData.count >= 12 else {
                print("⚠️ Could not read WAV header")
                return
            }

            // Verify RIFF header
            let riffHeader = String(data: headerData[0..<4], encoding: .ascii)
            guard riffHeader == "RIFF" else {
                print("⚠️ Not a valid RIFF file")
                return
            }

            // Fix RIFF chunk size at offset 4
            try fileHandle.seek(toOffset: 4)
            var riffSize = UInt32(fileSize - 8).littleEndian
            let riffSizeData = Data(bytes: &riffSize, count: 4)
            try fileHandle.write(contentsOf: riffSizeData)

            // Find "data" chunk using two strategies:
            // 1. Standard chunk traversal
            // 2. Fallback: linear scan for "data" signature (handles corrupted chunk sizes)
            var dataChunkOffset: UInt64?
            let maxHeaderScan: UInt64 = 1024  // Don't scan more than 1KB for header

            // Strategy 1: Standard chunk traversal
            var offset: UInt64 = 12  // Skip "RIFF" + size + "WAVE"
            while offset < min(UInt64(fileSize) - 8, maxHeaderScan) {
                try fileHandle.seek(toOffset: offset)
                guard let chunkHeader = try fileHandle.read(upToCount: 8), chunkHeader.count == 8 else {
                    break
                }

                let chunkID = String(data: chunkHeader[0..<4], encoding: .ascii) ?? ""
                let chunkSize = chunkHeader[4..<8].withUnsafeBytes {
                    $0.load(as: UInt32.self).littleEndian
                }

                if chunkID == "data" {
                    dataChunkOffset = offset
                    print("📍 Found 'data' chunk at offset \(offset) via traversal")
                    break
                }

                // Validate chunkSize to prevent infinite loop from corrupted headers
                let nextOffset = offset + 8 + UInt64(chunkSize)
                if nextOffset <= offset || nextOffset > maxHeaderScan {
                    print("⚠️ Invalid chunk size \(chunkSize) at offset \(offset), trying linear scan")
                    break
                }
                offset = nextOffset
            }

            // Strategy 2: Linear scan for "data" if traversal failed
            if dataChunkOffset == nil {
                print("🔍 Falling back to linear scan for 'data' chunk")
                try fileHandle.seek(toOffset: 12)
                if let scanData = try fileHandle.read(upToCount: Int(maxHeaderScan)) {
                    // Search for "data" signature
                    let dataSignature: [UInt8] = [0x64, 0x61, 0x74, 0x61]  // "data"
                    for i in 0..<(scanData.count - 4) {
                        if scanData[i] == dataSignature[0] &&
                           scanData[i+1] == dataSignature[1] &&
                           scanData[i+2] == dataSignature[2] &&
                           scanData[i+3] == dataSignature[3] {
                            dataChunkOffset = UInt64(12 + i)
                            print("📍 Found 'data' chunk at offset \(12 + i) via linear scan")
                            break
                        }
                    }
                }
            }

            guard let dataOffset = dataChunkOffset else {
                print("⚠️ Could not find 'data' chunk in WAV file")
                return
            }

            // Fix data chunk size at dataOffset + 4
            let actualDataSize = UInt32(fileSize - Int(dataOffset) - 8)
            try fileHandle.seek(toOffset: dataOffset + 4)
            var dataSizeLE = actualDataSize.littleEndian
            let dataSizeData = Data(bytes: &dataSizeLE, count: 4)
            try fileHandle.write(contentsOf: dataSizeData)

            // Sync to disk
            try fileHandle.synchronize()

            print("✅ Fixed WAV header: RIFF size=\(fileSize - 8), data chunk at \(dataOffset), data size=\(actualDataSize)")

        } catch {
            print("❌ Failed to fix WAV header: \(error)")
        }
    }

    /// Fix orphaned recordings (files starting with "_") from app crash/unexpected termination
    /// These are incomplete recordings where the header may have incorrect duration
    private func fixOrphanedRecordings() {
        let fileManager = FileManager.default

        do {
            let files = try fileManager.contentsOfDirectory(
                at: recFilesDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )

            // Find files starting with "_" (incomplete recordings)
            let orphanedFiles = files.filter { $0.lastPathComponent.hasPrefix("_") }

            for tempURL in orphanedFiles {
                let tempFileName = tempURL.lastPathComponent
                let finalFileName = String(tempFileName.dropFirst())  // Remove leading "_"
                let finalURL = recFilesDirectory.appendingPathComponent(finalFileName)

                print("🔧 Found orphaned recording: \(tempFileName)")

                // Fix WAV header first
                fixWAVHeader(at: tempURL)

                // Rename to final name
                do {
                    if fileManager.fileExists(atPath: finalURL.path) {
                        try fileManager.removeItem(at: finalURL)
                    }
                    try fileManager.moveItem(at: tempURL, to: finalURL)
                    print("✅ Recovered orphaned recording: \(finalFileName)")
                } catch {
                    print("❌ Failed to recover \(tempFileName): \(error)")
                }
            }

            if orphanedFiles.count > 0 {
                print("✅ Recovered \(orphanedFiles.count) orphaned recording(s)")
            }

        } catch {
            print("❌ Failed to scan for orphaned recordings: \(error)")
        }
    }

    // MARK: - Helpers

    /// Generate base file name for a new recording session
    private func generateBaseFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return "rec_\(formatter.string(from: Date()))"
    }
    
    /// Generate file name for current segment
    /// First segment: rec_yyyyMMdd_HHmmss.wav
    /// Subsequent segments: rec_yyyyMMdd_HHmmss_01.wav, rec_yyyyMMdd_HHmmss_02.wav, etc.
    private func generateFileName() -> String {
        guard let baseName = sessionBaseFileName else {
            // New session - generate base name
            let newBaseName = generateBaseFileName()
            sessionBaseFileName = newBaseName
            sessionSegmentIndex = 0
            return "\(newBaseName).wav"
        }
        
        // Continuing session - use base name with segment suffix
        if sessionSegmentIndex == 0 {
            return "\(baseName).wav"
        } else {
            return "\(baseName)_\(String(format: "%02d", sessionSegmentIndex)).wav"
        }
    }

    private func getFileSize(url: URL) -> String {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            if let size = attributes[.size] as? Int64 {
                return formatFileSize(bytes: size)
            }
        } catch {
            print("Failed to get file size: \(error)")
        }
        return "0 KB"
    }

    private func formatFileSize(bytes: Int64) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        } else if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
        }
    }

    private func getAudioDuration(url: URL) -> Int {
        // For WAV files, prefer lightweight header parsing to avoid loading entire file
        if url.pathExtension.lowercased() == "wav" {
            if let duration = getWAVDurationFromHeader(url: url) {
                return duration
            }

            // Fallback: estimate from file size (8kHz, 16-bit, mono WAV = 16,000 bytes/sec)
            if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64 {
                let estimated = Int(size / 16000)
                print("📊 Estimated duration from file size: \(estimated)s")
                return estimated
            }
        }

        // For non-WAV files, use AVAudioPlayer
        do {
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            let duration = Int(audioPlayer.duration)
            if duration > 0 {
                return duration
            }
        } catch {
            print("⚠️ AVAudioPlayer failed: \(error.localizedDescription)")
        }

        return 0
    }

    /// Calculate WAV duration directly from header
    /// Uses FileHandle to only read header bytes (max 1KB), avoiding memory issues on watchOS
    private func getWAVDurationFromHeader(url: URL) -> Int? {
        do {
            let fileHandle = try FileHandle(forReadingFrom: url)
            defer { try? fileHandle.close() }

            // Read first 1KB which should contain all header chunks
            let maxHeaderSize = 1024
            guard let headerData = try fileHandle.read(upToCount: maxHeaderSize),
                  headerData.count > 44 else {
                return nil
            }

            // Verify RIFF/WAVE header
            let riffHeader = String(data: headerData[0..<4], encoding: .ascii)
            let waveHeader = String(data: headerData[8..<12], encoding: .ascii)
            guard riffHeader == "RIFF" && waveHeader == "WAVE" else {
                return nil
            }

            // Find fmt chunk to get sample rate and other info
            var offset = 12
            var sampleRate: UInt32 = 8000
            var bitsPerSample: UInt16 = 16
            var numChannels: UInt16 = 1
            var dataSize: UInt32 = 0

            while offset < headerData.count - 8 {
                let chunkID = String(data: headerData[offset..<(offset + 4)], encoding: .ascii) ?? ""
                let chunkSize = headerData[offset + 4..<offset + 8].withUnsafeBytes {
                    $0.load(as: UInt32.self).littleEndian
                }

                if chunkID == "fmt " && chunkSize >= 16 && offset + 24 <= headerData.count {
                    numChannels = headerData[offset + 10..<offset + 12].withUnsafeBytes {
                        $0.load(as: UInt16.self).littleEndian
                    }
                    sampleRate = headerData[offset + 12..<offset + 16].withUnsafeBytes {
                        $0.load(as: UInt32.self).littleEndian
                    }
                    bitsPerSample = headerData[offset + 22..<offset + 24].withUnsafeBytes {
                        $0.load(as: UInt16.self).littleEndian
                    }
                } else if chunkID == "data" {
                    dataSize = chunkSize
                    break
                }

                offset += 8 + Int(chunkSize)
            }

            guard dataSize > 0 && sampleRate > 0 else {
                return nil
            }

            // Calculate duration: dataSize / (sampleRate * numChannels * bitsPerSample / 8)
            let bytesPerSecond = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample) / 8
            let duration = Int(dataSize / bytesPerSecond)

            print("📊 WAV duration from header: \(duration)s (rate=\(sampleRate), channels=\(numChannels), bits=\(bitsPerSample), dataSize=\(dataSize))")
            return duration

        } catch {
            print("⚠️ Failed to read WAV header: \(error)")
            return nil
        }
    }

    /// Get full file URL for a recording
    func getRecordingURL(for recording: Recording) -> URL {
        return recFilesDirectory.appendingPathComponent(recording.fileName)
    }

    /// Refresh recordings list from disk
    func refreshRecordings() {
        loadRecordingsFromDisk()
    }

    // MARK: - Haptic Feedback

    /// Play extended haptic feedback (multiple pulses for longer feel)
    private func playExtendedHaptic(_ type: WKHapticType, count: Int = 2, interval: TimeInterval = 0.15) {
        let device = WKInterfaceDevice.current()
        device.play(type)

        // Play additional haptics with delay
        for i in 1..<count {
            DispatchQueue.main.asyncAfter(deadline: .now() + interval * Double(i)) {
                device.play(type)
            }
        }
    }
}
