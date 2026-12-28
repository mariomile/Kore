import EventKit
import SwiftUI

/// Apple Calendar for the daily pages. `revision` moves when the calendar, or
/// the setting that shows it, changes: each page asks for its day again.
@MainActor
@Observable
final class DayCalendar {
    static let shared = DayCalendar()
    private(set) var revision = 0
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var defaults: NSObjectProtocol?
    /// The setting as last seen: only its own change moves `revision`.
    @ObservationIgnored private var shown = CalendarPrefs.enabled

    private init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.revision += 1 }
        }
        // Settings, Connected apps turns the calendar off or on.
        defaults = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, CalendarPrefs.enabled != self.shown else { return }
                self.shown = CalendarPrefs.enabled
                self.revision += 1
            }
        }
        #if DEBUG
        seedEvent()
        #endif
    }

    #if DEBUG
    /// UI tests: `-KoreSeedEvent <title>` puts a meeting on now, once: only
    /// the app may write in the simulator's calendar.
    private func seedEvent() {
        guard let title = UserDefaults.standard.string(forKey: "KoreSeedEvent"), !events(on: Date()).contains(where: { $0.title == title }) else { return }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = Date()
        event.endDate = event.startDate.addingTimeInterval(1800)
        event.calendar = store.defaultCalendarForNewEvents
        do { try store.save(event, span: .thisEvent) } catch { print("[kore-native] seed event: \(error.localizedDescription)") }
    }
    #endif

    /// Has iOS ask for the calendar, with the store that reads it (as the
    /// Mac's `MacDayEvents`). Throws when iOS could not ask.
    func requestAccess() async throws {
        defer { revision += 1 }
        _ = try await store.requestFullAccessToEvents()
    }

    /// The day's timed, not cancelled events, earliest first.
    func events(on day: Date) -> [EKEvent] {
        guard CalendarPrefs.enabled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let start = Calendar.current.startOfDay(for: day)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
    }
}

/// The day's meetings as pills under its date, in one row that scrolls
/// sideways and starts from the one on now; they scroll away with the note.
/// A tap adds the meeting to the daily note and opens its note.
struct DayEventsStrip: View {
    let day: Date
    let added: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var events: [EKEvent] = []
    @State private var pending: String?
    private let calendar = DayCalendar.shared

    var body: some View {
        // A stack, never empty as a view: on a Group whose only child is
        // still hidden (no events loaded yet) the task never ran, so none
        // were ever looked up.
        VStack(spacing: 0) {
            if !events.isEmpty {
                // What is on now moves with the clock.
                TimelineView(.everyMinute) { clock in pills(at: clock.date) }
            }
        }
        .task(id: "\(day.timeIntervalSince1970)-\(calendar.revision)") { events = calendar.events(on: day) }
    }

    private func pills(at now: Date) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: Tokens.space2) {
                    ForEach(events, id: \.self) { event in
                        Button { add(event) } label: { pill(event, Self.moment(event, at: now)) }
                            .buttonStyle(PressScaleStyle())
                            .disabled(pending != nil)
                            .accessibilityLabel("\(Self.title(event) ?? "Untitled event") at \(Self.time(event)). Add to daily note")
                            .id(event)
                    }
                }
            }
            .contentMargins(.horizontal, KoreLayout.margin, for: .scrollContent)
            // A row that fits leaves the sideways swipe to the days.
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollIndicators(.never)
            .onAppear {
                // A day under way starts from what is on, or comes next.
                if Calendar.current.isDateInToday(day), let next = events.first(where: { Self.moment($0, at: now) != .past }) {
                    reader.scrollTo(next, anchor: .leading)
                }
            }
        }
        // The pills' own 44 targets already hold part of the room.
        .padding(.top, -Tokens.space3)
        .padding(.bottom, Tokens.space4)
    }

    private func pill(_ event: EKEvent, _ moment: DayMoment) -> some View {
        HStack(spacing: 6) {
            Text(pending == event.eventIdentifier ? "Saving…" : Self.time(event))
                .monospacedDigit()
                .foregroundStyle(Color(token: moment == .now ? Tokens.accentSoftText : Tokens.textSecondary))
            Text(Self.title(event) ?? "Untitled event")
                .foregroundStyle(Color(token: moment == .now ? Tokens.accentSoftText : moment == .past ? Tokens.textSecondary : Tokens.text))
                .lineLimit(1)
        }
        .font(.kore(.control, moment == .now ? .medium : .regular))
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Capsule().fill(Color(token: moment == .now ? Tokens.accentSoft : Tokens.surfaceHover)))
        .frame(minHeight: KoreLayout.target)
        .contentShape(Capsule())
    }

    private static func moment(_ event: EKEvent, at now: Date) -> DayMoment { DayMoment(start: event.startDate, end: event.endDate, at: now) }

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
