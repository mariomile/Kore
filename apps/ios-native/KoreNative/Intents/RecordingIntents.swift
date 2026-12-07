import ActivityKit
import AppIntents
import Foundation

/// What the recording Live Activity shows: a timer counting up from when the
/// memo started. The system draws the timer itself, so the activity never
/// needs an update while recording.
struct RecordingActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
    }
}

/// How an intent reaches the recorder, which only the app target has. The
/// app fills `stop` in when the recorder exists; the widget extension only
/// draws the Stop button and never runs it.
@MainActor
final class RecordingBridge {
    static let shared = RecordingBridge()
    /// Stops the recording and files it in the vault. False when none was running.
    var stop: (() -> Bool)?
}

/// Opens Kore recording a memo: the Siri phrase and the Shortcuts action
/// (the quick action and the widget reach the same flag by their own routes).
struct StartRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Audio Memo"
    static let description = IntentDescription("Opens Kore and starts recording an audio memo.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.shared.record = true
        return .result()
    }
}

/// Stops the memo and saves it in the vault. The Live Activity's Stop button
/// runs it from the Lock Screen or the Dynamic Island, Siri and Shortcuts by
/// name, all in the app's process, without bringing Kore to the front.
struct StopRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Recording"
    static let description = IntentDescription("Stops the audio memo and saves it in your vault.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let saved = RecordingBridge.shared.stop?() ?? false
        return .result(dialog: saved ? "Memo saved." : "Kore isn't recording.")
    }
}
