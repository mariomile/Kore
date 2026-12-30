import Foundation
import Observation

/// One thing the AI does while a reply is on its way.
enum ChatNow: Equatable, Sendable {
    case thinking, writing
    /// The connection dropped; asking the model again.
    case reconnecting
    /// A tool at work, with the notes the call names (paths or titles).
    case using(String, notes: [String])

    /// The line's icon and words.
    func status(name: (String) -> String) -> ChatStatus {
        switch self {
        case .thinking: ChatStatus(icon: "Sparkles", words: "Thinking")
        case .writing: ChatStatus(icon: "Pencil", words: "Writing the answer")
        case .reconnecting: ChatStatus(icon: "Refresh", words: "Reconnecting")
        case .using(let tool, let notes):
            ChatStatus(icon: ToolActivity(tool: tool, summary: "").icon, logo: ToolLogo.asset(tool), words: Self.words(tool, notes, name))
        }
    }

    /// The words for outside Kore, a locked screen included: no note is named.
    var outside: String {
        guard case .using(let tool, _) = self else { return status { $0 }.words }
        return Self.words(tool, [], { $0 })
    }

    private static func words(_ tool: String, _ notes: [String], _ name: (String) -> String) -> String {
        switch tool {
        case "read_notes" where notes.count > 1: "Reading \(notes.count) notes"
        case "read_notes": "Reading \(notes.first.map(name) ?? "your notes")"
        case "edit_note", "append_to_note", "set_note_property", "set_note_type": "Updating \(notes.first.map(name) ?? "a note")"
        default: phrases[tool] ?? ToolActivity.connector(tool).map { "Using \($0.name)" } ?? "Working"
        }
    }

    private static let phrases: [String: String] = [
        "search_notes": "Searching your notes",
        "read_assets": "Looking at your attachments",
        "list_recent_notes": "Looking at your recent notes",
        "list_daily_notes": "Looking at your daily notes",
        "list_collection": "Looking through a collection",
        "note_neighborhood": "Looking at linked notes",
        "list_tags": "Looking at your types",
        "list_tag_icons": "Choosing an icon",
        "set_tag_icon": "Setting an icon",
        "set_tag_schema": "Updating a type",
        "open_web_page": "Opening a web page",
        "read_web_page": "Reading the web page",
        "remember": "Saving a memory",
        "forget": "Clearing a memory",
        "open_loop": "Opening a loop",
        "update_loop": "Updating a loop",
        "close_loop": "Closing a loop",
        "record_decision": "Recording a decision",
        "log_episode": "Logging this session",
        "list_tasks": "Looking at your tasks",
        "page_guide": "Reading how pages are made",
        "read_page": "Reading a live page",
        PageTools.make: "Making a live page",
        PageTools.change: "Changing a live page",
        "add_to_today": "Adding to today\u{2019}s note",
        "create_note": "Writing a new note",
        "complete_task": "Ticking a task",
        "task": "Asking a helper",
        "read_properties": "Reading a note\u{2019}s properties",
        "active_note": "Looking at the note you have open",
        "open_note": "Opening a note",
        "draw_canvas": "Drawing a canvas",
        "vault_guide": "Reading how your vault works",
        "load_skill": "Reading a skill",
        "library": "Looking in your library",
    ]
}

/// What the AI is doing, as the stream tells it. Most tools are over in a few
/// milliseconds, so the last one is kept for the line to say in its turn.
struct ChatProgress: Equatable, Sendable {
    private(set) var now = ChatNow.thinking
    private var lastTool = ChatNow.thinking
    /// How many tools have begun: tells the line one it hasn't said yet.
    private(set) var begun = 0
    /// Calls the line knows from `calling`, still to begin.
    private var called: [String] = []
    /// The words the chat shows while the reply is on its way: only whole
    /// ones, those the model said before going back to work.
    private(set) var whole: String

    /// The words of the try before, shown quietly until this one has its answer.
    let before: String

    init(whole: String = "", before: String = "") { (self.whole, self.before) = (whole, before) }

    /// `written` is all the reply holds when `event` comes.
    mutating func take(_ event: ChatEvent, written: String = "") {
        switch event {
        case .calling, .began, .again: whole = written
        default: break
        }
        switch event {
        case .reasoning, .ended: now = .thinking
        // An empty piece opens a block; its words are still to come.
        case .text(let words): if !words.isEmpty { now = .writing }
        case .calling(let tool):
            say(tool, notes: [])
            called.append(tool)
        case .began(let tool, let notes):
            let known = called.firstIndex(of: tool).map { called.remove(at: $0) } != nil
            // A call said while it was written is said again only by its note.
            if known, notes.isEmpty { now = .using(tool, notes: []) } else { say(tool, notes: notes) }
        case .again:
            now = .reconnecting
            // A call cut short is written anew.
            called = []
        case .activity, .wrote, .checkpoint: break
        }
    }

    private mutating func say(_ tool: String, notes: [String]) {
        now = .using(tool, notes: notes)
        lastTool = now
        begun += 1
    }

    /// What the line says next, having said the tools up to `said`.
    func next(said: Int) -> ChatNow { begun == said ? now : lastTool }
}

/// The one line over an answer: an icon while the AI works, and its words.
struct ChatStatus: Equatable, Sendable {
    let icon: String?
    /// A connector's own logo, in the icon's place.
    var logo: String? = nil
    let words: String

    /// The words in two: the first stays put while only what follows it changes,
    /// as from one note read to the next.
    var parts: (verb: String, rest: String) {
        guard let space = words.firstIndex(of: " ") else { return (words, "") }
        return (String(words[..<space]), String(words[words.index(after: space)...]))
    }

    /// How long a phrase stays before the next one takes its place.
    static let stay: TimeInterval = 1

    /// What is left of a phrase's stay.
    static func wait(since: Date, now: Date) -> TimeInterval { max(0, stay - now.timeIntervalSince(since)) }
}

extension ChatEvent {
    /// A tool call starts, with the notes its input names.
    static func began(_ tool: String, input: [String: Any]) -> ChatEvent {
        .began(tool, notes: input["paths"] as? [String] ?? (input["path"] as? String).map { [$0] } ?? [])
    }
}

/// The words for what the AI does now, each on screen long enough to be read.
@MainActor
@Observable
final class ChatPhrase {
    private(set) var shown: ChatStatus?
    @ObservationIgnored private var since = Date.distantPast
    /// The tools said so far, or skipped for a newer one.
    @ObservationIgnored private var said = 0

    /// Says a tool not yet said, then what goes on now, each in its turn.
    func follow(_ progress: ChatProgress, name: (String) -> String) async {
        while true {
            try? await Task.sleep(for: .seconds(ChatStatus.wait(since: since, now: Date())))
            guard !Task.isCancelled else { return }
            let next = progress.next(said: said).status(name: name)
            if next != shown { (shown, since) = (next, Date()) }
            guard said != progress.begun else { return }
            said = progress.begun
        }
    }
}
