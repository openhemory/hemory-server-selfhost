//
//  StartRecordingIntent.swift
//  Hemory Watch App
//
//  App Intent for starting recording via Shortcuts/Action Button
//  Enables "hi, mory" quick start from Apple Watch Ultra Action Button
//

import AppIntents

/// Notification name for triggering recording from Intent
extension Notification.Name {
    static let startRecordingFromIntent = Notification.Name("startRecordingFromIntent")
}

/// App Intent that starts recording when triggered from Shortcuts or Action Button
@available(watchOS 10.0, *)
struct StartRecordingIntent: AppIntent {

    static var title: LocalizedStringResource = "Start Recording"

    static var description = IntentDescription(
        "Start a new voice recording in Hemory",
        categoryName: "Recording"
    )

    /// Open the app when this intent runs
    static var openAppWhenRun: Bool = true

    /// Allow running on locked device (for quick access)
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    /// Perform the intent - triggers recording start
    @MainActor
    func perform() async throws -> some IntentResult {
        // Post notification to trigger recording in the app
        NotificationCenter.default.post(name: .startRecordingFromIntent, object: nil)

        print("🎙️ StartRecordingIntent triggered")

        return .result()
    }
}

/// Stop recording intent (optional, for completeness)
@available(watchOS 10.0, *)
struct StopRecordingIntent: AppIntent {

    static var title: LocalizedStringResource = "Stop Recording"

    static var description = IntentDescription(
        "Stop the current recording in Hemory",
        categoryName: "Recording"
    )

    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(
            name: Notification.Name("stopRecordingFromIntent"),
            object: nil
        )

        print("🛑 StopRecordingIntent triggered")

        return .result()
    }
}
