import EventKit
import SwiftUI

/// The day's calendar events under the daily title, as Kore's daily shows
/// them: a row of pills, time and title. A tap adds the meeting to the
/// daily note (Kore's "Add to daily note") and opens the meeting's note.
@MainActor
@Observable
final class DayCalendar {
    enum Access { case unknown, granted, denied }
    private(set) var access: Access
    private(set) var events: [EKEvent] = []
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var defaults: NSObjectProtocol?
    /// Whether the last reload showed events: a change in the setting reloads.
    @ObservationIgnored private var shown = CalendarPrefs.enabled

    init() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: access = .granted
        case .notDetermined: access = .unknown
        default: access = .denied
        }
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
        guard access == .granted, shown else { events = []; return }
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
        Group {
            if calendar.access == .granted, !calendar.events.isEmpty {
                VStack(spacing: Tokens.space1) {
                    ForEach(calendar.events, id: \.eventIdentifier) { event in
                        Button { add(event) } label: { row(event) }
                            .buttonStyle(RowPressStyle())
                            .disabled(pending != nil)
                            .accessibilityLabel("\(event.title ?? "Event") at \(event.startDate.formatted(date: .omitted, time: .shortened)). Add to daily note")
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
            Text((event.title ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled event" : event.title ?? "")
                .font(.inter(15, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(pending == event.eventIdentifier ? "Saving…" : event.startDate.formatted(date: .omitted, time: .shortened))
                .font(.inter(13))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textMuted))
        }
        .padding(.horizontal, Tokens.space2)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    /// A row pressed: one step up the surface ramp, rounded.
    private struct RowPressStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: Tokens.radiusLg).fill(Color(token: Tokens.surfaceHover).opacity(configuration.isPressed ? 1 : 0)))
        }
    }

    private func add(_ event: EKEvent) {
        let vault = store.vault
        let title = event.title ?? "Meeting"
        let people = (event.attendees ?? []).filter { !$0.isCurrentUser }.compactMap(\.name)
        let time = event.startDate.formatted(.dateTime.hour().minute()).lowercased().replacingOccurrences(of: " ", with: "")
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
