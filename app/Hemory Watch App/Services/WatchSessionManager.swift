//
//  WatchSessionManager.swift
//  Hemory Watch App
//
//  Watch-side WatchConnectivity manager for file transfer to iPhone
//

import Foundation
import WatchConnectivity
import WatchKit
import Combine

class WatchSessionManager: NSObject, ObservableObject {
    static let shared = WatchSessionManager()

    private var session: WCSession?
    @Published var isPhoneReachable = false
    @Published var transferringFileNames: Set<String> = []
    @Published var syncProgress: Double = 0
    @Published var isBackgroundSyncActive = false
    
    // MARK: - High-Speed Transfer Mode Settings
    /// Enable parallel file transfers for faster sync (default: true)
    var enableParallelTransfers: Bool = true
    /// Maximum concurrent transfers (WCSession supports up to 5 concurrent transfers efficiently)
    let maxConcurrentTransfers: Int = 3
    /// Auto-sync recordings when complete (push mode, faster than pull mode)
    var autoSyncOnRecordingComplete: Bool = true

    // Current file transfers (support multiple parallel transfers)
    private var activeTransfers: [String: WCSessionFileTransfer] = [:]
    private var transferProgressTimers: [String: Timer] = [:]
    private var lastLoggedProgress: [String: Int] = [:]
    private var completionTimeoutTimers: [String: Timer] = [:]
    
    // Legacy single-transfer support (deprecated, for backward compatibility)
    private var currentFileTransfer: WCSessionFileTransfer?
    private var progressTimer: Timer?
    private var currentTransferFileName: String?

    // Background sync session
    private var syncExtendedSession: WKExtendedRuntimeSession?
    
    // Pending sync queue (for background continuation)
    private var pendingSyncFiles: [String] = []
    private let pendingSyncKey = "pendingSyncFiles"

    // Callback for sync completion
    var onSyncComplete: ((String, Bool) -> Void)?

    private override init() {
        super.init()
        loadPendingSyncFiles()
        setupSession()
    }

    private func setupSession() {
        #if targetEnvironment(simulator)
        print("⚠️ [WatchSession] Running on SIMULATOR - WatchConnectivity will NOT work!")
        print("⚠️ [WatchSession] Please test on real devices for sync functionality")
        return
        #endif
        
        if WCSession.isSupported() {
            session = WCSession.default
            session?.delegate = self
            session?.activate()
            print("⌚️ [WatchSession] WCSession setup complete, activating...")
        } else {
            print("❌ [WatchSession] WCSession not supported on this device")
        }
    }
    
    // MARK: - Pending Sync Persistence
    
    private func loadPendingSyncFiles() {
        pendingSyncFiles = UserDefaults.standard.stringArray(forKey: pendingSyncKey) ?? []
        if !pendingSyncFiles.isEmpty {
            print("⌚️ [WatchSession] Loaded \(pendingSyncFiles.count) pending sync files")
        }
    }
    
    private func savePendingSyncFiles() {
        UserDefaults.standard.set(pendingSyncFiles, forKey: pendingSyncKey)
    }
    
    func addToPendingSync(fileName: String) {
        if !pendingSyncFiles.contains(fileName) {
            pendingSyncFiles.append(fileName)
            savePendingSyncFiles()
            print("⌚️ [WatchSession] Added to pending sync: \(fileName)")
        }
    }
    
    func removeFromPendingSync(fileName: String) {
        pendingSyncFiles.removeAll { $0 == fileName }
        savePendingSyncFiles()
    }
    
    func getPendingSyncFiles() -> [String] {
        return pendingSyncFiles
    }
    
    // MARK: - Background Sync Session
    
    func startBackgroundSyncSession() {
        guard syncExtendedSession == nil || syncExtendedSession?.state != .running else {
            print("⌚️ [WatchSession] Background sync session already running")
            return
        }
        
        syncExtendedSession?.invalidate()
        syncExtendedSession = WKExtendedRuntimeSession()
        syncExtendedSession?.delegate = self
        syncExtendedSession?.start()
        
        DispatchQueue.main.async {
            self.isBackgroundSyncActive = true
        }
        print("🚀 [WatchSession] Starting background sync session")
    }
    
    func stopBackgroundSyncSession() {
        guard let session = syncExtendedSession else {
            return
        }
        
        // Only invalidate if session is actually running or scheduled
        let currentState = session.state
        if currentState == .running || currentState == .scheduled {
            session.invalidate()
            print("🛑 [WatchSession] Stopped background sync session (was \(currentState.rawValue))")
        } else {
            print("ℹ️ [WatchSession] Sync session not running (state: \(currentState.rawValue)), skipping invalidate")
        }
        
        syncExtendedSession = nil
        
        DispatchQueue.main.async {
            self.isBackgroundSyncActive = false
        }
    }
    
    // MARK: - Session Management
    
    func ensureSessionActive() {
        #if targetEnvironment(simulator)
        print("⚠️ [WatchSession] Simulator - skipping session check")
        return
        #endif
        
        guard let session = session else {
            print("❌ [WatchSession] No session, calling setupSession...")
            setupSession()
            return
        }
        
        print("⌚️ [WatchSession] Checking session state...")
        print("⌚️ [WatchSession] activationState: \(session.activationState.rawValue)")
        print("⌚️ [WatchSession] isReachable: \(session.isReachable)")
        
        if session.activationState != .activated {
            print("⌚️ [WatchSession] Session not activated, re-activating...")
            session.activate()
        }
        
        // Resume pending syncs if any
        if !pendingSyncFiles.isEmpty && session.isReachable {
            print("⌚️ [WatchSession] Resuming \(pendingSyncFiles.count) pending syncs")
            resumePendingSyncs()
        }
    }
    
    private func resumePendingSyncs() {
        guard let firstFile = pendingSyncFiles.first else { return }
        
        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        
        let fileURL = documentsPath.appendingPathComponent("rec_files", isDirectory: true).appendingPathComponent(firstFile)
        
        if fileManager.fileExists(atPath: fileURL.path) {
            transferRecording(fileURL: fileURL, fileName: firstFile)
        } else {
            removeFromPendingSync(fileName: firstFile)
            resumePendingSyncs()
        }
    }

    /// Transfer a recording file to iPhone (High-Speed Mode)
    /// - Uses parallel transfers when enabled for faster sync
    /// - Does NOT require isReachable - WCSession queues transfers automatically
    /// - Transfers continue in background even when Watch app is not active
    func transferRecording(fileURL: URL, fileName: String) {
        guard let session = session else {
            print("❌ WCSession not available")
            onSyncComplete?(fileName, false)
            return
        }

        guard session.activationState == .activated else {
            print("❌ WCSession not activated, queuing for later")
            addToPendingSync(fileName: fileName)
            // Don't call onSyncComplete with failure - file is queued for later
            return
        }
        
        print("📱 [SYNC] isCompanionAppInstalled: \(session.isCompanionAppInstalled)")
        print("📱 [SYNC] isReachable: \(session.isReachable)")
        print("📱 [SYNC] outstandingFileTransfers: \(session.outstandingFileTransfers.count)")
        print("📱 [SYNC] parallelTransfers: \(enableParallelTransfers), maxConcurrent: \(maxConcurrentTransfers)")
        
        guard session.isCompanionAppInstalled else {
            print("❌ Companion app not installed")
            onSyncComplete?(fileName, false)
            return
        }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            print("❌ File not found: \(fileURL.path)")
            onSyncComplete?(fileName, false)
            return
        }
        
        // Skip if already transferring this file
        if activeTransfers[fileName] != nil || transferringFileNames.contains(fileName) {
            print("ℹ️ [SYNC] Already transferring: \(fileName)")
            return
        }
        
        // Check concurrent transfer limit (only if parallel mode enabled)
        if enableParallelTransfers && activeTransfers.count >= maxConcurrentTransfers {
            print("⏳ [SYNC] Max concurrent transfers reached (\(maxConcurrentTransfers)), queuing: \(fileName)")
            addToPendingSync(fileName: fileName)
            return
        }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
        print("📤 [HIGH-SPEED] Starting transfer: \(fileName), size: \(fileSize) bytes")

        // Start background session for transfer
        startBackgroundSyncSession()
        
        // Add to pending sync for recovery (will be removed on success)
        addToPendingSync(fileName: fileName)

        DispatchQueue.main.async {
            self.transferringFileNames.insert(fileName)
        }

        let metadata: [String: Any] = [
            "fileName": fileName,
            "fileSize": fileSize,
            "timestamp": Date().timeIntervalSince1970,
            "highSpeedMode": true  // Flag for iPhone to know this is push mode
        ]

        // Start the transfer - WCSession handles queuing if not reachable
        let transfer = session.transferFile(fileURL, metadata: metadata)
        activeTransfers[fileName] = transfer
        
        // Start progress monitoring for this specific transfer
        startProgressMonitoring(for: fileName, transfer: transfer)
        
        // Legacy support
        currentFileTransfer = transfer
        currentTransferFileName = fileName
    }
    
    // MARK: - Batch Transfer (High-Speed Mode)
    
    /// Transfer multiple files in parallel for faster sync
    /// - Parameter files: Array of (fileURL, fileName) tuples
    func transferRecordingsBatch(files: [(URL, String)]) {
        guard enableParallelTransfers else {
            // Fallback to sequential if parallel disabled
            for (url, name) in files {
                transferRecording(fileURL: url, fileName: name)
            }
            return
        }
        
        print("🚀 [HIGH-SPEED] Starting batch transfer of \(files.count) files")
        
        for (url, name) in files.prefix(maxConcurrentTransfers) {
            transferRecording(fileURL: url, fileName: name)
        }
        
        // Queue remaining files
        for (_, name) in files.dropFirst(maxConcurrentTransfers) {
            addToPendingSync(fileName: name)
        }
    }
    
    /// Auto-sync a newly completed recording (called from RecordingViewModel)
    func autoSyncNewRecording(fileURL: URL, fileName: String) {
        guard autoSyncOnRecordingComplete else {
            print("ℹ️ [AUTO-SYNC] Disabled, skipping: \(fileName)")
            return
        }
        
        print("🔄 [AUTO-SYNC] Auto-syncing new recording: \(fileName)")
        transferRecording(fileURL: fileURL, fileName: fileName)
    }

    // MARK: - Progress Monitoring (High-Speed Parallel Transfer Support)
    
    private func startProgressMonitoring(for fileName: String, transfer: WCSessionFileTransfer) {
        // Stop existing timer for this file if any
        transferProgressTimers[fileName]?.invalidate()
        lastLoggedProgress[fileName] = -1

        let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }

            let progress = transfer.progress.fractionCompleted
            let progressPercent = Int(progress * 100)

            // Update overall sync progress (average of all active transfers)
            DispatchQueue.main.async {
                if self.activeTransfers.isEmpty {
                    self.syncProgress = progress
                } else {
                    let totalProgress = self.activeTransfers.values.reduce(0.0) { $0 + $1.progress.fractionCompleted }
                    self.syncProgress = totalProgress / Double(self.activeTransfers.count)
                }
            }

            let lastProgress = self.lastLoggedProgress[fileName] ?? -1
            if progressPercent % 20 == 0 && progressPercent != lastProgress {
                self.lastLoggedProgress[fileName] = progressPercent
                print("📊 [\(fileName)] Transfer progress: \(progressPercent)%")

                if progressPercent >= 100 {
                    print("✅ [\(fileName)] Transfer data sent, waiting for confirmation...")
                    self.startCompletionTimeout(for: fileName)
                }
            }
        }
        
        transferProgressTimers[fileName] = timer
    }
    
    private func startCompletionTimeout(for fileName: String) {
        completionTimeoutTimers[fileName]?.invalidate()
        
        // Reduced timeout to 30 seconds for faster failure detection
        completionTimeoutTimers[fileName] = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: false) { [weak self] _ in
            guard let self = self else { return }

            if self.activeTransfers[fileName] != nil {
                print("⏰ [\(fileName)] Completion timeout - transfer may have failed")
                self.handleTransferCompletion(fileName: fileName, success: false)
            }
        }
    }
    
    private func stopProgressMonitoring(for fileName: String) {
        transferProgressTimers[fileName]?.invalidate()
        transferProgressTimers.removeValue(forKey: fileName)
        completionTimeoutTimers[fileName]?.invalidate()
        completionTimeoutTimers.removeValue(forKey: fileName)
        lastLoggedProgress.removeValue(forKey: fileName)
    }

    private func startProgressMonitoring() {
        // Legacy method - redirect to new implementation if we have a current transfer
        guard let fileName = currentTransferFileName, let transfer = currentFileTransfer else {
            return
        }
        startProgressMonitoring(for: fileName, transfer: transfer)
    }

    private func startCompletionTimeout() {
        // Legacy method - redirect to new implementation
        guard let fileName = currentTransferFileName else { return }
        startCompletionTimeout(for: fileName)
    }

    private func handleTransferCompletion(fileName: String, success: Bool) {
        // Stop monitoring for this specific file
        stopProgressMonitoring(for: fileName)
        
        // Remove from active transfers
        activeTransfers.removeValue(forKey: fileName)

        DispatchQueue.main.async {
            self.transferringFileNames.remove(fileName)
            
            // Legacy cleanup
            if self.currentTransferFileName == fileName {
                self.currentFileTransfer = nil
                self.currentTransferFileName = nil
            }
            
            // Update progress based on remaining transfers
            if self.activeTransfers.isEmpty {
                self.syncProgress = success ? 1.0 : 0
            }
        }

        if success {
            print("✅ [HIGH-SPEED] File transfer completed: \(fileName)")
            removeFromPendingSync(fileName: fileName)
            
            // Start next pending transfer if any (parallel mode)
            if !pendingSyncFiles.isEmpty && activeTransfers.count < maxConcurrentTransfers {
                resumePendingSyncs()
            } else if pendingSyncFiles.isEmpty && activeTransfers.isEmpty {
                stopBackgroundSyncSession()
            }
        } else {
            print("❌ [HIGH-SPEED] File transfer failed: \(fileName)")
            // Keep in pending for retry
        }

        onSyncComplete?(fileName, success)
    }

    private func stopProgressMonitoring() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    func isTransferring(fileName: String) -> Bool {
        return transferringFileNames.contains(fileName)
    }

    func getCurrentProgress() -> Double {
        return syncProgress
    }
}

// MARK: - WCSessionDelegate
extension WatchSessionManager: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error = error {
            print("❌ [WatchSession] Activation failed: \(error)")
            print("❌ [WatchSession] Error domain: \((error as NSError).domain)")
            print("❌ [WatchSession] Error code: \((error as NSError).code)")
            print("❌ [WatchSession] Error description: \(error.localizedDescription)")
            
            // Try to re-activate after a delay
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                print("⌚️ [WatchSession] Attempting to re-activate after error...")
                self?.session?.activate()
            }
        } else {
            print("✅ [WatchSession] Activated successfully!")
            print("⌚️ ========== Watch Session Status ==========")
            print("⌚️ Activation state: \(activationState.rawValue) (0=notActivated, 1=inactive, 2=activated)")
            print("⌚️ iPhone reachable: \(session.isReachable)")
            #if os(watchOS)
            print("⌚️ Companion app installed: \(session.isCompanionAppInstalled)")
            #endif
            print("⌚️ ============================================")
            DispatchQueue.main.async {
                self.isPhoneReachable = session.isReachable
            }
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isPhoneReachable = session.isReachable
            print("📱 ========== Reachability Changed ==========")
            print("📱 Phone reachable: \(session.isReachable)")
            print("📱 ============================================")
        }
    }
    
    // Handle userInfo from iPhone (for sync confirmations and file requests when Watch was not reachable)
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        print("📱 Received userInfo: \(userInfo)")
        if let action = userInfo["action"] as? String {
            switch action {
            case "syncComplete":
                if let fileName = userInfo["fileName"] as? String,
                   let success = userInfo["success"] as? Bool {
                    print("📱 Received syncComplete (userInfo): \(fileName), success: \(success)")
                    handleTransferCompletion(fileName: fileName, success: success)
                }
            case "wakeUp":
                // iPhone is requesting us to wake up and respond
                print("📱 Received wakeUp request from iPhone")
                if let requestFileList = userInfo["requestFileList"] as? Bool, requestFileList {
                    // iPhone wants our file list - respond by pushing all unsynced files
                    print("📱 iPhone requested file list via userInfo - initiating auto-push of all files")
                    DispatchQueue.main.async {
                        self.pushAllUnsyncedFiles()
                    }
                }
            case "requestFile":
                // iPhone is requesting a specific file
                if let fileName = userInfo["fileName"] as? String {
                    print("📱 Received requestFile (userInfo): \(fileName)")
                    DispatchQueue.main.async {
                        self.handleRequestFileFromUserInfo(fileName: fileName)
                    }
                }
            default:
                break
            }
        }
    }
    
    // MARK: - Auto-Push Files (High-Speed Mode)
    
    /// Push all unsynced files to iPhone (called when iPhone requests file list but Watch wasn't directly reachable)
    private func pushAllUnsyncedFiles() {
        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            print("❌ Cannot access documents directory")
            return
        }
        
        let recFilesPath = documentsPath.appendingPathComponent("rec_files", isDirectory: true)
        
        do {
            if !fileManager.fileExists(atPath: recFilesPath.path) {
                try fileManager.createDirectory(at: recFilesPath, withIntermediateDirectories: true)
            }
            
            let files = try fileManager.contentsOfDirectory(
                at: recFilesPath,
                includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            )
            
            // Filter WAV files only, exclude temp files
            let wavFiles = files.filter {
                let ext = $0.pathExtension.lowercased()
                let fileName = $0.lastPathComponent
                return ext == "wav" && !fileName.hasPrefix("_")
            }
            
            if wavFiles.isEmpty {
                print("📱 No WAV files to push")
                return
            }
            
            print("📱 Auto-pushing \(wavFiles.count) files to iPhone")
            
            // Use batch transfer for efficiency
            let filesToTransfer = wavFiles.map { ($0, $0.lastPathComponent) }
            transferRecordingsBatch(files: filesToTransfer)
            
        } catch {
            print("❌ Failed to list files for auto-push: \(error)")
        }
    }
    
    /// Handle file request received via userInfo (when Watch wasn't directly reachable)
    private func handleRequestFileFromUserInfo(fileName: String) {
        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            print("❌ Cannot access documents directory")
            return
        }
        
        let fileURL = documentsPath.appendingPathComponent("rec_files", isDirectory: true).appendingPathComponent(fileName)
        
        guard fileManager.fileExists(atPath: fileURL.path) else {
            print("❌ File not found: \(fileName)")
            return
        }
        
        print("📤 Transferring requested file: \(fileName)")
        transferRecording(fileURL: fileURL, fileName: fileName)
    }

    // Called when file transfer completes
    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let fileName = fileTransfer.file.metadata?["fileName"] as? String ?? fileTransfer.file.fileURL.lastPathComponent

        print("📥 didFinish callback received for: \(fileName)")

        if let error = error {
            handleTransferCompletion(fileName: fileName, success: false)
            print("❌ Transfer error: \(error.localizedDescription)")
        } else {
            handleTransferCompletion(fileName: fileName, success: true)
        }
    }

    // Handle messages from iPhone
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let action = message["action"] as? String {
            switch action {
            case "syncComplete":
                if let fileName = message["fileName"] as? String,
                   let success = message["success"] as? Bool {
                    print("📱 Received syncComplete message: \(fileName), success: \(success)")
                    handleTransferCompletion(fileName: fileName, success: success)
                }
            default:
                break
            }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        // Handle recording commands from iPhone
        if let command = message["command"] as? String {
            switch command {
            case "startRecording":
                print("📱 iPhone requested: startRecording")
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .startRecordingFromIntent, object: nil)
                }
                replyHandler(["success": true])
                return
            case "stopRecording":
                print("📱 iPhone requested: stopRecording")
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: Notification.Name("stopRecordingFromIntent"), object: nil)
                }
                replyHandler(["success": true])
                return
            default:
                break
            }
        }

        // Handle other actions
        if let action = message["action"] as? String {
            switch action {
            case "requestFileList":
                // iPhone requests list of recording files
                handleRequestFileList(replyHandler: replyHandler)
            case "requestFile":
                // iPhone requests a specific file
                if let fileName = message["fileName"] as? String {
                    handleRequestFile(fileName: fileName, replyHandler: replyHandler)
                } else {
                    replyHandler(["error": "Missing fileName"])
                }
            default:
                replyHandler(["status": "received"])
            }
        } else {
            replyHandler(["status": "received"])
        }
    }

    // MARK: - iPhone-Initiated Sync Handlers (被动响应)

    /// Handle file list request from iPhone
    private func handleRequestFileList(replyHandler: @escaping ([String: Any]) -> Void) {
        print("📱 iPhone requested file list")

        // Get recording files from rec_files directory
        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            print("❌ Cannot access documents directory")
            replyHandler(["error": "Cannot access documents directory"])
            return
        }

        let recFilesPath = documentsPath.appendingPathComponent("rec_files", isDirectory: true)
        print("📁 ========== Watch File List Debug ==========")
        print("📁 rec_files path: \(recFilesPath.path)")
        print("📁 Directory exists: \(fileManager.fileExists(atPath: recFilesPath.path))")

        do {
            // Create directory if not exists
            if !fileManager.fileExists(atPath: recFilesPath.path) {
                try fileManager.createDirectory(at: recFilesPath, withIntermediateDirectories: true)
                print("📁 Created rec_files directory")
            }

            let files = try fileManager.contentsOfDirectory(
                at: recFilesPath,
                includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            )

            print("📁 Total files in directory: \(files.count)")
            for file in files {
                let ext = file.pathExtension.lowercased()
                let fileName = file.lastPathComponent
                let attributes = try? fileManager.attributesOfItem(atPath: file.path)
                let fileSize = attributes?[.size] as? Int64 ?? 0
                print("📁   - \(fileName) (ext: \(ext), size: \(fileSize) bytes)")
            }

            // Filter wav files only, exclude temp files (starting with "_")
            var fileList: [[String: Any]] = []
            for fileURL in files {
                let ext = fileURL.pathExtension.lowercased()
                let fileName = fileURL.lastPathComponent
                // Skip temp files (starting with "_") - these are incomplete recordings
                if ext == "wav" && !fileName.hasPrefix("_") {
                    let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
                    let fileSize = attributes[.size] as? Int64 ?? 0
                    let creationDate = attributes[.creationDate] as? Date ?? Date()

                    fileList.append([
                        "fileName": fileName,
                        "fileSize": fileSize,
                        "createdAt": creationDate.timeIntervalSince1970
                    ])
                    print("✅ Added WAV file: \(fileName), size: \(fileSize)")
                } else if fileName.hasPrefix("_") {
                    print("⏭️ Skipped temp file: \(fileName)")
                }
            }

            print("📋 Returning \(fileList.count) wav files to iPhone")
            print("📁 ============================================")
            replyHandler(["fileList": fileList])

        } catch {
            print("❌ Failed to get file list: \(error)")
            replyHandler(["error": error.localizedDescription])
        }
    }

    /// Handle file request from iPhone
    private func handleRequestFile(fileName: String, replyHandler: @escaping ([String: Any]) -> Void) {
        print("📱 ========== File Transfer Request ==========")
        print("📱 iPhone requested file: \(fileName)")

        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            print("❌ Cannot access documents directory")
            replyHandler(["error": "Cannot access documents directory"])
            return
        }

        let fileURL = documentsPath.appendingPathComponent("rec_files", isDirectory: true).appendingPathComponent(fileName)
        print("📁 File path: \(fileURL.path)")
        print("📁 File exists: \(fileManager.fileExists(atPath: fileURL.path))")

        guard fileManager.fileExists(atPath: fileURL.path) else {
            print("❌ File not found: \(fileName)")
            print("📱 ============================================")
            replyHandler(["error": "File not found"])
            return
        }
        
        // Get file size before transfer
        if let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path),
           let size = attrs[.size] as? Int64 {
            print("📁 File size: \(size) bytes")
        }

        // Transfer file to iPhone
        print("📤 Starting file transfer...")
        print("📱 ============================================")
        transferRecording(fileURL: fileURL, fileName: fileName)
        replyHandler(["status": "transferring"])
    }
}

// MARK: - WKExtendedRuntimeSessionDelegate
extension WatchSessionManager: WKExtendedRuntimeSessionDelegate {
    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        DispatchQueue.main.async {
            self.isBackgroundSyncActive = true
        }
        print("✅ [WatchSession] Background sync session started")
    }
    
    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        print("⚠️ [WatchSession] Background sync session will expire soon")
        // Try to restart session if there are pending syncs
        if !pendingSyncFiles.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.startBackgroundSyncSession()
            }
        }
    }
    
    func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession,
                                 didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                 error: Error?) {
        DispatchQueue.main.async {
            self.isBackgroundSyncActive = false
        }
        
        let reasonString: String
        switch reason {
        case .none: reasonString = "none"
        case .sessionInProgress: reasonString = "sessionInProgress"
        case .expired: reasonString = "expired"
        case .error: reasonString = "error"
        case .resignedFrontmost: reasonString = "resignedFrontmost"
        case .suppressedBySystem: reasonString = "suppressedBySystem"
        @unknown default: reasonString = "unknown(\(reason.rawValue))"
        }
        
        print("🔴 [WatchSession] Background sync session ended - reason: \(reasonString), error: \(error?.localizedDescription ?? "none")")
        
        // Try to restart if there are pending syncs and session expired normally
        if !pendingSyncFiles.isEmpty && (reason == .expired || reason == .none) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self = self else { return }
                if !self.pendingSyncFiles.isEmpty {
                    print("🔄 [WatchSession] Restarting background sync session for pending files")
                    self.startBackgroundSyncSession()
                }
            }
        }
    }
}
