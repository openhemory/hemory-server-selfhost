//
//  WatchSessionManager.swift
//  Hemory Watch App
//
//  Watch-side WatchConnectivity manager for file transfer to iPhone
//

import Foundation
import WatchConnectivity
import Combine

class WatchSessionManager: NSObject, ObservableObject {
    static let shared = WatchSessionManager()

    private var session: WCSession?
    @Published var isPhoneReachable = false
    @Published var transferringFileNames: Set<String> = []
    @Published var syncProgress: Double = 0

    // Current file transfer
    private var currentFileTransfer: WCSessionFileTransfer?
    private var progressTimer: Timer?
    private var lastLoggedProgress: Int = -1  // Track last logged progress to avoid spam
    private var completionTimeoutTimer: Timer?  // Timeout for waiting didFinish callback
    private var currentTransferFileName: String?  // Track current transferring file name

    // Callback for sync completion
    var onSyncComplete: ((String, Bool) -> Void)?

    private override init() {
        super.init()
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
    
    /// Re-activate session if needed (call when app becomes active)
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
    }

    /// Transfer a recording file to iPhone
    func transferRecording(fileURL: URL, fileName: String) {
        guard let session = session else {
            print("❌ WCSession not available")
            onSyncComplete?(fileName, false)
            return
        }

        guard session.activationState == .activated else {
            print("❌ WCSession not activated")
            onSyncComplete?(fileName, false)
            return
        }
        
        // Check if companion app is installed
        print("📱 [SYNC] isCompanionAppInstalled: \(session.isCompanionAppInstalled)")
        print("📱 [SYNC] isReachable: \(session.isReachable)")
        
        guard session.isCompanionAppInstalled else {
            print("❌ Companion app not installed")
            onSyncComplete?(fileName, false)
            return
        }

        // Check if file exists
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            print("❌ File not found: \(fileURL.path)")
            onSyncComplete?(fileName, false)
            return
        }

        // Get file size for logging
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
        print("📤 Starting transfer: \(fileName), size: \(fileSize) bytes")

        // Mark as transferring
        DispatchQueue.main.async {
            self.transferringFileNames.insert(fileName)
            self.syncProgress = 0
        }

        // Store current file name for timeout handling
        currentTransferFileName = fileName

        // Transfer file with metadata
        let metadata: [String: Any] = [
            "fileName": fileName,
            "fileSize": fileSize,
            "timestamp": Date().timeIntervalSince1970
        ]

        currentFileTransfer = session.transferFile(fileURL, metadata: metadata)

        // Start progress monitoring
        startProgressMonitoring()
    }

    /// Start monitoring transfer progress
    private func startProgressMonitoring() {
        stopProgressMonitoring()
        lastLoggedProgress = -1

        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self else { return }

            if let transfer = self.currentFileTransfer {
                let progress = transfer.progress.fractionCompleted
                let progressPercent = Int(progress * 100)

                DispatchQueue.main.async {
                    self.syncProgress = progress
                }

                // Log progress at 20% intervals, but only once per level
                if progressPercent % 20 == 0 && progressPercent != self.lastLoggedProgress {
                    self.lastLoggedProgress = progressPercent
                    print("📊 Transfer progress: \(progressPercent)%")

                    // If we've reached 100%, start a timeout timer for completion
                    if progressPercent >= 100 {
                        print("✅ Transfer data sent, waiting for iPhone confirmation...")
                        self.startCompletionTimeout()
                    }
                }
            } else {
                // No active transfer, stop monitoring
                print("ℹ️ No active transfer, stopping progress monitor")
                self.stopProgressMonitoring()
            }
        }
    }

    /// Start completion timeout - if didFinish doesn't fire within 10 seconds, mark as failed
    private func startCompletionTimeout() {
        completionTimeoutTimer?.invalidate()
        completionTimeoutTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: false) { [weak self] _ in
            guard let self = self else { return }

            // If we still have a current transfer after timeout, mark as failed
            // Don't assume success - wait for iOS confirmation via syncComplete message
            if self.currentFileTransfer != nil {
                print("⏰ Completion timeout - transfer may have failed (no confirmation received)")
                let fileName = self.currentTransferFileName ?? "unknown"
                self.handleTransferCompletion(fileName: fileName, success: false)
            }
        }
    }

    /// Handle transfer completion (called by didFinish or timeout)
    private func handleTransferCompletion(fileName: String, success: Bool) {
        stopProgressMonitoring()
        completionTimeoutTimer?.invalidate()
        completionTimeoutTimer = nil

        DispatchQueue.main.async {
            self.transferringFileNames.remove(fileName)
            self.currentFileTransfer = nil
            self.currentTransferFileName = nil
            self.syncProgress = success ? 1.0 : 0
        }

        if success {
            print("✅ File transfer completed: \(fileName)")
        } else {
            print("❌ File transfer failed: \(fileName)")
        }

        onSyncComplete?(fileName, success)
    }

    /// Stop monitoring transfer progress
    private func stopProgressMonitoring() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    /// Check if a file is currently being transferred
    func isTransferring(fileName: String) -> Bool {
        return transferringFileNames.contains(fileName)
    }

    /// Get current sync progress (0.0 - 1.0)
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
    
    // Handle userInfo from iPhone (for sync confirmations when Watch was not reachable)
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
            default:
                break
            }
        }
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
