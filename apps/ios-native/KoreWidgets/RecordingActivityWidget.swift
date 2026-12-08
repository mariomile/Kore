import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The recording Live Activity: the Lock Screen banner and the Dynamic Island
/// while a memo records, with the time counting up and a Stop button that
/// saves the memo without opening Kore.
struct RecordingActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            HStack(spacing: Tokens.space3) {
                RecordingMic()
                VStack(alignment: .leading, spacing: 0) {
                    Text("Recording").font(.inter(16, .semibold))
                    Text("Kore").font(.inter(13)).foregroundStyle(Color(token: Tokens.textSecondary))
                }
                Spacer()
                RecordingTime(startedAt: context.state.startedAt).font(.inter(20, .medium))
                StopButton()
            }
            .foregroundStyle(Color(token: Tokens.text))
            .padding(Tokens.space4)
            .activityBackgroundTint(Color(token: Tokens.surface))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { RecordingMic().padding(.leading, Tokens.space2) }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 0) {
                        Text("Recording").font(.inter(15, .semibold))
                        RecordingTime(startedAt: context.state.startedAt).font(.inter(20, .medium))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) { StopButton() }
            } compactLeading: {
                RecordingMic()
            } compactTrailing: {
                RecordingTime(startedAt: context.state.startedAt).font(.inter(13, .medium)).frame(width: 44)
            } minimal: {
                RecordingMic()
            }
        }
    }
}

/// The red microphone: a recording is on.
private struct RecordingMic: View {
    var body: some View {
        KoreIcon(name: "Microphone", size: 22).foregroundStyle(Color(token: Tokens.destructive))
    }
}

/// The time so far. The system counts it, so the activity needs no updates.
private struct RecordingTime: View {
    let startedAt: Date

    var body: some View {
        Text(timerInterval: startedAt...Date.distantFuture, countsDown: false)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
    }
}

/// A round Stop button: runs `StopRecordingIntent` in the app's process.
private struct StopButton: View {
    var body: some View {
        Button(intent: StopRecordingIntent()) {
            KoreIcon(name: "Stop", size: 22)
                .foregroundStyle(Color(token: Tokens.textOnAccent))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color(token: Tokens.accentFill)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stop recording")
    }
}
