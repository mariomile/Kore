import EventKit
import SwiftUI

/// Apple Calendar for the daily page: whether Kore may read it, and the
/// day's meetings. `revision` moves when the calendar changes, so each day
/// on screen fetches its own events again.
@MainActor
@Observable
final class MacDayEvents {
    private(set) var status = EKEventStore.authorizationStatus(for: .event)
    private(set) var revision = 0
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var observer: NSObjectProtocol?

    static let shared = MacDayEvents()

    private init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.revision += 1 }
        }
    }

    func requestAccess() async {
        _ = try? await store.requestFullAccessToEvents()
        status = EKEventStore.authorizationStatus(for: .event)
        revision += 1
    }

    /// `-KoreDemoEvents` (CI screenshots): three meetings each day, one on now.
    static let demo = ProcessInfo.processInfo.arguments.contains("-KoreDemoEvents")

    /// Kore may ask for the calendar: never asked, and not the demo.
    var asks: Bool { status == .notDetermined && !Self.demo }

    // MARK: Which calendars (calendar-integration-field.tsx)

    /// The calendars picked in Settings, by identifier; nil until one is
    /// first chosen, which shows them all (as Kore Native always did).
    private static let chosenKey = "kore.mac.calendarIds"
    private(set) var chosen: Set<String>? = UserDefaults.standard.stringArray(forKey: chosenKey).map(Set.init)

    /// Every event calendar the Mac knows, grouped by account, A to Z.
    var calendarsBySource: [(source: String, calendars: [EKCalendar])] {
        guard status == .fullAccess else { return [] }
        let grouped = Dictionary(grouping: store.calendars(for: .event)) { $0.source?.title ?? "Other" }
        return grouped.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { source, calendars in
            (source, calendars.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
        }
    }

    func shows(_ calendar: EKCalendar) -> Bool { chosen?.contains(calendar.calendarIdentifier) ?? true }

    /// Turns one calendar on or off; the first choice starts from all of them.
    func set(_ calendar: EKCalendar, shown: Bool) {
        var next = chosen ?? Set(store.calendars(for: .event).map(\.calendarIdentifier))
        if shown { next.insert(calendar.calendarIdentifier) } else { next.remove(calendar.calendarIdentifier) }
        chosen = next
        UserDefaults.standard.set(Array(next).sorted(), forKey: Self.chosenKey)
        revision += 1
    }

    /// The day's timed, not cancelled events, earliest first, from the
    /// calendars shown.
    func events(on day: Date) -> [EKEvent] {
        if Self.demo { return demoEvents(on: day) }
        guard status == .fullAccess else { return [] }
        let start = Calendar.current.startOfDay(for: day)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return [] }
        let calendars = chosen.map { ids in store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) } }
        // No calendar picked: no events (EventKit reads an empty list as all).
        if calendars?.isEmpty == true { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars))
            .filter { !$0.isAllDay && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
    }

    private func demoEvents(on day: Date) -> [EKEvent] {
        let start = Calendar.current.startOfDay(for: day), now = Date()
        let on = Calendar.current.isDateInToday(day) ? now.addingTimeInterval(-15 * 60) : start.addingTimeInterval(14 * 3600)
        return [(start.addingTimeInterval(9.5 * 3600), "Team standup"), (on, "Design review"), (start.addingTimeInterval(17.5 * 3600), "1:1")]
            .sorted { $0.0 < $1.0 }
            .map { begin, title in
                let event = EKEvent(eventStore: store)
                event.title = title
                event.startDate = begin
                event.endDate = begin.addingTimeInterval(45 * 60)
                return event
            }
    }
}

/// The day's meetings as pills under the date (Mario 2026-12-18, the right
/// sidebar's Events moved into the page): the time and the title, the one
/// happening now in the accent's soft tone. A click opens the meeting's note
/// when there is one, else the add-meeting sheet, which writes it under
/// `## Meetings` in the daily note (the shared Vault.addMeeting). A Mac never
/// asked for the calendar gets one quiet pill to connect it.
struct DayEventPills: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var events: [EKEvent] = []
    @State private var pending: EKEvent?
    private let calendar = MacDayEvents.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if calendar.asks || !events.isEmpty { pills.padding(.bottom, MacTokens.space3) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(day.timeIntervalSince1970)-\(calendar.revision)") { events = calendar.events(on: day) }
        .koreDialog(item: Binding(get: { pending.map(PendingEvent.init) }, set: { if $0 == nil { pending = nil } })) { item in
            AddMeetingSheet(day: day, event: item.event) { note in
                pending = nil
                if let note { session.go(.note(note)) }
            }
            .environment(store)
        }
    }

    /// One row: a busy day scrolls sideways rather than pushing the note down.
    private var pills: some View {
        ScrollView(.horizontal) {
            HStack(spacing: MacTokens.space2) {
                if calendar.asks {
                    EventPill(icon: "Calendar", time: nil, title: "Connect calendar", now: false, help: "Show your calendar's meetings here") {
                        Task { await calendar.requestAccess() }
                    }
                }
                ForEach(events, id: \.self) { event in
                    EventPill(icon: nil, time: DateDisplay.time(event.startDate), title: AddMeetingSheet.title(event) ?? "Untitled event",
                              now: Self.isNow(event), help: "Open the meeting note") { open(event) }
                }
            }
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
    }

    static func isNow(_ event: EKEvent, at now: Date = Date()) -> Bool {
        event.startDate <= now && now < event.endDate
    }

    /// The meeting's note when the vault has one by its title, else the sheet.
    private func open(_ event: EKEvent) {
        if let title = AddMeetingSheet.title(event), let note = store.vault.resolve(link: title, waiting: false) {
            session.open(.note(note))
        } else {
            pending = event
        }
    }

    private struct PendingEvent: Identifiable {
        let event: EKEvent
        var id: String { event.eventIdentifier ?? event.title ?? "" }
    }
}

/// One meeting: a 28 pt capsule, the time muted before the title.
private struct EventPill: View {
    let icon: String?
    let time: String?
    let title: String
    let now: Bool
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textMuted) }
                if let time {
                    Text(time).monospacedDigit()
                        .foregroundStyle(now ? MacTokens.accentSoftText : MacTokens.textMuted)
                }
                Text(title).lineLimit(1)
                    .foregroundStyle(now ? MacTokens.accentSoftText : MacTokens.text)
            }
            .font(MacTokens.font(MacTokens.textXs, .medium))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(now ? MacTokens.accentSoft : hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .help(help)
        .onPointer { hovering = $0 }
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
    /// Create backlinked note: on for a recurring event, whose shared note
    /// is where its notes pile up (add-meeting-dialog.tsx).
    @State private var backlink: Bool
    @State private var saving = false
    @State private var failed = false

    init(day: Date, event: EKEvent, done: @escaping (String?) -> Void) {
        self.day = day
        self.event = event
        self.done = done
        _name = State(initialValue: Self.title(event) ?? "Meeting")
        _people = State(initialValue: (event.attendees ?? []).filter { !$0.isCurrentUser }.compactMap(\.name))
        _backlink = State(initialValue: event.hasRecurrenceRules)
    }

    /// The event's title, nil when it is blank.
    static func title(_ event: EKEvent) -> String? {
        let title = (event.title ?? "").trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                Text("Add event").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                Text("\(DateDisplay.time(event.startDate)) · goes under Meetings in the daily note, with a note for each person.")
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
            HStack {
                Text("Create backlinked note").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                Spacer()
                Toggle("Create backlinked note", isOn: $backlink)
                    .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(MacTokens.accentFill)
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
        let vault = store.vault, day = day, title = name, attendees = people, backlink = backlink
        let time = event.startDate.formatted(.dateTime.hour().minute()).lowercased().replacingOccurrences(of: " ", with: "")
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                try? vault.addMeeting(on: day, title: title, attendees: attendees, time: time, backlink: backlink)
            }.value
            saving = false
            guard let result else { failed = true; return }
            // The daily is usually open behind the sheet: its editor hears
            // the write as it hears any other change on disk (the watcher
            // skips Kore's own writes).
            for path in result.wrote {
                store.noteChangedOnDisk(path)
                NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
            }
            // Without a meeting note the daily, already open, is the place.
            done(backlink ? result.note : nil)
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
                    .buttonStyle(.korePlain)
                    .iconHelp("Remove \(item)")
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(height: 24)
            .background(Capsule().fill(MacTokens.surface))
        }
    }
}
