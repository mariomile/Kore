import Foundation

/// What the speed log can name, and the whole list of it. The log takes this
/// enum and numbers, never a string, so a title, a path or a search word has
/// no way in.
enum SpeedAction: String, Codable, CaseIterable, Sendable {
    /// Process start to the first frame.
    case launch
    /// The app's own part of it: `main()` to the first frame.
    case launchOwn
    /// Process start to the note list on screen.
    case launchList
    /// A note opened, by the size of its text.
    case noteSmall, noteMedium, noteLarge
    /// A note opened whose text was not read again: its page was still there.
    case note
    case pageDaily, pageAllNotes, pageTasks, pageGraph, pageType, pageFolder, pageSettings, pageOther
    case tab, split, month, sidebar
    /// A note's properties or backlinks, opened or closed.
    case fold
    case search, save, keystroke, scroll
    /// Moving with no action of its own: a hover, a press.
    case input
    /// The main thread away from its run loop for more than 50 ms.
    case stall
    /// Apple's own daily reports (MetricKit): time to first draw, hangs,
    /// milliseconds of hitch per second of scrolling, crashes.
    case systemLaunch, systemHang, systemScrollHitch, systemCrash

    /// The action a `Perf` timer measures; nil for the bench's own timers.
    /// `bytes` is the size of the note's text, where one opened.
    init?(timer: String, bytes: Int?) {
        switch timer {
        case "launch_first_frame": self = .launch
        case "launch_to_list": self = .launchList
        case "note_open_frame", "action.open.note": self = bytes.map(Self.note(bytes:)) ?? .note
        case "tab_switch", "action.tabSwitch", "action.tabNew", "action.tabReopen": self = .tab
        case "search_results", "search": self = .search
        case "save": self = .save
        case "keystroke": self = .keystroke
        case "scroll", "action.scroll": self = .scroll
        case "action.open.daily": self = .pageDaily
        case "action.open.allNotes": self = .pageAllNotes
        case "action.open.tasks": self = .pageTasks
        case "action.open.graph", "action.open.localGraph": self = .pageGraph
        case "action.open.type", "action.open.tag", "action.open.base": self = .pageType
        case "action.open.folder": self = .pageFolder
        case "action.settingsOpen", "action.settingsClose", "action.lookChange": self = .pageSettings
        case "action.paneSplit": self = .split
        case "action.monthOpen", "action.monthClose": self = .month
        case "action.sidebarOpen", "action.sidebarClose": self = .sidebar
        case "action.pageFold": self = .fold
        default:
            guard timer.hasPrefix("action.open.") else { return nil }
            self = .pageOther
        }
    }

    /// Under 20 KB, 20 to 100 KB, over 100 KB.
    static func note(bytes: Int) -> SpeedAction {
        bytes < 20_000 ? .noteSmall : bytes <= 100_000 ? .noteMedium : .noteLarge
    }
}
