import Foundation

/// The vault tools the chat's models call: the same set as Kore's chat
/// (packages/core/src/ai/chat/tools.ts), over the same Vault code the app's
/// screens use. One implementation serves both models: Claude reaches it
/// through `run(_:input:)` with JSON, Apple's model through FoundationModels
/// tools (AppleEngine.swift) that call the typed methods.
///
/// Privacy rule: a cloud model never sees a `private: true` note. Searches
/// and lists leave those notes out, and reading or editing one is refused.
struct VaultTools: Sendable {
    let vault: Vault
    /// True only for the on-device model.
    let allowPrivate: Bool
    /// Set where the person can be shown a page: the chat.
    var pages: PageTools? = nil

    struct Output: Sendable {
        let text: String
        let activity: ToolActivity
        var wrote: [String] = []
    }

    // MARK: Definitions (Anthropic tool schemas)

    static let baseDefinitions: [[String: Any]] = [
        tool("search_notes", "Full-text search across the user's notes. Returns the best matches with their path, title and a preview. Search before answering anything about the user's own work, people or plans.",
             ["query": str("Words to look for."), "limit": int("How many notes to return (default 8, at most 20)")], required: ["query"]),
        tool("read_notes", "Read whole notes. Pass paths from search results, or note titles. Each comes with up to five notes to follow, best first, and why (the relation that ties them, a newer version, a link in the text): read the ones the task needs. note_neighborhood has the rest.",
             ["paths": ["type": "array", "items": ["type": "string"], "description": "Note paths or titles, up to 5."]], required: ["paths"]),
        tool("list_recent_notes", "The notes edited most recently, newest first.",
             ["limit": int("How many notes to return (default 10, at most 30)")], required: []),
        tool("list_daily_notes", "The user's daily notes for the last days, newest first, with their text.",
             ["days": int("How many days back, 1 to 14. Default 3.")], required: []),
        tool("list_tags", "List every tag in the vault with how many notes carry it and, for a type, the icon its definition stores (an emoji, or icon:<name> from list_tag_icons; none when unset) and how many properties it declares. Call it before changing a type\u{2019}s look or configuration, and to answer which types the user has. Private notes are not counted.", [:], required: []),
        tool("list_tasks", "Open tasks across the vault, today's daily note first: checkboxes that have a person, a date or a priority, and those written in a day. Read a note for its other checkboxes.",
             ["limit": int("How many tasks to return (default 20, at most 50)")], required: []),
        tool("add_to_today", "Add a line to the end of today's daily note, as a task when asked.",
             ["text": str("The line to add, plain text."), "task": ["type": "boolean", "description": "Add it as an open task."]], required: ["text"]),
        tool("append_to_note", "Add Markdown to the end of an existing note.",
             ["path": str("The note's path or title."), "text": str("Markdown to add.")], required: ["path", "text"]),
        tool("edit_note", "Replace one exact passage of a note with new text. Read the note first; `find` must match exactly once.",
             ["path": str("The note's path or title."), "find": str("The exact text to replace."), "replace": str("The new text.")], required: ["path", "find", "replace"]),
        tool("create_note", "Create a new note.",
             ["title": str("The note's title."), "body": str("Markdown body, without the title."), "folder": str("Folder to put it in, optional.")], required: ["title"]),
        tool("complete_task", "Tick an open task. Pass the task's words as list_tasks shows them.",
             ["text": str("The task's text."), "path": str("The note holding it, optional.")], required: ["text"]),
    ]

    static func tool(_ name: String, _ description: String, _ properties: [String: Any], required: [String]) -> [String: Any] {
        ["name": name, "description": description, "eager_input_streaming": true,
         "input_schema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false]]
    }
    static func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
    static func int(_ d: String) -> [String: Any] { ["type": "integer", "description": d] }

    // MARK: Dispatch

    /// Runs the tool a model called, tells the chat what it did, and returns
    /// what the model reads: a bad input or a failing tool goes back to it as
    /// words, so that it can put it right.
    func answer(_ name: String, input: [String: Any], _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async -> (text: String, isError: Bool) {
        out.yield(.began(name, input: input))
        defer { out.yield(.ended) }
        let work = Task.detached(priority: .userInitiated) { () -> Result<Output, Error> in
            do {
                if let pages, PageTools.names.contains(name) { return .success(try await pages.run(name, input: input)) }
                return .success(try run(name, input: input))
            } catch { return .failure(error) }
        }
        // Stop reaches it too: a page still on trial is not kept.
        let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        switch result {
        case .success(let output):
            out.report(output)
            return (output.text, false)
        case .failure(let error):
            // A page sent back for a fix is still being made.
            if !(error is PageTools.Unfit) { out.yield(.activity(ToolActivity(tool: name, summary: error.localizedDescription, failed: true))) }
            return (error.localizedDescription, true)
        }
    }

    enum ToolError: LocalizedError {
        case badInput(String), notFound(String), privateNote(String), unknown(String), noMatch(String)
        var errorDescription: String? {
            switch self {
            case .badInput(let m): "Invalid input: \(m)"
            case .notFound(let n): "No note called \"\(n)\"."
            case .privateNote(let n): "\"\(n)\" is private and stays on the device."
            case .unknown(let n): "Unknown tool \(n)."
            case .noMatch(let m): m
            }
        }
    }

    /// Runs a tool from Claude's JSON input, validating it first: a streamed
    /// input can arrive cut short, and nothing runs on a guess.
    func run(_ name: String, input: [String: Any]) throws -> Output {
        func string(_ key: String) throws -> String {
            guard let v = input[key] as? String, !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ToolError.badInput("missing \(key)") }
            return v
        }
        func number(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            // A limit past the bounds is clamped and a fraction rounded, never refused (PR 937).
            let v = (input[key] as? Int) ?? (input[key] as? Double).map { Int($0.rounded()) } ?? fallback
            return min(max(v, range.lowerBound), range.upperBound)
        }
        switch name {
        case "search_notes": return search(try string("query"), limit: number("limit", 8, 1...20))
        case "read_notes":
            guard let paths = input["paths"] as? [String], !paths.isEmpty else { throw ToolError.badInput("paths must be a list") }
            return try read(Array(paths.prefix(5)))
        case "list_recent_notes": return recent(limit: number("limit", 10, 1...30))
        case "list_daily_notes": return daily(days: number("days", 3, 1...14))
        case "list_tags": return tags()
        case "list_tasks": return tasks(limit: number("limit", 20, 1...50))
        case "add_to_today": return try addToToday(try string("text"), task: input["task"] as? Bool ?? false)
        case "append_to_note": return try append(try string("text"), to: try string("path"))
        case "edit_note":
            guard let replace = input["replace"] as? String else { throw ToolError.badInput("missing replace") }
            return try edit(try string("path"), find: try string("find"), replace: replace)
        case "create_note":
            return try create(title: try string("title"), body: input["body"] as? String ?? "", folder: input["folder"] as? String ?? "")
        case "complete_task": return try completeTask(try string("text"), in: input["path"] as? String)
        default: return try runMore(name, input: input)
        }
    }

    // MARK: Reading

    func search(_ query: String, limit: Int) -> Output {
        // Asked by its links, a private note would tell what it names.
        let filters = ParsedSearchQuery.parse(query).filters
        let isPrivate = [filters.linkedFrom, filters.linksTo].contains { $0.flatMap { vault.resolve(link: $0) }.map(hidden) == true }
        let found = isPrivate ? [] : vault.search(query, limit: limit * 2).filter(visible).prefix(limit)
        let lines = found.map { "- \($0.displayTitle) (path: \($0.path))\($0.preview.isEmpty ? "" : ": " + $0.preview)" }
        let text = lines.isEmpty ? "No notes match \"\(query)\"." : lines.joined(separator: "\n")
        return Output(text: text, activity: ToolActivity(tool: "search_notes", summary: "Searched for \u{201C}\(query)\u{201D}", paths: found.map(\.path)))
    }

    func read(_ references: [String]) throws -> Output {
        var parts: [String] = [], paths: [String] = []
        for ref in references {
            guard let path = resolve(ref) else { parts.append("## \(ref)\nNo such note."); continue }
            if hidden(path) { parts.append("## \(ref)\nThis note is private and stays on the device."); continue }
            let text = (try? vault.read(path)) ?? ""
            paths.append(path)
            let body = text.count > 24_000 ? String(text.prefix(24_000)) + "\n[…cut]" : text
            parts.append("## \(path)\n\(body)" + followList(path))
        }
        let titles = paths.map(title).joined(separator: ", ")
        return Output(text: parts.joined(separator: "\n\n"), activity: ToolActivity(tool: "read_notes", summary: paths.isEmpty ? "Looked for a note" : "Read \(titles)", paths: paths))
    }

    func recent(limit: Int) -> Output {
        let notes = vault.listNotes().filter(visible).prefix(limit)
        let text = notes.map { "- \($0.displayTitle) (path: \($0.path), edited \($0.modified.formatted(date: .abbreviated, time: .shortened)))" }.joined(separator: "\n")
        return Output(text: text.isEmpty ? "The vault is empty." : text, activity: ToolActivity(tool: "list_recent_notes", summary: "Looked at recent notes", paths: notes.map(\.path)))
    }

    func daily(days: Int) -> Output {
        let layout = DailyLayout.load(root: vault.root)
        var parts: [String] = [], paths: [String] = []
        for back in 0..<days {
            guard let day = Calendar.current.date(byAdding: .day, value: -back, to: .now) else { continue }
            let path = layout.path(for: day)
            guard !hidden(path), let text = try? vault.read(path) else { continue }
            paths.append(path)
            parts.append("## \(day.formatted(date: .complete, time: .omitted)) (path: \(path))\n\(text.prefix(8_000))")
        }
        return Output(text: parts.isEmpty ? "No daily notes in the last \(days) days." : parts.joined(separator: "\n\n"),
                      activity: ToolActivity(tool: "list_daily_notes", summary: days == 1 ? "Read today's note" : "Read the last \(days) daily notes", paths: paths))
    }

    /// The tools that answer from many notes without saying which: a page
    /// tells the model what it shows.
    static let unnamedSources = PageTools.writes.union(["list_tags"])

    func tags() -> Output {
        // A cloud model must not learn tags that live only in private notes.
        let found = vault.tags(excludingPrivate: !allowPrivate)
        let text = tagListing(found)
        return Output(text: text.isEmpty ? "No tags yet." : text, activity: ToolActivity(tool: "list_tags", summary: "Listed tags"))
    }

    func tasks(limit: Int) -> Output {
        var known: [String: Bool] = [:]
        let found = vault.todayFirstTasks(limit: limit * 2).filter { task in
            if let seen = known[task.notePath] { return !seen }
            let isHidden = hidden(task.notePath)
            known[task.notePath] = isHidden
            return !isHidden
        }.prefix(limit)
        var seen = Set<String>()
        let paths = found.map(\.notePath).filter { seen.insert($0).inserted }
        let text = found.map { "- \($0.raw.prefix(3)) \(Self.listed($0)) (in \($0.noteTitle), path: \($0.notePath))" }.joined(separator: "\n")
        return Output(text: text.isEmpty ? "No open tasks." : text, activity: ToolActivity(tool: "list_tasks", summary: "Looked at open tasks", paths: paths))
    }

    // MARK: Writing

    func addToToday(_ line: String, task: Bool) throws -> Output {
        let path = vault.todayPath()
        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = try? vault.read(path)
        try vault.append(task ? "- [ ] " + clean : clean, to: path)
        return Output(text: "Added to today's note (\(path)).", activity: ToolActivity(tool: "add_to_today", summary: task ? "Added a task to today" : "Added to today", paths: [path], changes: [change(path, before: before)]), wrote: [path])
    }

    func append(_ text: String, to ref: String) throws -> Output {
        let path = try writable(ref)
        let before = try? vault.read(path)
        try vault.append(text, to: path)
        return Output(text: "Appended to \(path).", activity: ToolActivity(tool: "append_to_note", summary: "Added to \(title(path))", paths: [path], changes: [change(path, before: before)]), wrote: [path])
    }

    func edit(_ ref: String, find: String, replace: String) throws -> Output {
        let path = try writable(ref)
        let text = try vault.read(path)
        let hits = text.components(separatedBy: find).count - 1
        guard hits == 1 else { throw ToolError.noMatch(hits == 0 ? "The text to replace isn't in \(path). Read the note again." : "The text to replace appears \(hits) times in \(path); include more of it.") }
        let next = text.replacingOccurrences(of: find, with: replace)
        _ = try vault.save(next, to: path, base: text)
        return Output(text: "Edited \(path).", activity: ToolActivity(tool: "edit_note", summary: "Edited \(title(path))", paths: [path], changes: [change(path, before: text)]), wrote: [path])
    }

    func create(title: String, body: String, folder: String) throws -> Output {
        let clean = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !clean.contains("..") else { throw ToolError.badInput("folder") }
        let path = try vault.createNote(named: title, body: body.trimmingCharacters(in: .whitespacesAndNewlines), in: clean)
        return Output(text: "Created \(path).", activity: ToolActivity(tool: "create_note", summary: "Created \(title)", paths: [path], changes: [change(path, before: nil)]), wrote: [path])
    }

    func completeTask(_ words: String, in ref: String?) throws -> Output {
        let needle = words.lowercased().trimmingCharacters(in: .whitespaces)
        let pool: [TaskItem]
        if let ref, let path = resolve(ref) { pool = vault.tasks(in: path) }
        else { pool = vault.openTasks() }
        let matches = pool.filter { $0.text.lowercased() == needle || Self.listed($0).lowercased() == needle }
        let candidates = matches.isEmpty ? pool.filter { $0.text.lowercased().contains(needle) || Self.listed($0).lowercased().contains(needle) } : matches
        guard candidates.count == 1, let task = candidates.first else {
            throw ToolError.noMatch(candidates.isEmpty ? "No open task matches \"\(words)\"." : "\(candidates.count) open tasks match \"\(words)\"; use more of its words or pass its note.")
        }
        guard !task.waitsForApproval else { throw ToolError.noMatch("\"\(task.text)\" waits for the user's ok: they approve it in Tasks.") }
        _ = try writable(task.notePath)
        let before = try? vault.read(task.notePath)
        _ = try vault.toggleTask(task, to: true)
        return Output(text: "Ticked \"\(task.shownText)\" in \(task.notePath).", activity: ToolActivity(tool: "complete_task", summary: "Ticked \u{201C}\(task.shownText)\u{201D}", paths: [task.notePath], changes: [change(task.notePath, before: before)]), wrote: [task.notePath])
    }

    // MARK: Helpers

    /// A task as `tasks` lists it: its text, a post or picture by its label.
    private static func listed(_ task: TaskItem) -> String {
        guard !task.embeds.isEmpty else { return task.shownText }
        return ([task.words] + task.embeds.map(\.label)).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The note as this tool left it, for the chat's Undo.
    func change(_ path: String, before: String?) -> NoteChange {
        NoteChange(path: path, before: before, after: (try? vault.read(path)) ?? "")
    }

    /// A path as given, the same with `.md`, or the note a `[[link]]`
    /// of that name opens. Paths never climb out of the vault.
    func resolve(_ ref: String) -> String? {
        let r = ref.trimmingCharacters(in: CharacterSet(charactersIn: " []"))
        guard !r.isEmpty, !r.contains("..") else { return nil }
        let fm = FileManager.default
        for candidate in [r, r + ".md"] where fm.fileExists(atPath: vault.url(for: candidate).path) && candidate.hasSuffix(".md") {
            return candidate
        }
        return vault.resolve(name: r) ?? vault.resolve(link: r)
    }

    func writable(_ ref: String) throws -> String {
        guard let path = resolve(ref) else { throw ToolError.notFound(ref) }
        if hidden(path) { throw ToolError.privateNote(title(path)) }
        return path
    }

    private func visible(_ note: NoteSummary) -> Bool { !hidden(note.path) }

    /// True when a cloud model must not see this note: `private: true`, the
    /// description of a private note's file, or a file that can't be read now
    /// (an iCloud placeholder), which fails closed.
    func hidden(_ path: String) -> Bool {
        guard !allowPrivate else { return false }
        guard let text = try? vault.read(path), !NoteText.isPrivate(text) else { return true }
        return VaultPath.descriptionSuffixes.contains(where: path.lowercased().hasSuffix) && privateFiles().names(path)
    }

    func title(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
