import Foundation

/// How a reply's tool lines are shown, as Kore's chat does since PR 937: the
/// read-only lines in a row fold into one "Worked · N steps" line once the
/// answer is done; a line that changed a note stays out on its own (it carries
/// its Undo) and ends the run, so two runs either side of it fold apart.
enum ActivityRuns {
    enum Block: Identifiable, Equatable {
        case fold([ToolActivity])
        case change(ToolActivity)

        var id: UUID {
            switch self {
            case .fold(let lines): lines[0].id
            case .change(let line): line.id
            }
        }
    }

    /// The tools that change a note directly (Kore's proposal cards): never folded.
    static let writes: Set<String> = ["add_to_today", "append_to_note", "edit_note", "create_note", "complete_task", "set_note_property", "set_note_type", "set_tag_icon", "set_tag_schema"]

    static func blocks(_ lines: [ToolActivity]) -> [Block] {
        var out: [Block] = []
        for line in lines {
            if writes.contains(line.tool) || PageTools.writes.contains(line.tool) {
                out.append(.change(line))
            } else if case .fold(let run)? = out.last {
                out[out.count - 1] = .fold(run + [line])
            } else {
                out.append(.fold([line]))
            }
        }
        return out
    }

    /// A note a reply read or changed, shown as a card under its steps.
    struct TouchedNote: Hashable, Identifiable {
        let path: String
        var edited: Bool
        var id: String { path }

        /// The note's title, or its file name while the vault doesn't list it.
        @MainActor func title(in store: VaultStore) -> String {
            store.note(at: path)?.displayTitle ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        }

        /// Its folders, "Active / Kore"; empty at the vault's root.
        var crumb: String { NotePlace.crumbs(path).joined(separator: " / ") }
    }

    /// The notes a reply read or changed, in the order it met them, a
    /// note it changed marked so (an undone change no longer counts); at most
    /// `limit`, the changed ones first in line for a place, so a broad read
    /// never hides what the reply edited.
    static func touched(_ lines: [ToolActivity], limit: Int = 4) -> [TouchedNote] {
        var all: [TouchedNote] = []
        // Search and list hits are candidates, not notes the reply used.
        for line in lines where !line.failed && (line.tool == "read_notes" || writes.contains(line.tool)) {
            let edited = writes.contains(line.tool) && line.undone != true
            for path in line.paths {
                if let i = all.firstIndex(where: { $0.path == path }) {
                    if edited { all[i].edited = true }
                } else {
                    all.append(TouchedNote(path: path, edited: edited))
                }
            }
        }
        guard all.count > limit else { return all }
        let edited = all.filter(\.edited).prefix(limit)
        let kept = Set(edited.map(\.path) + all.filter { !$0.edited }.prefix(limit - edited.count).map(\.path))
        return all.filter { kept.contains($0.path) }
    }

    /// The folded line's title: "Worked · 3 steps".
    static func title(_ count: Int) -> String {
        "Worked \u{00B7} \(count) \(count == 1 ? "step" : "steps")"
    }

    /// After the title when some failed: "· 1 didn’t work" (never plural).
    static func failedNote(_ count: Int) -> String? {
        count > 0 ? "\u{00B7} \(count) didn\u{2019}t work" : nil
    }

    /// A failed call's quiet row: "Couldn’t search".
    static func failedLabel(_ tool: String) -> String {
        "Couldn\u{2019}t " + (phrases[tool] ?? fallback(tool))
    }

    private static func fallback(_ tool: String) -> String {
        let words = tool.replacing(#/[_-]+/#, with: " ").trimmingCharacters(in: .whitespaces)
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
