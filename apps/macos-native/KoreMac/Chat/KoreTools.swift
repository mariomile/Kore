import Foundation

/// Kore's own tools as a CLI calls them (`mcp__kore__read_note`), told in the
/// words the chat has for its own: the same step reads the same whoever took it.
enum KoreTools {
    /// The step of one of Kore's tools; nil for anybody else's. `find` gives
    /// the path of a note the vault holds: the AI may name it by its title.
    static func step(_ tool: String, input: [String: Any], find: (String) -> String?) -> ToolActivity? {
        guard let name = name(tool) else { return nil }
        let notes = (input["notes"] as? [String]) ?? (input["note"] as? String).map { [$0] } ?? []
        let paths = notes.compactMap(find)
        let one = notes.first.map(title)
        func words(_ key: String) -> String? { (input[key] as? String).flatMap { $0.isEmpty ? nil : "\u{201C}\($0)\u{201D}" } }
        func step(_ tool: String, _ summary: String, paths: [String] = []) -> ToolActivity {
            ToolActivity(tool: tool, summary: summary, paths: paths)
        }
        let looked = "Looked through your notes"
        return switch name {
        case "search", "grep_notes": step("search_notes", (words("query") ?? words("text")).map { "Searched for \($0)" } ?? looked)
        case "list_notes", "check_coverage", "graph_info", "graph_lint": step("search_notes", looked)
        case "read_note", "read_notes", "explain_note":
            step("read_notes", notes.count > 1 ? "Read \(notes.count) notes" : "Read \(one ?? "a note")", paths: paths)
        case "note_properties": step("read_properties", "Read the properties of \(one ?? "a note")")
        case "today": step("list_daily_notes", "Read today's note")
        case "recent_notes": step("list_recent_notes", "Looked at recent notes")
        case "backlinks", "links", "note_neighborhood", "path_between_notes":
            step("note_neighborhood", one.map { "Looked around \($0)" } ?? "Looked at linked notes")
        case "list_tags": step("list_tags", "Listed tags")
        case "collection": step("list_collection", (input["tag"] as? String).map { "Listed the \($0) collection" } ?? "Listed a collection")
        case "list_tasks": step("list_tasks", "Looked at open tasks")
        case "active_note": step("active_note", "Looked at the note you have open")
        case "open_note": step("open_note", "Opened \(one ?? "a note")", paths: paths)
        case "draw_canvas": step("draw_canvas", "Drew a canvas")
        case "vault_guide": step("vault_guide", "Read how your vault works")
        case "list_skills", "load_skill": step("load_skill", "Read a skill")
        case _ where name.hasPrefix("library_"): step("library", "Looked in your library")
        case "capture":
            if let to = input["to"] as? String { step("append_to_note", "Added to \(title(to))", paths: find(to).map { [$0] } ?? []) }
            else { step("add_to_today", "Added to today") }
        case "append_to_note": step(name, "Added to \(one ?? "a note")", paths: paths)
        case "edit_note": step(name, "Edited \(one ?? "a note")", paths: paths)
        case "create_note": step(name, "Created \(input["title"] as? String ?? "a note")")
        case "set_properties": step("set_note_property", "Set the properties of \(one ?? "a note")", paths: paths)
        case "tag_note", "untag_note": step("set_note_type", "Set the type of \(one ?? "a note")", paths: paths)
        case "complete_task": step(name, words("text").map { "Ticked \($0)" } ?? "Ticked a task")
        case "remember": step(name, "Saved a memory")
        case "forget": step(name, "Cleared a memory")
        case "open_loop": step(name, "Opened a loop")
        case "update_loop": step(name, "Updated a loop")
        case "close_loop": step(name, "Closed a loop")
        case "record_decision": step(name, "Recorded a decision")
        case "log_episode": step(name, "Logged this session")
        default: step(name, "Used Kore: \(ToolActivity.words(name))")
        }
    }

    /// The tool's own name, when its server is a Kore: this Mac's (`kore`),
    /// or Kore Cloud under the name the user gave it.
    private static func name(_ tool: String) -> String? {
        guard let server = ToolActivity.connector(tool)?.name, server.lowercased().split(separator: " ").contains("kore") else { return nil }
        return tool.components(separatedBy: "__").dropFirst(2).joined(separator: "__")
    }

    /// A note named by path or title, by its title.
    private static func title(_ note: String) -> String {
        let name = (note as NSString).lastPathComponent
        return name.hasSuffix(".md") ? String(name.dropLast(3)) : name
    }
}
