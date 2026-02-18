//
//  WatchSessionManager.swift
//  Hemory Watch App
//
//  精简版：仅保留 WCSession 激活 + Auth Token 接收 + Intent 消息
//

import Foundation
import WatchConnectivity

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
}

// MARK: - WCSessionDelegate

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
                let userId = message["userId"] as? String
                let vaultEndpoint = message["vaultEndpoint"] as? String
                Task {
                    await WatchAuthManager.shared.handleTokenSync(
                        accessToken: accessToken,
                        refreshToken: refreshToken,
                        userId: userId,
                        vaultEndpoint: vaultEndpoint
                    )
                    await MainActor.run {
                        var userInfo: [String: Any] = [
                            "accessToken": accessToken,
                            "refreshToken": refreshToken,
                        ]
                        if let userId {
                            userInfo["userId"] = userId
                        }
                        if let vaultEndpoint, !vaultEndpoint.isEmpty {
                            userInfo["vaultEndpoint"] = vaultEndpoint
                        }
                        NotificationCenter.default.post(
                            name: .watchAuthTokensSynced,
                            object: nil,
                            userInfo: userInfo
                        )
                    }
                    print("[WatchSessionManager] Auth tokens synced from iPhone")
                }
            }
            replyHandler?(["status": "received"])
            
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
