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
            if calendar.asks || !events.isEmpty {
                // What is on now moves with the clock.
                TimelineView(.everyMinute) { clock in pills(at: clock.date) }.padding(.bottom, MacTokens.space2)
            }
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
    private func pills(at now: Date) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: MacTokens.space2) {
                if calendar.asks {
                    EventPill(icon: "Calendar", time: nil, title: "Connect calendar", moment: .ahead, help: "Show your calendar's meetings here") {
                        Task { await calendar.requestAccess() }
                    }
                }
                ForEach(events, id: \.self) { event in
                    EventPill(icon: nil, time: DateDisplay.time(event.startDate), title: AddMeetingSheet.title(event) ?? "Untitled event",
                              moment: DayMoment(start: event.startDate, end: event.endDate, at: now), help: "Open the meeting note") { open(event) }
                }
            }
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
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

/// One meeting: a 28 pt capsule, the time quieter than the title; over, both
/// go quiet, and the one on now is the only accent.
private struct EventPill: View {
    let icon: String?
    let time: String?
    let title: String
    let moment: DayMoment
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textSecondary) }
                if let time {
                    Text(time).monospacedDigit()
                        .foregroundStyle(moment == .now ? MacTokens.accentSoftText : MacTokens.textSecondary)
                }
                Text(title).lineLimit(1)
                    .foregroundStyle(titleInk)
            }
            .font(MacTokens.font(MacTokens.textXs, moment == .now ? .medium : .regular))
            .padding(.horizontal, MacTokens.space3)
            .frame(height: MacTokens.rowSingle)
            .background(Capsule().fill(moment == .now ? MacTokens.accentSoft : hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .help(help)
        .onPointer { hovering = $0 }
    }

    private var titleInk: Color {
        switch moment {
        case .past: MacTokens.textSecondary
        case .now: MacTokens.accentSoftText
        case .ahead: MacTokens.text
        }
    }
}

/// The add-meeting sheet (add-meeting-dialog.tsx): the meeting's name as its
/// title, who was there, both editable, then "Add to daily note".
struct AddMeetingSheet: View {
    let day: Date
    let event: EKEvent
    let done: (String?) -> Void
    @Environment(VaultStore.self) private var store
    @State private var name: String
    @State private var people: [String]
    @State private var newPerson = ""
    /// A note for the meeting too: on for a recurring event, whose shared note
    /// is where its notes pile up (add-meeting-dialog.tsx).
    @State private var backlink: Bool
    @State private var saving = false
    @State private var failed = false
    @State private var nameHovered = false
    @FocusState private var nameFocused: Bool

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
        VStack(alignment: .leading, spacing: 0) {
            // The name reads as the title; its field shows under the pointer
            // and the caret, its words on the dialog's own edge.
            TextField("Meeting name", text: $name)
                .textFieldStyle(.plain)
                .font(MacTokens.font(MacTokens.textXl, .semibold))
                .kerning(-0.02 * MacTokens.textXl)
                .foregroundStyle(MacTokens.text)
                .focused($nameFocused)
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                    .fill(nameHovered || nameFocused ? MacTokens.surfaceHover : .clear))
                .padding(.horizontal, -MacTokens.space2)
                .onPointer { nameHovered = $0 }
            Text("\(Self.when(event.startDate, on: day)). Goes under Meetings in the daily note.")
                .font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, MacTokens.space1)
                .padding(.bottom, MacTokens.space4)
            row("User") {
                ChipFlow {
                    ForEach(people, id: \.self) { person in
                        PersonChip(name: person) { people.removeAll { $0 == person } }
                    }
                    TextField("Add a person", text: $newPerson).textFieldStyle(.plain)
                        .frame(width: 120, height: 26)
                        .onSubmit(addPerson)
                }
            }
            row("Note") {
                HStack {
                    Text("Make a note for the meeting too")
                    Spacer()
                    SettingsKnob("Make a note for the meeting too", isOn: $backlink)
                }
            }
            Text("Each person always gets a note.")
                .font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                .padding(.leading, MacTokens.sidebarIcon + Self.iconGap)
            if failed {
                Text("Couldn’t write the daily note.").font(MacTokens.control).foregroundStyle(MacTokens.destructive)
                    .padding(.top, MacTokens.space3)
            }
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: "Cancel", kind: .quiet) { done(nil) }.keyboardShortcut(.cancelAction)
                SettingsButton(title: saving ? "Adding…" : "Add to daily note", kind: .primary, action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            }
            .padding(.top, MacTokens.space5)
        }
        .dialogCard(width: 420)
        .background(MacTokens.surface)
    }

    private static let iconGap: CGFloat = 10

    /// "Today at 5:30pm", or the day by its date.
    static func when(_ start: Date, on day: Date) -> String {
        let date = Calendar.current.isDateInToday(day)
            ? "Today" : day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().locale(Locale(identifier: "en_US")))
        return "\(date) at \(DateDisplay.time(start))"
    }

    private func row<Content: View>(_ icon: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: Self.iconGap) {
            KoreIcon(name: icon).foregroundStyle(MacTokens.textSecondary)
            content().font(MacTokens.control).foregroundStyle(MacTokens.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 40)
    }

    private func addPerson() {
        let person = newPerson.trimmingCharacters(in: .whitespaces)
        if !person.isEmpty, !people.contains(where: { $0.caseInsensitiveCompare(person) == .orderedSame }) { people.append(person) }
        newPerson = ""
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

/// Someone who was there, with the cross that takes them off the list.
private struct PersonChip: View {
    let name: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            Text(name).lineLimit(1)
            Button(action: remove) { KoreIcon(name: "Close", size: 12).foregroundStyle(MacTokens.textSecondary) }
                .buttonStyle(.korePlain)
                .iconHelp("Remove \(name)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 26)
        .background(Capsule().fill(MacTokens.surfaceHover))
    }
}
