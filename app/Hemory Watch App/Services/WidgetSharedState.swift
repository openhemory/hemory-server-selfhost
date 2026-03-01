//
//  WidgetSharedState.swift
//  Hemory Watch App
//
//  App ↔ Widget 共享录音状态（通过 App Group UserDefaults）
//

import Foundation
import WidgetKit

enum WidgetRecordingState: String {
    case ready
    case recording
    case paused
}

struct WidgetSharedState {
    private static let suiteName = "group.com.hemory.app"
    private static let stateKey = "widget_recording_state"
    private static let startTimeKey = "widget_recording_start_time"
    private static let elapsedKey = "widget_recording_elapsed"
    private static let pausedDurationKey = "widget_paused_duration"

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    static func write(state: WidgetRecordingState, startTime: Date? = nil, elapsed: Int = 0, pausedDuration: TimeInterval = 0) {
        guard let defaults = defaults else { return }
        defaults.set(state.rawValue, forKey: stateKey)
        defaults.set(startTime?.timeIntervalSince1970 ?? 0, forKey: startTimeKey)
        defaults.set(elapsed, forKey: elapsedKey)
        defaults.set(pausedDuration, forKey: pausedDurationKey)
        WidgetCenter.shared.reloadTimelines(ofKind: "HemoryWidget")
    }

    static func read() -> (state: WidgetRecordingState, startTime: Date?, elapsed: Int, pausedDuration: TimeInterval) {
        guard let defaults = defaults else {
            return (.ready, nil, 0, 0)
        }
        let rawState = defaults.string(forKey: stateKey) ?? "ready"
        let state = WidgetRecordingState(rawValue: rawState) ?? .ready
        let startInterval = defaults.double(forKey: startTimeKey)
        let startTime = startInterval > 0 ? Date(timeIntervalSince1970: startInterval) : nil
        let elapsed = defaults.integer(forKey: elapsedKey)
        let pausedDuration = defaults.double(forKey: pausedDurationKey)
        return (state, startTime, elapsed, pausedDuration)
    }
}
