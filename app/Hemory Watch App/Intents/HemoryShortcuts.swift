//
//  HemoryShortcuts.swift
//  Hemory Watch App
//
//  App Shortcuts Provider - exposes intents to Shortcuts app
//  Enables Action Button → Shortcut → Hemory recording workflow
//

import AppIntents

@available(watchOS 10.0, *)
struct HemoryShortcuts: AppShortcutsProvider {

    /// Define app shortcuts that appear in the Shortcuts app
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartRecordingIntent(),
            phrases: [
                "Start recording with \(.applicationName)",
                "Record with \(.applicationName)",
                "Start \(.applicationName)",
                "Open \(.applicationName)",
                "Hi \(.applicationName)"
            ],
            shortTitle: "Start Recording",
            systemImageName: "mic.fill"
        )

        AppShortcut(
            intent: StopRecordingIntent(),
            phrases: [
                "Stop recording with \(.applicationName)",
                "Stop \(.applicationName)"
            ],
            shortTitle: "Stop Recording",
            systemImageName: "stop.fill"
        )
    }
}
