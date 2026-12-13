import EventKit
import SwiftUI

/// The day's meetings from Apple Calendar (daily-events-section.tsx): one row
/// per event in the daily rail, whose one action opens the add-meeting sheet.
/// The sheet writes the meeting into the daily note as plain Markdown, under
/// `## Meetings`, and makes the notes it links (the shared Vault.addMeeting);
/// after that nothing stays tied to the calendar.
@MainActor
@Observable
final class MacDayEvents {
    private(set) var status = EKEventStore.authorizationStatus(for: .event)
    private(set) var events: [EKEvent] = []
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var day = Date()
    @ObservationIgnored private var observer: NSObjectProtocol?

    static let shared = MacDayEvents()

    private init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    func show(_ day: Date) {
        self.day = day
        reload()
    }

    func requestAccess() async {
        _ = try? await store.requestFullAccessToEvents()
        status = EKEventStore.authorizationStatus(for: .event)
        reload()
    }

    private func reload() {
        guard status == .fullAccess else { events = []; return }
        let start = Calendar.current.startOfDay(for: day)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return }
        events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { !$0.isAllDay && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
    }
}

struct DayEventsSection: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var pending: EKEvent?
    private let calendar = MacDayEvents.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if calendar.status == .notDetermined {
                // The one way in on a Mac that has never been asked.
                RailSection(title: "Events") {
                    Button { Task { await calendar.requestAccess() } } label: {
                        HStack(spacing: MacTokens.space2) {
                            KoreIcon(name: "Calendar", size: 14)
                            Text("Show your calendar's meetings").font(MacTokens.font(MacTokens.textXs, .medium))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(MacTokens.textSecondary)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else if !calendar.events.isEmpty {
                RailSection(title: "Events") {
                    ForEach(calendar.events, id: \.eventIdentifier) { event in
                        EventRow(event: event) { pending = event }
                    }
                }
            }
        }
        .task(id: day) { calendar.show(day) }
        .sheet(item: Binding(get: { pending.map(PendingEvent.init) }, set: { if $0 == nil { pending = nil } })) { item in
            AddMeetingSheet(day: day, event: item.event) { note in
                pending = nil
                if let note { session.go(.note(note)) }
            }
            .environment(store)
        }
    }

    private struct PendingEvent: Identifiable {
        let event: EKEvent
        var id: String { event.eventIdentifier ?? event.title ?? "" }
    }
}

private struct EventRow: View {
    let event: EKEvent
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                Text(AddMeetingSheet.title(event) ?? "Untitled event")
                    .font(MacTokens.font(MacTokens.textXs, .medium))
                    .foregroundStyle(hovering ? MacTokens.text : MacTokens.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                Text(event.startDate.formatted(date: .omitted, time: .shortened))
                    .font(MacTokens.font(MacTokens.textXs)).monospacedDigit()
                    .foregroundStyle(MacTokens.textMuted)
                KoreIcon(name: "Plus", size: 14).foregroundStyle(MacTokens.textMuted).opacity(hovering ? 1 : 0)
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Add to daily note")
        .onHover { hovering = $0 }
    }
}

/// The add-meeting sheet (add-meeting-dialog.tsx): the meeting's name and
/// who was there, both editable, then "Add to daily note".
struct AddMeetingSheet: View {
    let day: Date
    let event: EKEvent
    let done: (String?) -> Void
    @Environment(VaultStore.self) private var store
    @State private var name: String
    @State private var people: [String]
    @State private var newPerson = ""
    @State private var saving = false
    @State private var failed = false

    init(day: Date, event: EKEvent, done: @escaping (String?) -> Void) {
        self.day = day
        self.event = event
        self.done = done
        _name = State(initialValue: Self.title(event) ?? "Meeting")
        _people = State(initialValue: (event.attendees ?? []).filter { !$0.isCurrentUser }.compactMap(\.name))
    }

    /// The event's title, nil when it is blank.
    static func title(_ event: EKEvent) -> String? {
        let title = (event.title ?? "").trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                Text("Add meeting").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                Text("\(event.startDate.formatted(date: .omitted, time: .shortened)) · goes under Meetings in the daily note, with a note for the meeting and each person.")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            field("Meeting") {
                TextField("Meeting name", text: $name).textFieldStyle(.plain)
            }
            field("Attendees") {
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    if !people.isEmpty {
                        FlowChips(items: people) { person in people.removeAll { $0 == person } }
                    }
                    TextField("Add a person", text: $newPerson).textFieldStyle(.plain)
                        .onSubmit {
                            let person = newPerson.trimmingCharacters(in: .whitespaces)
                            if !person.isEmpty, !people.contains(where: { $0.caseInsensitiveCompare(person) == .orderedSame }) { people.append(person) }
                            newPerson = ""
                        }
                }
            }
            if failed {
                Text("Couldn’t write the daily note.").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
            }
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button(saving ? "Adding…" : "Add to daily note", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            }
        }
        .padding(MacTokens.space5)
        .frame(width: 440)
        .background(MacTokens.surface)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textSecondary)
            content()
                .font(MacTokens.font(MacTokens.textSm))
                .padding(.horizontal, MacTokens.space3)
                .padding(.vertical, MacTokens.space2)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surfaceHover))
        }
    }

    private func submit() {
        saving = true
        let vault = store.vault, day = day, title = name, attendees = people
        let time = event.startDate.formatted(.dateTime.hour().minute()).lowercased().replacingOccurrences(of: " ", with: "")
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                try? vault.addMeeting(on: day, title: title, attendees: attendees, time: time)
            }.value
            saving = false
            guard let result else { failed = true; return }
            result.wrote.forEach { store.noteChangedOnDisk($0) }
            done(result.note)
        }
    }
}

/// Removable pills, wrapping onto new lines.
private struct FlowChips: View {
    let items: [String]
    let remove: (String) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(alignment: .leading, spacing: 6) { chips }
        }
    }

    @ViewBuilder private var chips: some View {
        ForEach(items, id: \.self) { item in
            HStack(spacing: 4) {
                Text(item).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text)
                Button { remove(item) } label: { KoreIcon(name: "Close", size: 12).foregroundStyle(MacTokens.textMuted) }
                    .buttonStyle(.plain)
                    .help("Remove \(item)")
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(height: 24)
            .background(Capsule().fill(MacTokens.surface))
        }
    }
}
