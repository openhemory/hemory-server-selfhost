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
        if WCSession.isSupported() {
            session = WCSession.default
            session?.delegate = self
            session?.activate()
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

    /// Start completion timeout - if didFinish doesn't fire within 3 seconds, assume success
    private func startCompletionTimeout() {
        completionTimeoutTimer?.invalidate()
        completionTimeoutTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
            guard let self = self else { return }

            // If we still have a current transfer and it's at 100%, assume it succeeded
            if self.currentFileTransfer != nil && self.syncProgress >= 1.0 {
                print("⏰ Completion timeout - assuming transfer succeeded")
                let fileName = self.currentTransferFileName ?? "unknown"
                self.handleTransferCompletion(fileName: fileName, success: true)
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
            print("❌ Watch WCSession activation failed: \(error)")
        } else {
            print("✅ Watch WCSession activated: \(activationState.rawValue)")
            print("📱 iPhone reachable: \(session.isReachable)")
            DispatchQueue.main.async {
                self.isPhoneReachable = session.isReachable
            }
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isPhoneReachable = session.isReachable
            print("📱 Phone reachability changed: \(session.isReachable)")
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
                print("  - \(file.lastPathComponent) (ext: \(file.pathExtension.lowercased()))")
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
            replyHandler(["fileList": fileList])

        } catch {
            print("❌ Failed to get file list: \(error)")
            replyHandler(["error": error.localizedDescription])
        }
    }

    /// Handle file request from iPhone
    private func handleRequestFile(fileName: String, replyHandler: @escaping ([String: Any]) -> Void) {
        print("📱 iPhone requested file: \(fileName)")

        let fileManager = FileManager.default
        guard let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            replyHandler(["error": "Cannot access documents directory"])
            return
        }

        let fileURL = documentsPath.appendingPathComponent("rec_files", isDirectory: true).appendingPathComponent(fileName)

        guard fileManager.fileExists(atPath: fileURL.path) else {
            print("❌ File not found: \(fileName)")
            replyHandler(["error": "File not found"])
            return
        }

        // Transfer file to iPhone
        transferRecording(fileURL: fileURL, fileName: fileName)
        replyHandler(["status": "transferring"])
    }
}
