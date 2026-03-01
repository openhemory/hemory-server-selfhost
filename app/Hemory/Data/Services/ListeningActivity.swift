//
//  ListeningActivity.swift
//  Hemory
//
//  灵动岛 Live Activity — 「倾听中」状态指示
//  Aura 呼吸光圈 + Hemory Logo + 柔和时长显示
//

import ActivityKit
import SwiftUI

struct ListeningAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var elapsedSeconds: Int
        var segmentIndex: Int
        var isPaused: Bool
    }
    
    var sessionId: String
    var startTime: Date
}

// MARK: - Live Activity Manager

class ListeningActivityManager {
    static let shared = ListeningActivityManager()
    
    private var currentActivity: Activity<ListeningAttributes>?
    
    private init() {}
    
    func startActivity(sessionId: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        
        let attributes = ListeningAttributes(
            sessionId: sessionId,
            startTime: Date()
        )
        let initialState = ListeningAttributes.ContentState(
            elapsedSeconds: 0,
            segmentIndex: 0,
            isPaused: false
        )
        
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: .init(state: initialState, staleDate: nil),
                pushType: nil
            )
            currentActivity = activity
        } catch {
            print("ListeningActivity start failed: \(error)")
        }
    }
    
    func updateActivity(elapsedSeconds: Int, segmentIndex: Int, isPaused: Bool) {
        guard let activity = currentActivity else { return }
        
        let state = ListeningAttributes.ContentState(
            elapsedSeconds: elapsedSeconds,
            segmentIndex: segmentIndex,
            isPaused: isPaused
        )
        
        Task {
            await activity.update(.init(state: state, staleDate: nil))
        }
    }
    
    func endActivity() {
        guard let activity = currentActivity else { return }
        
        let finalState = ListeningAttributes.ContentState(
            elapsedSeconds: 0,
            segmentIndex: 0,
            isPaused: false
        )
        
        Task {
            await activity.end(.init(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
        }
        currentActivity = nil
    }
}
