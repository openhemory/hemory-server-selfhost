//
//  WatchSessionManager.swift
//  Hemory Watch App
//
//  WCSession 激活 + Auth Token 接收 + Intent 消息 + 日志传输
//

import Foundation
import WatchConnectivity

// MARK: - Log Transfer Status

enum LogTransferStatus {
    case queued
    case failed(reason: String)
}

class WatchSessionManager: NSObject, ObservableObject {
    static let shared = WatchSessionManager()
    
    private var session: WCSession?
    
    @Published var isPhoneReachable = false
    @Published var isActivated = false
    
    private override init() {
        super.init()
        setupSession()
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
    
    func ensureSessionActive() {
        #if targetEnvironment(simulator)
        return
        #endif
        guard let session = session else { setupSession(); return }
        if session.activationState != .activated { session.activate() }
    }
    
    func ensureSessionActive(completion: @escaping (Bool) -> Void) {
        #if targetEnvironment(simulator)
        completion(true)
        return
        #endif
        
        guard let session = session else {
            setupSession()
            // Wait for activation after setup
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                completion(self.session?.activationState == .activated)
            }
            return
        }
        
        if session.activationState == .activated {
            completion(true)
        } else {
            // Trigger activation and wait
            session.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                completion(session.activationState == .activated)
            }
        }
    }
    
    // MARK: - Log Transfer
    
    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        return f
    }()
    
    private func getTransferStagingDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let stagingDir = appSupport.appendingPathComponent("LogTransferStaging", isDirectory: true)
        
        // 确保目录存在
        if !FileManager.default.fileExists(atPath: stagingDir.path) {
            try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        }
        
        return stagingDir
    }
    
    func transferLogFile(for date: Date) -> LogTransferStatus {
        guard let session = session, session.activationState == .activated else {
            LogManager.shared.error(.upload, "WatchSessionManager: transferLogFile failed - WCSession not activated, activationState=\(session?.activationState.rawValue ?? -1)")
            return .failed(reason: "WCSession 未激活")
        }
        
        guard let fileURL = LogManager.shared.getLogFileURL(for: date) else {
            let dateStr = dateFormatter.string(from: date)
            LogManager.shared.warning(.upload, "WatchSessionManager: transferLogFile - no log file for date: \(dateStr)")
            return .failed(reason: "该日期无日志文件")
        }
        
        let dateStr = dateFormatter.string(from: date)
        let filename = fileURL.lastPathComponent
        
        // 获取文件大小用于日志
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
        
        // 复制日志文件到持久化的 staging 目录，避免传输过程中文件被 LogManager 继续写入导致损坏
        // 使用 Application Support 而非 temporaryDirectory，防止系统清理导致传输失败
        let stagingDir = getTransferStagingDirectory()
        let stagingURL = stagingDir.appendingPathComponent("transfer_\(UUID().uuidString)_\(filename)")
        do {
            try FileManager.default.copyItem(at: fileURL, to: stagingURL)
        } catch {
            LogManager.shared.error(.upload, "WatchSessionManager: transferLogFile - failed to copy log to staging: \(error.localizedDescription)")
            return .failed(reason: "复制日志文件失败")
        }
        
        let copiedSize = (try? FileManager.default.attributesOfItem(atPath: stagingURL.path)[.size] as? Int64) ?? 0
        
        let metadata: [String: Any] = [
            "type": "watchLog",
            "date": dateStr,
            "filename": filename
        ]
        
        LogManager.shared.info(.upload, "WatchSessionManager: transferLogFile queuing \(filename) (\(fileSize) bytes, copied \(copiedSize) bytes) for date \(dateStr), isReachable=\(session.isReachable)")
        
        session.transferFile(stagingURL, metadata: metadata)
        LogManager.shared.info(.upload, "WatchSessionManager: transferLogFile queued successfully, outstanding transfers=\(session.outstandingFileTransfers.count)")
        return .queued
    }
}

// MARK: - WCSessionDelegate

extension WatchSessionManager: WCSessionDelegate {
    
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            if let error = error {
                LogManager.shared.error(.upload, "WatchSessionManager: activation failed - \(error.localizedDescription)")
                self.isActivated = false
                return
            }
            self.isActivated = true
            self.isPhoneReachable = session.isReachable
            LogManager.shared.info(.upload, "WatchSessionManager: activation completed, state=\(activationState.rawValue), reachable=\(session.isReachable)")
        }
    }
    
    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            let wasReachable = self.isPhoneReachable
            let nowReachable = session.isReachable
            self.isPhoneReachable = nowReachable
            LogManager.shared.info(.upload, "WatchSessionManager: reachability changed from \(wasReachable) to \(nowReachable)")
        }
    }
    
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        LogManager.shared.debug(.upload, "WatchSessionManager: didReceiveMessage (no reply), keys: \(message.keys.joined(separator: ", "))")
        handleIncomingMessage(message, replyHandler: nil)
    }
    
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        LogManager.shared.debug(.upload, "WatchSessionManager: didReceiveMessage (with reply), keys: \(message.keys.joined(separator: ", "))")
        handleIncomingMessage(message, replyHandler: replyHandler)
    }
    
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        LogManager.shared.debug(.upload, "WatchSessionManager: didReceiveUserInfo, keys: \(userInfo.keys.joined(separator: ", "))")
        handleIncomingMessage(userInfo, replyHandler: nil)
    }
    
    // MARK: - File Transfer Tracking
    
    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let filename = fileTransfer.file.fileURL.lastPathComponent
        if let error = error {
            LogManager.shared.error(.upload, "WatchSessionManager: file transfer FAILED for \(filename): \(error.localizedDescription)")
        } else {
            LogManager.shared.info(.upload, "WatchSessionManager: file transfer completed for \(filename)")
        }
        
        // 清理 staging 目录中的传输文件
        let stagingURL = fileTransfer.file.fileURL
        if stagingURL.path.contains("LogTransferStaging") {
            do {
                try FileManager.default.removeItem(at: stagingURL)
                LogManager.shared.debug(.upload, "WatchSessionManager: cleaned up staging file: \(filename)")
            } catch {
                LogManager.shared.warning(.upload, "WatchSessionManager: failed to clean up staging file \(filename): \(error.localizedDescription)")
            }
        }
    }
    
    private func handleIncomingMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?) {
        guard let action = message["action"] as? String else {
            LogManager.shared.warning(.upload, "WatchSessionManager: handleIncomingMessage - no action specified")
            replyHandler?(["error": "No action specified"])
            return
        }
        
        LogManager.shared.info(.upload, "WatchSessionManager: handleIncomingMessage action=\(action)")
        
        switch action {
        case "syncAuthTokens":
            let accessToken = message["accessToken"] as? String ?? ""
            let refreshToken = message["refreshToken"] as? String ?? ""
            let userId = message["userId"] as? String
            let vaultEndpoint = message["vaultEndpoint"] as? String
            let bound = message["bound"] as? Bool
            LogManager.shared.info(.upload, "WatchSessionManager: syncAuthTokens userId=\(userId?.prefix(10) ?? "nil")…, vaultEndpoint=\(vaultEndpoint ?? "nil"), bound=\(String(describing: bound)), hasAccessToken=\(!accessToken.isEmpty), hasRefreshToken=\(!refreshToken.isEmpty)")
            Task {
                await WatchAuthManager.shared.handleTokenSync(
                    accessToken: accessToken,
                    refreshToken: refreshToken,
                    userId: userId,
                    vaultEndpoint: vaultEndpoint,
                    bound: bound
                )
                await MainActor.run {
                    var userInfo: [String: Any] = [:]
                    if !accessToken.isEmpty {
                        userInfo["accessToken"] = accessToken
                    }
                    if !refreshToken.isEmpty {
                        userInfo["refreshToken"] = refreshToken
                    }
                    if let userId {
                        userInfo["userId"] = userId
                    }
                    if let vaultEndpoint, !vaultEndpoint.isEmpty {
                        userInfo["vaultEndpoint"] = vaultEndpoint
                    }
                    if let bound {
                        userInfo["bound"] = bound
                    }
                    NotificationCenter.default.post(
                        name: .watchAuthTokensSynced,
                        object: nil,
                        userInfo: userInfo
                    )
                }
                LogManager.shared.info(.upload, "WatchSessionManager: syncAuthTokens completed, notification posted")
            }
            replyHandler?(["status": "received"])
            
        case "startRecording":
            LogManager.shared.info(.upload, "WatchSessionManager: startRecording intent received")
            NotificationCenter.default.post(name: .startRecordingFromIntent, object: nil)
            replyHandler?(["success": true])
            
        case "stopRecording":
            LogManager.shared.info(.upload, "WatchSessionManager: stopRecording intent received")
            NotificationCenter.default.post(name: Notification.Name("stopRecordingFromIntent"), object: nil)
            replyHandler?(["success": true])
            
        case "syncRecordingSchedule":
            LogManager.shared.info(.upload, "WatchSessionManager: syncRecordingSchedule received")
            if let jsonString = message["recordingSchedule"] as? String,
               let data = jsonString.data(using: .utf8),
               let schedule = try? JSONDecoder().decode(RecordingSchedule.self, from: data) {
                schedule.save()
                LogManager.shared.info(.upload, "WatchSessionManager: schedule saved, enabled=\(schedule.enabled)")
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .recordingScheduleUpdated, object: nil)
                }
            } else {
                LogManager.shared.warning(.upload, "WatchSessionManager: failed to decode recording schedule")
            }
            replyHandler?(["status": "received"])
            
        case "signOut":
            LogManager.shared.info(.upload, "WatchSessionManager: signOut received from iPhone")
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .iPhoneRequestedSignOut, object: nil)
            }
            replyHandler?(["status": "received"])
            
        default:
            LogManager.shared.warning(.upload, "WatchSessionManager: unknown action: \(action)")
            replyHandler?(["status": "unknown action"])
        }
    }
}

extension Notification.Name {
    static let startRecordingFromIntent = Notification.Name("startRecordingFromIntent")
    static let watchAuthTokensSynced = Notification.Name("watchAuthTokensSynced")
    static let recordingScheduleUpdated = Notification.Name("recordingScheduleUpdated")
    static let iPhoneRequestedSignOut = Notification.Name("iPhoneRequestedSignOut")
}
