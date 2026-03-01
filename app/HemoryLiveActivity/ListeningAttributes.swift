//
//  ListeningAttributes.swift
//  HemoryLiveActivity
//
//  Live Activity 数据模型（主 app 和 Widget Extension 共享）
//

import Foundation
import ActivityKit

struct ListeningAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var elapsedSeconds: Int
        var segmentIndex: Int
        var isPaused: Bool
    }
    
    var sessionId: String
    var startTime: Date
}
