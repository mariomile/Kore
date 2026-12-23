import SwiftUI

/// Which tab is on screen, and what each one has open. An object, not state of
/// the App: a change to that runs the App's body, and with it every page of
/// every tab, on each tab change and each note opened.
@MainActor @Observable final class OpenTabs {
    var tab = AppTab.daily
    /// Heterogeneous: Settings pushes onto Daily beside its notes.
    var daily = NavigationPath()
    /// The Notes tab: its notes, and its pages (All notes, a folder, a type).
    var all = NavigationPath()
    var tasks = NavigationPath()
    /// Bumped by New, Daily: brings the Daily tab back to today.
    private(set) var toToday = 0
    private(set) var dayJump: DayJump?

    /// Shows a tab on its first screen, or on what `path` holds.
    func open(_ item: AppTab, _ path: NavigationPath = NavigationPath()) {
        tab = item
        set(item, path)
    }

    func openToday() {
        open(.daily)
        toToday += 1
    }

    func open(day: Date) {
        open(.daily)
        dayJump = DayJump(day: day)
    }

    /// Back to a tab's first screen; false when it is there already.
    func popToRoot(_ item: AppTab) -> Bool {
        let path = switch item {
        case .daily: daily
        case .all: all
        case .tasks: tasks
        }
        guard !path.isEmpty else { return false }
        set(item, NavigationPath())
        return true
    }

    /// Another vault opened: back to Daily, nothing of the old one left open.
    func reset() {
        for item in AppTab.allCases { set(item, NavigationPath()) }
        tab = .daily
    }

    private func set(_ item: AppTab, _ path: NavigationPath) {
        switch item {
        case .daily: daily = path
        case .all: all = path
        case .tasks: tasks = path
        }
    }
}
