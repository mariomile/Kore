import Foundation

/// How a reply's tool lines are shown: what it read and looked up folds into
/// one line over the answer ("Read Roadmap and Q4 Plan"), and each note it
/// changed gets a row under the answer, one Undo away (#860).
enum ActivityRuns {
    /// The tools that change a note directly (Kore's proposal cards).
    static let writes: Set<String> = ["add_to_today", "append_to_note", "edit_note", "create_note", "complete_task", "set_note_property", "set_note_type", "set_tag_icon", "set_tag_schema"]

    /// The line changed a note: a write that worked, unless it found nothing
    /// to do. A CLI's own edits name the note without what changed in it.
    static func changes(_ line: ToolActivity) -> Bool {
        writes.contains(line.tool) && !line.failed && !line.paths.isEmpty && line.changes?.isEmpty != true
    }

    /// The lines that made or changed a page: each stands on its own.
    static func pages(_ lines: [ToolActivity]) -> [ToolActivity] { lines.filter { $0.page != nil } }

    /// Everything else the reply did, failed calls included.
    static func steps(_ lines: [ToolActivity]) -> [ToolActivity] { lines.filter { !changes($0) && $0.page == nil } }

    /// A note a reply changed, with the lines that changed it, oldest first.
    struct ChangedNote: Hashable, Identifiable {
        let path: String
        var lines: [ToolActivity]
        var id: String { path }

        /// Its folders, "Active / Kore"; empty at the vault's root.
        var crumb: String { NotePlace.crumbs(path).joined(separator: " / ") }

        /// "2 changes": what still stands, or all of it once undone.
        var count: String {
            let standing = lines.filter { $0.undone != true }
            let total = (standing.isEmpty ? lines : standing).reduce(0) { $0 + ($1.changes?.count ?? 1) }
            return total == 1 ? "1 change" : "\(total) changes"
        }

        var undone: Bool { lines.allSatisfy { $0.undone == true } }

        /// The lines Undo puts back, newest first; empty for a CLI's own edits.
        var undoable: [ToolActivity] { lines.reversed().filter { $0.undone != true && $0.changes?.isEmpty == false } }
    }

    /// The notes a reply changed, in the order it met them. A line Kore can
    /// undo counts once, on its first note: one Undo puts back all it changed.
    static func changed(_ lines: [ToolActivity]) -> [ChangedNote] {
        var out: [ChangedNote] = []
        for line in lines where changes(line) {
            for path in line.changes == nil ? line.paths : Array(line.paths.prefix(1)) {
                if let i = out.firstIndex(where: { $0.path == path }) {
                    out[i].lines.append(line)
                } else {
                    out.append(ChangedNote(path: path, lines: [line]))
                }
            }
        }
        return out
    }

    /// A note's title, or its file name while the vault doesn't list it.
    @MainActor static func name(_ path: String, in store: VaultStore) -> String {
        store.note(at: path)?.displayTitle ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// The folded line's title: the notes it read by name ("Read Roadmap, Q4
    /// Plan and 2 more"), else "Worked · 3 steps".
    static func title(_ steps: [ToolActivity], name: (String) -> String) -> String {
        var seen = Set<String>()
        let read = steps.filter { $0.tool == "read_notes" && !$0.failed }.flatMap(\.paths).filter { seen.insert($0).inserted }
        switch read.count {
        case 0: return "Worked \u{00B7} \(steps.count) \(steps.count == 1 ? "step" : "steps")"
        case 1: return "Read \(name(read[0]))"
        case 2: return "Read \(name(read[0])) and \(name(read[1]))"
        default: return "Read \(name(read[0])), \(name(read[1])) and \(read.count - 2) more"
        }
    }

    /// The line over a finished answer: what it read, or how long it thought.
    /// One that failed before a word has only its error to show.
    static func finished(_ message: ChatMessage, name: (String) -> String) -> String? {
        let steps = steps(message.activity)
        guard steps.isEmpty else {
            return [title(steps, name: name), failedNote(steps.count(where: \.failed))].compactMap(\.self).joined(separator: " ")
        }
        guard message.error == nil || !message.text.isEmpty else { return nil }
        return message.thinking?.durationMs.map(ChatThinking.label)
    }

    /// After the title when some failed: "· 1 didn’t work" (never plural).
    static func failedNote(_ count: Int) -> String? {
        count > 0 ? "\u{00B7} \(count) didn\u{2019}t work" : nil
    }

    /// A failed call's quiet row: "Couldn’t search".
    static func failedLabel(_ tool: String) -> String {
        "Couldn\u{2019}t " + (phrases[tool] ?? ToolActivity.connector(tool).map { "use \($0.name)" } ?? fallback(tool))
    }

    /// Every tool Kore has words for.
    static var tools: [String] { phrases.keys.sorted() }

    private static func fallback(_ tool: String) -> String {
        let words = ToolActivity.words(tool)
        return words.isEmpty ? "tool" : words
    }

    /// Kore's phrases (chat-failed-chip.tsx), plus the iPhone's own tools.
    private static let phrases: [String: String] = [
        "search_notes": "search",
        "read_notes": "read notes",
        "read_assets": "read attachments",
        "list_recent_notes": "list recent notes",
        "list_daily_notes": "list daily notes",
        "list_collection": "list the collection",
        "note_neighborhood": "look around a note",
        "set_note_property": "set a property",
        "edit_note": "edit a note",
        "list_tags": "list the types",
        "list_tag_icons": "look up icons",
        "set_tag_icon": "set an icon",
        "set_tag_schema": "set type properties",
        "set_note_type": "set a type",
        "open_web_page": "open the page",
        "read_web_page": "read the page",
        "remember": "save a memory",
        "forget": "forget",
        "open_loop": "open a loop",
        "update_loop": "update a loop",
        "close_loop": "close a loop",
        "record_decision": "record the decision",
        "log_episode": "log the episode",
        "list_tasks": "list tasks",
        "add_to_today": "add to today",
        "append_to_note": "add to the note",
        "create_note": "create a note",
        "complete_task": "tick the task",
        "page_guide": "read how pages are made",
        "read_page": "read the page",
        PageTools.make: "make the page",
        PageTools.change: "change the page",
    ]
}
