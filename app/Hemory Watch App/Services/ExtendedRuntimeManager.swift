//
//  ExtendedRuntimeManager.swift
//  Hemory Watch App
//
//  后台录音会话管理
//  使用 Physical Therapy 类型，支持 1 小时后台执行
//  Info.plist 配置: WKBackgroundModes = [physical-therapy, audio]
//
//  Apple Doc: https://developer.apple.com/documentation/watchkit/using-extended-runtime-sessions
//

import Foundation
import WatchKit

/// 管理 WKExtendedRuntimeSession 实现后台录音
/// 会话类型由 Info.plist 中的 WKBackgroundModes 决定
class ExtendedRuntimeManager: NSObject, ObservableObject {
    static let shared = ExtendedRuntimeManager()
    
    @Published private(set) var isSessionActive = false
    @Published private(set) var sessionState: WKExtendedRuntimeSessionState = .notStarted
    
    private var session: WKExtendedRuntimeSession?
    
    /// 会话即将过期回调（提前约 30 秒）
    var onSessionWillExpire: (() -> Void)?
    
    /// 会话结束回调（中断或过期）
    var onSessionDidEnd: ((Error?) -> Void)?
    
    private override init() {
        super.init()
        LogManager.shared.info(.runtime, "ExtendedRuntimeManager: initialized")
    }
    
    // MARK: - Session Management
    
    /// 启动后台会话
    /// Physical Therapy 类型：后台运行，1 小时限制
    func startSession() {
        if sessionState == .running {
            LogManager.shared.debug(.runtime, "ExtendedRuntimeManager: startSession skipped - session already running")
            return
        }
        
        if session != nil {
            LogManager.shared.debug(.runtime, "ExtendedRuntimeManager: startSession - invalidating existing session before creating new one")
            session?.invalidate()
            session = nil
        }
        
        // 会话类型由 Info.plist WKBackgroundModes 决定
        session = WKExtendedRuntimeSession()
        session?.delegate = self
        session?.start()
        
        LogManager.shared.info(.runtime, "ExtendedRuntimeManager: startSession - starting physical-therapy session (1hr background limit)")
    }
    
    /// 停止后台会话
    func stopSession() {
        guard let currentSession = session else {
            LogManager.shared.debug(.runtime, "ExtendedRuntimeManager: stopSession - no session to stop")
            isSessionActive = false
            sessionState = .notStarted
            return
        }
        
        let currentState = currentSession.state
        LogManager.shared.info(.runtime, "ExtendedRuntimeManager: stopSession - current state=\(currentState.rawValue)")
        if currentState == .running || currentState == .scheduled {
            currentSession.invalidate()
            LogManager.shared.info(.runtime, "ExtendedRuntimeManager: stopSession - session invalidated")
        }
        
        self.session = nil
        isSessionActive = false
        sessionState = .notStarted
    }
    
    var isRunning: Bool {
        return sessionState == .running
    }
}

// MARK: - WKExtendedRuntimeSessionDelegate

extension ExtendedRuntimeManager: WKExtendedRuntimeSessionDelegate {
    
    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        DispatchQueue.main.async {
            self.isSessionActive = true
            self.sessionState = .running
            LogManager.shared.info(.runtime, "ExtendedRuntimeManager: session started - background recording enabled")
        }
    }
    
    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        // Called ~30 seconds before session expires
        // This is the time to save recording and notify user
        LogManager.shared.warning(.runtime, "ExtendedRuntimeManager: session will expire soon (~30s remaining)")
        
        DispatchQueue.main.async {
            self.onSessionWillExpire?()
        }
    }
    
    func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession,
                                 didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                 error: Error?) {
        DispatchQueue.main.async {
            self.isSessionActive = false
            self.sessionState = .invalid
            self.session = nil
            
            let reasonString: String
            switch reason {
            case .none:
                reasonString = "none"
            case .sessionInProgress:
                reasonString = "sessionInProgress"
            case .expired:
                reasonString = "expired"
            case .error:
                reasonString = "error"
            case .resignedFrontmost:
                reasonString = "resignedFrontmost"
            case .suppressedBySystem:
                reasonString = "suppressedBySystem"
            @unknown default:
                reasonString = "unknown(\(reason.rawValue))"
            }
            
            let errorDesc = error?.localizedDescription ?? "none"
            LogManager.shared.warning(.runtime, "ExtendedRuntimeManager: session ended - reason=\(reasonString), error=\(errorDesc)")
            
            // Notify callback
            self.onSessionDidEnd?(error)
        }
    }
}
