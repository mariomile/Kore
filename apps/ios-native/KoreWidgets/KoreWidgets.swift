import AppIntents
import SwiftUI
import WidgetKit

@main
struct KoreWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        RecordAudioWidget()
        RecordingActivityWidget()
        AgentActivityWidget()
        // A control's template needs the Siri intents service, which the
        // simulator's test runs often can't reach: WidgetKit then stops the
        // extension with a fatal error ("Can't create CHSIntentReference"),
        // even for the system's `OpenURLIntent`. The controls ship on devices.
        #if !targetEnvironment(simulator)
        AddToTodayControl()
        NewNoteControl()
        #endif
    }
}

// MARK: Today

/// Today's open tasks, from today's daily note, ticked right on the Home
/// Screen or the Lock Screen.
struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TodayWidgetKind.name, provider: TodayProvider()) { entry in
            TodayView(entry: entry)
                .containerBackground(Color(token: Tokens.surface), for: .widget)
                .widgetURL(URL(string: "korenative://today"))
        }
        .configurationDisplayName("Today")
        .description("Today's daily note: open tasks and the latest lines. Tap a task to mark it done.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular])
    }
}

struct TodayEntry: TimelineEntry {
    let date: Date
    let tasks: [TaskItem]
    /// Today's latest lines, without the tasks; possibly empty.
    var preview = ""
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(date: .now, tasks: [])
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(entry())
    }

    /// Redrawn when the app leaves a new digest, after every tick, and at
    /// midnight, when "today" is another file.
    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400))
        completion(Timeline(entries: [entry()], policy: .after(midnight)))
    }

    private func entry() -> TodayEntry {
        let today = TodayDigestStore.shared?.read()
        return TodayEntry(date: .now, tasks: today?.tasks ?? [], preview: today?.preview ?? "")
    }
}

struct TodayView: View {
    let entry: TodayEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        default: home
        }
    }

    /// How many tasks fit: three in a small or medium widget, eight in a large one.
    private var limit: Int { family == .systemLarge ? 8 : 3 }

    /// How many lines of today's note show under the tasks.
    private var previewLines: Int {
        if family == .systemLarge { return 8 }
        return entry.tasks.isEmpty ? 4 : 2
    }

    // Home Screen: the day, the tasks, a + to capture.
    private var home: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.date, format: .dateTime.weekday(.wide))
                        .font(.inter(12, .semibold))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                    Text(entry.date, format: .dateTime.day().month(.abbreviated))
                        .font(.inter(17, .bold))
                        .foregroundStyle(Color(token: Tokens.accent))
                }
                Spacer(minLength: 0)
                Link(destination: URL(string: "korenative://capture")!) {
                    KoreIcon(name: "Plus", size: 16)
                        .foregroundStyle(Color(token: Tokens.textOnAccent))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color(token: Tokens.accentFill)))
                }
                .accessibilityLabel("Add to Today")
            }
            if entry.tasks.isEmpty, entry.preview.isEmpty {
                Text("Nothing yet today. Tap to write.")
                    .font(.inter(13, .medium))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
            } else {
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    ForEach(entry.tasks.prefix(limit)) { task in
                        TaskButton(task: task)
                    }
                }
                if entry.tasks.count > limit {
                    Text("+\(entry.tasks.count - limit) more")
                        .font(.inter(12, .medium))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
                // The latest lines: a small widget keeps its room for tasks.
                if !entry.preview.isEmpty, family != .systemSmall || entry.tasks.isEmpty {
                    Text(entry.preview)
                        .font(.inter(13))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .lineLimit(previewLines)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // Lock Screen, next to the clock: the first two tasks.
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            Text("Today")
                .font(.system(size: 13, weight: .semibold))
                .widgetAccentable()
            if entry.tasks.isEmpty {
                Text("Nothing left")
                    .font(.system(size: 13))
            } else {
                ForEach(entry.tasks.prefix(2)) { task in
                    Button(intent: TickTaskIntent(task)) {
                        Label { Text(task.shownText).lineLimit(1) } icon: { KoreIcon(name: "Circle", size: 12) }
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Lock Screen, round: how many are left.
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Text("\(entry.tasks.count)")
                    .font(.system(size: 20, weight: .bold))
                    .widgetAccentable()
                Text("left")
                    .font(.system(size: 10, weight: .medium))
            }
        }
        .accessibilityLabel("\(entry.tasks.count) tasks left today")
    }
}

/// Ticks a task from the widget, which cannot reach the vault: the app ticks
/// it in its note, at once when it runs, else when it next opens.
struct TickTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let isDiscoverable = false

    @Parameter(title: "Task")
    var id: String

    init() {}
    init(_ task: TaskItem) { id = task.id }

    func perform() async throws -> some IntentResult {
        try TodayDigestStore.shared?.tick(id)
        VaultChangeSignal.ping()
        return .result()
    }
}

/// One task: the circle and its words.
struct TaskButton: View {
    let task: TaskItem

    var body: some View {
        Button(intent: TickTaskIntent(task)) {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: "Circle", size: 16)
                    .foregroundStyle(Color(token: Tokens.textMuted))
                Text(task.shownText)
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: Controls

/// Control Center, the Lock Screen or the Action button: straight to a new
/// task for today. Controls draw only SF Symbols, so these use the system's.
///
/// The buttons open a `korenative://` link through the system's
/// `OpenURLIntent` rather than one of our own intents: WidgetKit builds a
/// control's template by asking the system for the intent's metadata, and
/// in a build without a code signature (the simulator's test builds) the
/// system has no metadata for our app intents, which WidgetKit answers with
/// a fatal error ("Can't create CHSIntentReference"). The system intent is
/// always known.
struct AddToTodayControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: TodayWidgetKind.addToToday) {
            ControlWidgetButton(action: OpenURLIntent(WidgetLink.capture)) {
                Label("Add to Today", systemImage: "checklist")
            }
        }
        .displayName("Add to Today")
        .description("Opens Kore ready to add a task to today.")
    }
}

struct NewNoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: TodayWidgetKind.newNote) {
            ControlWidgetButton(action: OpenURLIntent(WidgetLink.newNote)) {
                Label("New Note", systemImage: "square.and.pencil")
            }
        }
        .displayName("New Note")
        .description("Opens Kore on a new note.")
    }
}

private enum WidgetLink {
    static let capture = URL(string: "korenative://capture")!
    static let newNote = URL(string: "korenative://new")!
}
