import SwiftUI
import WidgetKit

/// The "record an audio memo" widget: one tap opens Kore recording, from the
/// Home Screen or the Lock Screen. A button, not a data view, so its timeline
/// never changes.
struct RecordAudioWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TodayWidgetKind.record, provider: RecordProvider()) { _ in
            RecordAudioView()
                .widgetURL(URL(string: "korenative://record"))
                .containerBackground(Color(token: Tokens.surface), for: .widget)
        }
        .configurationDisplayName("Record audio memo")
        .description("Start recording an audio memo in Kore.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

private struct RecordEntry: TimelineEntry {
    let date: Date
}

private struct RecordProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecordEntry { RecordEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (RecordEntry) -> Void) {
        completion(RecordEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RecordEntry>) -> Void) {
        completion(Timeline(entries: [RecordEntry(date: .now)], policy: .never))
    }
}

private struct RecordAudioView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                KoreIcon(name: "Microphone", size: 26)
            }
        case .accessoryRectangular:
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: "Microphone", size: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Record").font(.inter(14, .semibold))
                    Text("Audio memo").font(.inter(12))
                }
                Spacer(minLength: 0)
            }
        default:
            VStack(spacing: Tokens.space2) {
                KoreIcon(name: "Microphone", size: 30)
                    .foregroundStyle(Color(token: Tokens.textOnAccent))
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(Color(token: Tokens.accentFill)))
                Text("Record audio")
                    .font(.inter(13, .medium))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
