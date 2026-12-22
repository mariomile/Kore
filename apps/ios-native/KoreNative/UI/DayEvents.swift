import EventKit
import SwiftUI

/// The day's calendar events under the daily title, as Kore's daily shows
/// them: a row of pills, time and title. A tap adds the meeting to the
/// daily note (Kore's "Add to daily note") and opens the meeting's note.
@MainActor
@Observable
final class DayCalendar {
    enum Access { case unknown, granted, denied }
    private(set) var access = Access.unknown
    private(set) var events: [EKEvent] = []
    /// Made for the first day asked for, not with the screen: loading
    /// EventKit held up the app's first frame.
    @ObservationIgnored private var store: EKEventStore?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var defaults: NSObjectProtocol?
    /// Whether the last reload showed events: a change in the setting reloads.
    @ObservationIgnored private var shown = CalendarPrefs.enabled

    private func start() {
        started = true
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: access = .granted
        case .notDetermined: access = .unknown
        default: access = .denied
        }
        guard access == .granted else { return }
        let store = EKEventStore()
        self.store = store
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        // Settings, Connected apps turns the calendar off or on.
        defaults = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, CalendarPrefs.enabled != self.shown else { return }
                self.reload()
            }
        }
    }

    @ObservationIgnored private var day = Date()

    func show(_ day: Date) {
        self.day = day
        reload()
    }

    private func reload() {
        shown = CalendarPrefs.enabled
        if !started { start() }
        guard let store, shown else { events = []; return }
        let start = Calendar.current.startOfDay(for: day)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        events = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
    }
}

/// Tauri's meetings (mobile/mobile-day-events.tsx): under the week strip,
/// above the day's page, one row per event. A tap adds the meeting to the
/// daily note and opens its note.
struct DayEventsStrip: View {
    let day: Date
    let calendar: DayCalendar
    let added: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var pending: String?

    var body: some View {
        // A stack, never empty as a view: on a Group whose only child is
        // still hidden (no events loaded yet) the task never ran, so none
        // were ever looked up.
        VStack(spacing: 0) {
            if calendar.access == .granted, !calendar.events.isEmpty {
                VStack(spacing: Tokens.space1) {
                    ForEach(calendar.events, id: \.eventIdentifier) { event in
                        Button { add(event) } label: { row(event) }
                            .buttonStyle(RowPressStyle())
                            .disabled(pending != nil)
                            .accessibilityLabel("\(Self.title(event) ?? "Untitled event") at \(Self.time(event)). Add to daily note")
                    }
                }
                .padding(.horizontal, Tokens.space4)
                .padding(.vertical, Tokens.space2)
            }
        }
        .task(id: day) { calendar.show(day) }
    }

    private func row(_ event: EKEvent) -> some View {
        HStack(spacing: Tokens.space2) {
            KoreIcon(name: "Calendar", size: 16)
                .foregroundStyle(Color(token: Tokens.textMuted))
            Text(Self.title(event) ?? "Untitled event")
                .font(.inter(15, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(pending == event.eventIdentifier ? "Saving…" : Self.time(event))
                .font(.inter(13))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textMuted))
        }
        .padding(.horizontal, Tokens.space2)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    /// The event's title, nil when it is blank.
    private static func title(_ event: EKEvent) -> String? {
        let title = (event.title ?? "").trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    private static func time(_ event: EKEvent) -> String {
        DatePrefs.time(event.startDate)
    }

    private func add(_ event: EKEvent) {
        let vault = store.vault
        // As Tauri: a blank title is "Meeting", never an empty note name.
        let title = Self.title(event) ?? "Meeting"
        let people = (event.attendees ?? []).filter { !$0.isCurrentUser }.compactMap(\.name)
        let time = DatePrefs.time(event.startDate)
        let day = self.day
        pending = event.eventIdentifier
        Task {
            defer { pending = nil }
            let result = await Task.detached(priority: .userInitiated) {
                try? vault.addMeeting(on: day, title: title, attendees: people, time: time)
            }.value
            guard let result else { Haptics.notify(.error); return }
            result.wrote.forEach(noteChanged)
            Haptics.notify(.success)
            added(result.note)
        }
    }
}
