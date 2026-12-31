import Foundation

/// Where the window is: Tauri's routes (apps/desktop/src/routing/route.ts),
/// the subset this build draws.
enum MacRoute: Hashable, Codable {
    case today
    case day(Date)
    case allNotes
    case tasks
    case graph
    /// A part of the whole vault's map: a group, two of them, the notes with no links.
    case graphPart(GraphPart)
    /// One note's neighbourhood on the map (••• > Local graph).
    case localGraph(String)
    /// The notes closest in meaning to one note (••• > Similar notes, ⌥⌘S).
    case similar(String)
    case chat
    case note(String)
    case folder(String)
    case type(String)
    case tag(String)
    case canvases
    case livePages
    case canvas(String)
    case memory
    case insights
    /// What you and your agents changed, from the vault's Git history.
    case activity
    /// Notes deleted anywhere that Kore Cloud still keeps.
    case trash
    /// An Obsidian base (`.base`) and the view a link named.
    case base(String, String?)
    /// A PDF, web page or picture in the vault, read as a page.
    case file(String)
    /// A file opened from Finder that is not in the vault: its path on disk.
    case outside(String)
    /// A read-only file from a coding agent's folder: its root id, its path.
    case library(String, String)
    /// Kore's built-in browser, one session for the whole app.
    case browser
    /// What a new split pane shows until something is picked (Tauri's PaneLauncher).
    case launcher

    /// The signpost a visit to this page is measured under (ActionSignpost).
    var signpost: String {
        switch self {
        case .today, .day: "open.daily"
        case .allNotes: "open.allNotes"
        case .tasks: "open.tasks"
        case .graph, .graphPart: "open.graph"
        case .localGraph: "open.localGraph"
        case .similar: "open.similar"
        case .chat: "open.chat"
        case .note: "open.note"
        case .folder: "open.folder"
        case .type: "open.type"
        case .tag: "open.tag"
        case .canvases: "open.canvases"
        case .livePages: "open.livePages"
        case .canvas: "open.canvas"
        case .memory: "open.memory"
        case .insights: "open.insights"
        case .activity: "open.activity"
        case .trash: "open.trash"
        case .base: "open.base"
        case .file, .outside: "open.file"
        case .library: "open.library"
        case .browser: "open.browser"
        case .launcher: "open.launcher"
        }
    }

    /// Today is a day like any other once it is not today any more.
    var isDaily: Bool {
        switch self {
        case .today, .day: true
        default: false
        }
    }

    /// A file that is not in the vault: its page has the pane's title line.
    var isOutside: Bool {
        if case .outside = self { return true }
        return false
    }

    /// The daily page of `day`: today's own while it is today.
    static func on(_ day: Date) -> MacRoute { Calendar.current.isDateInToday(day) ? .today : .day(day) }

    /// The page as one tab holds it: today's day is `.today` however it was opened.
    var settled: MacRoute {
        if case .day(let day) = self { return .on(day) }
        return self
    }
}
