//
//  WatchSessionManager.swift
//  Hemory Watch App
//

import Foundation
import WatchConnectivity
import WatchKit
import Combine

class WatchSessionManager: NSObject, ObservableObject {
    static let shared = WatchSessionManager()
    
    private var session: WCSession?
    
    @Published var isPhoneReachable = false
    @Published var isActivated = false
    @Published var currentTransferID: UUID?
    @Published var transferProgress: Double = 0
    @Published var pendingCount: Int = 0
    
    private let syncQueue = SyncQueueManager.shared
    private let recordingManager = RecordingManager.shared
    private let storage = StorageManager.shared
    private let logger = SyncLogger.shared
    
    private var activeTransfer: WCSessionFileTransfer?
    private var activeRecordingID: UUID?
    private var progressTimer: Timer?
    private var lastLoggedProgress: Int = -1
    private var retryTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    
    var onSyncComplete: ((UUID, Bool) -> Void)?
    
    private override init() {
        super.init()
        setupSession()
        setupObservers()
        // retryTimer 现在由 setupObservers 按需启动，而不是始终运行
    }
    
    private func setupSession() {
        #if targetEnvironment(simulator)
        return
        #endif
        
        guard WCSession.isSupported() else { return }
        session = WCSession.default
        session?.delegate = self
        session?.activate()
    }
    
    private func setupObservers() {
        syncQueue.$items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] items in
                let pending = items.filter { $0.status == .queued || $0.status == .failed }.count
                self?.pendingCount = pending
                // 只在有待同步文件时启动 retryTimer，否则停止以省电
                if pending > 0 {
                    self?.scheduleRetryTimerIfNeeded()
                } else {
                    self?.stopRetryTimer()
                }
            }
            .store(in: &cancellables)
        
        $isPhoneReachable
            .removeDuplicates()
            .filter { $0 }
            .debounce(for: .seconds(0.5), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.processNextInQueue() }
            .store(in: &cancellables)
    }
    
    private func scheduleRetryTimerIfNeeded() {
        // 如果 timer 已经在运行，不要重复创建
        guard retryTimer == nil else { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.processNextInQueue()
        }
        print("⏰ [WatchSessionManager] Started retry timer (pending files exist)")
    }
    
    private func stopRetryTimer() {
        guard retryTimer != nil else { return }
        retryTimer?.invalidate()
        retryTimer = nil
        print("⏰ [WatchSessionManager] Stopped retry timer (no pending files)")
    }
    
    func ensureSessionActive() {
        #if targetEnvironment(simulator)
        return
        #endif
        guard let session = session else { setupSession(); return }
        if session.activationState != .activated { session.activate() }
    }
    
    func enqueueRecording(_ recording: Recording) {
        guard storage.recordingExists(fileName: recording.fileName) else { return }
        syncQueue.enqueue(recording: recording)
        if activeTransfer == nil { processNextInQueue() }
    }
    
    func autoSyncNewRecording(_ recording: Recording) {
        enqueueRecording(recording)
    }
    
    func retrySync(recordingID: UUID) {
        syncQueue.retryManually(recordingID: recordingID)
        processNextInQueue()
    }
    
    func isTransferring(recordingID: UUID) -> Bool {
        return activeRecordingID == recordingID
    }
    
    private func processNextInQueue() {
        guard activeTransfer == nil else { return }
        if shouldPauseSync() { return }
        guard let nextItem = syncQueue.getNextPendingItem() else { return }
        startTransfer(for: nextItem)
    }
    
    private func startTransfer(for item: SyncQueueItem) {
        guard let session = session, session.activationState == .activated else { return }
        guard session.isCompanionAppInstalled else { return }
        
        let fileURL = storage.recordingURL(for: item.fileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            syncQueue.markPermanentFailure(recordingID: item.id, reason: "File not found")
            processNextInQueue()
            return
        }
        
        guard let recording = recordingManager.get(recordingID: item.id) else {
            syncQueue.markPermanentFailure(recordingID: item.id, reason: "Recording metadata not found")
            processNextInQueue()
            return
        }
        
        syncQueue.markTransferring(recordingID: item.id)
        activeRecordingID = item.id
        
        let metadata = recording.transferMetadata()
        let transfer = session.transferFile(fileURL, metadata: metadata)
        activeTransfer = transfer
        
        startProgressMonitoring(transfer: transfer, recordingID: item.id)
        
        DispatchQueue.main.async {
            self.currentTransferID = item.id
            self.transferProgress = 0
        }
    }
    
    private func startProgressMonitoring(transfer: WCSessionFileTransfer, recordingID: UUID) {
        stopProgressMonitoring()
        lastLoggedProgress = -1
        
        // 每 1 秒检查一次进度（之前是 0.5 秒），减少 CPU 唤醒
        progressTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let progress = transfer.progress.fractionCompleted
            let progressPercent = Int(progress * 100)
            
            DispatchQueue.main.async { self.transferProgress = progress }
            
            // 每 20% 记录一次日志
            if progressPercent % 20 == 0 && progressPercent != self.lastLoggedProgress {
                self.lastLoggedProgress = progressPercent
                if progressPercent >= 100 {
                    self.syncQueue.markWaitingAck(recordingID: recordingID)
                }
            }
        }
    }
    
    private func stopProgressMonitoring() {
        progressTimer?.invalidate()
        progressTimer = nil
        lastLoggedProgress = -1
    }
    
    private func handleTransferSuccess(recordingID: UUID) {
        stopProgressMonitoring()
        DispatchQueue.main.async {
            self.activeTransfer = nil
            self.activeRecordingID = nil
            self.currentTransferID = nil
            self.transferProgress = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.processNextInQueue()
        }
    }
    
    private func handleTransferFailure(recordingID: UUID, error: Error) {
        stopProgressMonitoring()
        let errorCode = (error as NSError).code
        let errorMessage = error.localizedDescription
        syncQueue.markFailed(recordingID: recordingID, errorCode: "TRANSFER_\(errorCode)", errorMessage: errorMessage)
        
        DispatchQueue.main.async {
            self.activeTransfer = nil
            self.activeRecordingID = nil
            self.currentTransferID = nil
            self.transferProgress = 0
        }
        onSyncComplete?(recordingID, false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.processNextInQueue()
        }
    }
    
    private func handleAck(_ ack: SyncAckResponse) {
        guard let recordingID = UUID(uuidString: ack.recordingID) else { return }
        
        if ack.success {
            syncQueue.confirmCompleted(recordingID: recordingID, ack: ack)
            onSyncComplete?(recordingID, true)
        } else {
            let errorMessage = ack.errorMessage ?? "iPhone reported sync failure"
            syncQueue.markFailed(recordingID: recordingID, errorCode: "ACK_FAIL", errorMessage: errorMessage)
            onSyncComplete?(recordingID, false)
        }
    }
    
    private func shouldPauseSync() -> Bool {
        let device = WKInterfaceDevice.current()
        let batteryLevel = device.batteryLevel
        let isCharging = device.batteryState == .charging || device.batteryState == .full
        return batteryLevel >= 0 && batteryLevel < 0.10 && !isCharging
    }
    
    func shouldPrioritizeSync() -> Bool {
        let device = WKInterfaceDevice.current()
        return device.batteryState == .charging || device.batteryState == .full
    }
    
    // MARK: - Log Sync to iPhone
    
    /// 发送日志内容到 iPhone（由 iPhone 上传到 iCloud）
    func sendLogsToPhone(logContent: String, date: Date, completion: ((Bool) -> Void)? = nil) {
        guard let session = session, session.activationState == .activated else {
            print("[WatchSessionManager] Session not activated, cannot send logs")
            completion?(false)
            return
        }
        
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd"
        let dateString = dateFormatter.string(from: date)
        
        let message: [String: Any] = [
            "action": "syncLogs",
            "logContent": logContent,
            "logDate": dateString,
            "timestamp": Date().timeIntervalSince1970
        ]
        
        if session.isReachable {
            session.sendMessage(message, replyHandler: { response in
                let success = response["success"] as? Bool ?? false
                print("[WatchSessionManager] Log sync response: \(success)")
                completion?(success)
            }, errorHandler: { error in
                print("[WatchSessionManager] Log sync error: \(error.localizedDescription)")
                // Fallback to transferUserInfo
                session.transferUserInfo(message)
                completion?(true) // UserInfo will be delivered eventually
            })
        } else {
            // Phone not reachable, queue for later delivery
            session.transferUserInfo(message)
            print("[WatchSessionManager] Phone not reachable, queued logs via transferUserInfo")
            completion?(true)
        }
    }
    
    /// 发送今天的日志到 iPhone
    func syncTodayLogs() {
        let logContent = LogManager.shared.getLogContent(for: Date()) ?? ""
        guard !logContent.isEmpty else {
            print("[WatchSessionManager] No logs to sync")
            return
        }
        sendLogsToPhone(logContent: logContent, date: Date())
    }
    
    private func handleRequestFileList(replyHandler: @escaping ([String: Any]) -> Void) {
        let recordings = recordingManager.recordings
        var fileList: [[String: Any]] = []
        for recording in recordings {
            fileList.append([
                "recordingID": recording.id.uuidString,
                "fileName": recording.fileName,
                "fileSize": recording.fileSize,
                "crc32": recording.crc32,
                "createdAt": recording.createdAt.timeIntervalSince1970,
                "duration": recording.duration,
                "syncStatus": recording.syncStatus.rawValue
            ])
        }
        replyHandler(["fileList": fileList])
    }
    
    private func handleRequestFile(recordingID: UUID, replyHandler: @escaping ([String: Any]) -> Void) {
        guard let recording = recordingManager.get(recordingID: recordingID) else {
            replyHandler(["error": "Recording not found"])
            return
        }
        enqueueRecording(recording)
        replyHandler(["status": "queued"])
    }
    
    private func pushAllUnsyncedFiles() {
        if shouldPauseSync() { return }
        let pendingRecordings = recordingManager.pendingRecordings()
        for recording in pendingRecordings {
            enqueueRecording(recording)
        }
    }
}

extension WatchSessionManager: WCSessionDelegate {
    
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
          if error != nil {
                self.isActivated = false
                return
            }
            self.isActivated = true
            self.isPhoneReachable = session.isReachable
        }
    }
    
    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isPhoneReachable = session.isReachable
        }
    }
    
    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let metadata = fileTransfer.file.metadata
        guard let recordingIDString = metadata?["recordingID"] as? String,
              let recordingID = UUID(uuidString: recordingIDString) else { return }
        
        if let error = error {
            handleTransferFailure(recordingID: recordingID, error: error)
        } else {
            handleTransferSuccess(recordingID: recordingID)
        }
    }
    
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleIncomingMessage(message, replyHandler: nil)
    }
    
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handleIncomingMessage(message, replyHandler: replyHandler)
    }
    
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        handleIncomingMessage(userInfo, replyHandler: nil)
    }
    
    private func handleIncomingMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?) {
        guard let action = message["action"] as? String else {
            replyHandler?(["error": "No action specified"])
            return
        }
        
        switch action {
        case "syncAuthTokens":
            if let accessToken = message["accessToken"] as? String,
               let refreshToken = message["refreshToken"] as? String {
                Task {
                    await WatchAuthManager.shared.handleTokenSync(accessToken: accessToken, refreshToken: refreshToken)
                    // 通知 UI 层 token 已同步（WatchAuthState 监听此通知）
                    await MainActor.run {
                        NotificationCenter.default.post(
                            name: .watchAuthTokensSynced,
                            object: nil,
                            userInfo: ["accessToken": accessToken, "refreshToken": refreshToken]
                        )
                    }
                    print("[WatchSessionManager] Auth tokens synced from iPhone")
                }
            }
            replyHandler?(["status": "received"])
            
        case "syncAck":
            if let ackData = message["ack"] as? [String: Any] {
                let ack = SyncAckResponse(
                    recordingID: ackData["recordingID"] as? String ?? "",
                    sha256: ackData["sha256"] as? String ?? "",
                    fileSize: ackData["fileSize"] as? Int64 ?? 0,
                    success: ackData["success"] as? Bool ?? false,
                    errorMessage: ackData["errorMessage"] as? String
                )
                handleAck(ack)
            }
            replyHandler?(["status": "received"])
            
        case "syncComplete":
            if let recordingIDString = message["recordingID"] as? String,
               let recordingID = UUID(uuidString: recordingIDString),
               let success = message["success"] as? Bool {
                let ack = SyncAckResponse(
                    recordingID: recordingIDString,
                    sha256: message["sha256"] as? String ?? "",
                    fileSize: message["fileSize"] as? Int64 ?? 0,
                    success: success,
                    errorMessage: message["errorMessage"] as? String
                )
                handleAck(ack)
            }
            replyHandler?(["status": "received"])
            
        case "requestFileList":
            handleRequestFileList(replyHandler: replyHandler ?? { _ in })
            
        case "requestFile":
            if let recordingIDString = message["recordingID"] as? String,
               let recordingID = UUID(uuidString: recordingIDString) {
                handleRequestFile(recordingID: recordingID, replyHandler: replyHandler ?? { _ in })
            } else {
                replyHandler?(["error": "Missing recordingID"])
            }
            
        case "wakeUp":
            if message["requestFileList"] as? Bool == true {
                DispatchQueue.main.async { self.pushAllUnsyncedFiles() }
            }
            replyHandler?(["status": "awake"])
            
        case "startRecording":
            NotificationCenter.default.post(name: .startRecordingFromIntent, object: nil)
            replyHandler?(["success": true])
            
        case "stopRecording":
            NotificationCenter.default.post(name: Notification.Name("stopRecordingFromIntent"), object: nil)
            replyHandler?(["success": true])
            
        default:
        replyHandler?(["status": "unknown action"])
        }
    }
}

extension Notification.Name {
    static let startRecordingFromIntent = Notification.Name("startRecordingFromIntent")
    static let watchAuthTokensSynced = Notification.Name("watchAuthTokensSynced")
}
