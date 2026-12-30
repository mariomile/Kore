import SwiftUI

/// Which tab is on screen, and what each one has open. An object, not state of
/// the App: a change to that runs the App's body, and with it every page of
/// every tab, on each tab change and each note opened.
@MainActor @Observable final class OpenTabs {
    var tab = AppTab.daily
    /// What each tab's pages know of being on screen, for the tab's whole life.
    let fronts = Dictionary(AppTab.allCases.map { ($0, TabFront()) }, uniquingKeysWith: { first, _ in first })
    /// The note on screen, if there is one.
    var note: String? { fronts[tab]?.note }
    /// Heterogeneous: Settings pushes onto Daily beside its notes.
    var daily = NavigationPath()
    /// The Notes tab: its notes, and its pages (All notes, a folder, a type).
    var all = NavigationPath()
    var tasks = NavigationPath()
    /// Bumped by New, Daily: brings the Daily tab back to today.
    private(set) var toToday = 0
    private(set) var dayJump: DayJump?

    /// What a tab has open. Reading one is not reading the others.
    subscript(item: AppTab) -> NavigationPath {
        get {
            switch item {
            case .daily: daily
            case .all: all
            case .tasks: tasks
            }
        }
        set {
            switch item {
            case .daily: daily = newValue
            case .all: all = newValue
            case .tasks: tasks = newValue
            }
        }
    }

    /// Shows a tab on its first screen, or on what `path` holds.
    func open(_ item: AppTab, _ path: NavigationPath = NavigationPath()) {
        tab = item
        self[item] = path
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
        guard !self[item].isEmpty else { return false }
        self[item] = NavigationPath()
        return true
    }

    /// Another vault opened: back to Daily, nothing of the old one left open.
    func reset() {
        for item in AppTab.allCases { self[item] = NavigationPath() }
        tab = .daily
    }
}
