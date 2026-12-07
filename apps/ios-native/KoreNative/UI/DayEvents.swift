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

    func requestAccess() async {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        access = granted ? .granted : .denied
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

struct DayEventsStrip: View {
    let day: Date
    let calendar: DayCalendar
    let added: (String) -> Void
    @Environment(VaultStore.self) private var store
    @AppStorage("kore.daily.calendarPromptHidden") private var promptHidden = false
    @AppStorage(CalendarPrefs.key) private var calendarOn = true
    @State private var adding: EKEvent?

    var body: some View {
        Group {
            switch calendar.access {
            case .granted where !calendar.events.isEmpty:
                ScrollView(.horizontal) {
                    HStack(spacing: Tokens.space2) {
                        ForEach(calendar.events, id: \.eventIdentifier) { event in
                            Button { adding = event } label: { pill(event) }
                                .buttonStyle(PressScaleStyle())
                                .accessibilityLabel("\(event.title ?? "Event") at \(event.startDate.formatted(date: .omitted, time: .shortened)). Add to daily note")
                        }
                    }
                    .padding(.horizontal, Tokens.space5)
                }
                .scrollIndicators(.hidden)
            case .unknown where !promptHidden && calendarOn:
                HStack(spacing: Tokens.space2) {
                    Button {
                        Task { await calendar.requestAccess() }
                    } label: {
                        HStack(spacing: Tokens.space2) {
                            KoreIcon(name: "Calendar", size: 18)
                            Text("Show today's events").font(.inter(14, .medium))
                        }
                        .foregroundStyle(Color(token: Tokens.text))
                        .padding(.horizontal, Tokens.space4)
                        .frame(minHeight: 36)
                        .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(PressScaleStyle())
                    Button { withAnimation(.snappy) { promptHidden = true } } label: {
                        KoreIcon(name: "Close", size: 16)
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hide")
                    Spacer()
                }
                .padding(.horizontal, Tokens.space5)
            default:
                EmptyView()
            }
        }
        .task(id: day) { calendar.show(day) }
        .confirmationDialog(adding?.title ?? "Meeting", isPresented: Binding(get: { adding != nil }, set: { if !$0 { adding = nil } }), titleVisibility: .visible) {
            if let event = adding {
                Button("Add to daily note") { add(event) }
            }
        } message: {
            Text("Adds the meeting under Meetings in this day's note and opens its note.")
        }
    }

    private func pill(_ event: EKEvent) -> some View {
        HStack(spacing: Tokens.space2) {
            Circle()
                .fill(Color(cgColor: event.calendar.cgColor))
                .frame(width: 8, height: 8)
            Text(event.startDate.formatted(date: .omitted, time: .shortened))
                .font(.inter(13, .medium))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .monospacedDigit()
            Text(event.title ?? "Event")
                .font(.inter(14, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1)
        }
        .padding(.horizontal, Tokens.space3)
        .frame(minHeight: 36)
        .background(Capsule().fill(Color(token: Tokens.surface)))
        .frame(maxWidth: 260, minHeight: 44)
    }

    private func add(_ event: EKEvent) {
        let vault = store.vault
        let title = event.title ?? "Meeting"
        let people = (event.attendees ?? []).filter { !$0.isCurrentUser }.compactMap(\.name)
        let time = event.startDate.formatted(.dateTime.hour().minute()).lowercased().replacingOccurrences(of: " ", with: "")
        let day = self.day
        Task {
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
