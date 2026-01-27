//
//  ExtendedRuntimeManager.swift
//  Hemory Watch App
//
//  Manages WKExtendedRuntimeSession for background audio recording
//  Apple Doc: https://developer.apple.com/documentation/watchkit/wkextendedruntimesession
//

import Foundation
import WatchKit

/// Manages extended runtime session for background recording on watchOS
class ExtendedRuntimeManager: NSObject, ObservableObject {
    static let shared = ExtendedRuntimeManager()
    
    @Published private(set) var isSessionActive = false
    @Published private(set) var sessionState: WKExtendedRuntimeSessionState = .notStarted
    
    private var session: WKExtendedRuntimeSession?
    
    /// Callback when session is about to expire (gives ~30 seconds warning)
    var onSessionWillExpire: (() -> Void)?
    
    /// Callback when session ends (interrupted or expired)
    var onSessionDidEnd: ((Error?) -> Void)?
    
    private override init() {
        super.init()
        print("🕐 ExtendedRuntimeManager initialized")
    }
    
    // MARK: - Session Management
    
    /// Start extended runtime session for background recording
    /// Call this when recording starts
    func startSession() {
        // If session is running, don't start a new one
        if sessionState == .running {
            print("ℹ️ [EXT_SESSION] Session already running")
            return
        }
        
        // Clean up any existing session
        if session != nil {
            session?.invalidate()
            session = nil
        }
        
        // Create new session
        session = WKExtendedRuntimeSession()
        session?.delegate = self
        session?.start()
        
        print("🚀 [EXT_SESSION] Starting extended runtime session for background recording")
    }
    
    /// Stop extended runtime session
    /// Call this when recording stops
    func stopSession() {
        guard let currentSession = session else {
            print("ℹ️ [EXT_SESSION] No session to stop")
            isSessionActive = false
            sessionState = .notStarted
            return
        }
        
        // Only invalidate if session is actually running
        let currentState = currentSession.state
        if currentState == .running || currentState == .scheduled {
            currentSession.invalidate()
            print("🛑 [EXT_SESSION] Session invalidated (was \(currentState.rawValue))")
        } else {
            print("ℹ️ [EXT_SESSION] Session not running (state: \(currentState.rawValue)), skipping invalidate")
        }
        
        self.session = nil
        isSessionActive = false
        sessionState = .notStarted
    }
    
    /// Check if session is running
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
            print("✅ [EXT_SESSION] Session started - background recording enabled")
        }
    }
    
    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        // Called ~30 seconds before session expires
        // This is the time to save recording and notify user
        print("⚠️ [EXT_SESSION] Session will expire soon (~30s remaining)")
        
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
            
            print("🔴 [EXT_SESSION] Session ended - reason: \(reasonString), error: \(error?.localizedDescription ?? "none")")
            
            // Notify callback
            self.onSessionDidEnd?(error)
        }
    }
}
