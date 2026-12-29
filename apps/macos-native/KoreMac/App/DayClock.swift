import AppKit

/// The day it is, for what stays open across midnight (Tauri's today-store.ts).
/// Read again when the calendar's day changes and when Kore comes back to the
/// front, so a Mac that slept through midnight never shows yesterday as today.
@MainActor
@Observable
final class DayClock {
    private(set) var today: Date
    /// Called with the day that ended, before `today` moves.
    @ObservationIgnored var onTurn: ((Date) -> Void)?
    @ObservationIgnored private var watchers: [NSObjectProtocol] = []

    init(now: Date = .now) {
        today = Calendar.current.startOfDay(for: now)
        watchers = [Notification.Name.NSCalendarDayChanged, NSApplication.didBecomeActiveNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.read() }
            }
        }
    }

    func read(now: Date = .now) {
        let day = Calendar.current.startOfDay(for: now)
        guard day != today else { return }
        onTurn?(today)
        today = day
    }
}
