import Foundation

/// A ` ```collection ` fence in a note: a live view of a type's notes with
/// its own layout, sorts, grouping, filters and hidden fields, every line
/// plain text any editor can change (core's tags/collection-embed.ts).
struct CollectionFence: Equatable, Sendable {
    enum Selection: Equatable, Sendable {
        case tag(String)
        /// `collection: <note>`: a reusable definition note's selection.
        case definition(String)
    }

    /// The layouts a fence can ask for; anything else reads as a table.
    static let layouts: [SavedView.Layout] = [.table, .board, .calendar, .timeline, .grid]

    var selection: Selection
    /// `saved:`, one of the type's saved views by its id or its name. The
    /// block then shows that view, and the lines under it only keep it
    /// readable by a Kore that doesn't know the word.
    var saved: String?
    /// `name:`, what a view of the note's own is called: the view it was
    /// taken from. Without one the block shows all the notes.
    var name: String?
    var view: SavedView.Layout = .table
    var sorts: [ViewSort] = []
    /// The table's grouping, or the board's lanes.
    var group: String?
    var match: FilterMatch = .all
    var filters: [ViewFilter] = []
    var hidden: [String] = []
    /// A timeline's fields and how far it is zoomed.
    var start: String?
    var end: String?
    var zoom: SavedView.Zoom?
    /// The lines with a word this Kore doesn't know, kept as they are typed:
    /// a newer Kore wrote them.
    var unknown: [String] = []

    /// The fence's body read line by line; nil when it names no collection
    /// (the fence then stays code). Malformed lines are skipped.
    static func parse(_ body: String) -> CollectionFence? {
        var selection: Selection?
        var fence = CollectionFence(selection: .tag(""))
        for raw in body.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            guard let colon = line.firstIndex(of: ":") else {
                let bare = line.hasPrefix("#") ? String(line.dropFirst()) : line
                if selection == nil, isTag(bare) { selection = .tag(bare) }
                continue
            }
            if line.hasPrefix("#") { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            value = value.replacingOccurrences(of: #"^['"]|['"]$"#, with: "", options: .regularExpression)
            switch key {
            case "tag":
                let tag = value.hasPrefix("#") ? String(value.dropFirst()) : value
                if isTag(tag) { selection = .tag(tag) }
            case "collection" where !value.isEmpty:
                selection = .definition(value)
            case "view":
                if let layout = SavedView.Layout(rawValue: value), layouts.contains(layout) { fence.view = layout }
            case "sort":
                if let sort = sort(value) { fence.sorts.append(sort) }
            case "match":
                fence.match = value.lowercased() == "any" ? .any : .all
            case "group":
                if isKey(value) { fence.group = value }
            case "filter":
                if let filter = filter(value) { fence.filters.append(filter) }
            case "hide":
                if isKey(value), !fence.hidden.contains(value) { fence.hidden.append(value) }
            case "saved":
                if !value.isEmpty { fence.saved = value }
            case "name":
                if !value.isEmpty { fence.name = value }
            case "start":
                if isKey(value) { fence.start = value }
            case "end":
                if isKey(value) { fence.end = value }
            case "zoom":
                fence.zoom = SavedView.Zoom(rawValue: value.lowercased())
            default:
                fence.unknown.append(line)
            }
        }
        guard let selection else { return nil }
        fence.selection = selection
        return fence
    }

    /// The body, defaults left out, as core writes it.
    var body: String {
        var lines: [String]
        switch selection {
        case .tag(let tag): lines = ["tag: \(tag)"]
        case .definition(let reference): lines = ["collection: \(reference)"]
        }
        if let saved { lines.append("saved: \(saved)") }
        if let name { lines.append("name: \(name)") }
        if view != .table { lines.append("view: \(view.rawValue)") }
        for sort in sorts { lines.append("sort: \(sort.key)\(sort.ascending ? "" : " desc")") }
        if let group { lines.append("group: \(group)") }
        if match == .any { lines.append("match: any") }
        for filter in filters {
            switch filter.op {
            case .empty: lines.append("filter: \(filter.key) is empty")
            case .notEmpty: lines.append("filter: \(filter.key) is set")
            case .is: lines.append("filter: \(filter.key) = \(filter.text)")
            case .contains: lines.append("filter: \(filter.key) ~ \(filter.text)")
            case .gt: lines.append("filter: \(filter.key) > \(filter.text)")
            case .lt: lines.append("filter: \(filter.key) < \(filter.text)")
            }
        }
        for key in hidden where Self.isKey(key) { lines.append("hide: \(key)") }
        if let start { lines.append("start: \(start)") }
        if let end { lines.append("end: \(end)") }
        if let zoom, zoom != .month { lines.append("zoom: \(zoom.rawValue)") }
        return (lines + unknown).joined(separator: "\n")
    }

    /// The whole fence, ready to put in a note.
    var block: String { "```collection\n\(body)\n```" }

    /// The fence as a saved view. Its one `group:` is the board's lanes and
    /// the table's groups alike, so another layout keeps it.
    var lens: SavedView {
        SavedView(id: "fence", name: "This view", view: view, sorts: sorts,
                  group: group, tableGroup: group,
                  match: match, start: start, end: end, zoom: zoom, filters: filters, hidden: hidden)
    }

    /// The fence after the options sheet changed its view.
    func with(_ lens: SavedView) -> CollectionFence {
        var next = self
        next.view = lens.noteLayout
        next.sorts = lens.sorts
        next.group = lens.view == .board ? lens.group : lens.tableGroup
        next.match = lens.match
        next.filters = lens.filters
        next.start = lens.start
        next.end = lens.end
        next.zoom = lens.zoom
        if let hidden = lens.hidden { next.hidden = hidden }
        return next
    }

    /// The same notes with the settings of `view`, from now on only here.
    func detached(as view: SavedView) -> CollectionFence {
        var next = with(view)
        next.saved = nil
        next.name = view.name.components(separatedBy: .newlines).joined(separator: " ")
        return next
    }

    /// The same notes through another of the type's views; all of them with nil.
    func showing(_ view: SavedView?) -> CollectionFence {
        var next = CollectionFence(selection: selection)
        next.saved = view?.id
        next.unknown = unknown
        return next
    }

    /// The choice every type has beside its views: a plain table of its notes.
    static let allNotes = "All notes"

    /// The block has a view of its own, apart from the type's.
    var isOnlyHere: Bool { saved == nil && (name != nil || !filters.isEmpty) }

    /// What a block with settings of its own is called.
    var ownName: String { name ?? (filters.isEmpty ? Self.allNotes : view.label) }

    /// The collection blocks `text` holds, top to bottom.
    static func all(in text: String) -> [CollectionFence] {
        guard text.contains("```collection") else { return [] }
        var fences: [CollectionFence] = [], open: (isCollection: Bool, body: [Substring])?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let words = line.trimmingCharacters(in: .whitespaces)
            if let block = open {
                if words.hasPrefix("```") {
                    if block.isCollection, let fence = parse(block.body.joined(separator: "\n")) { fences.append(fence) }
                    open = nil
                } else {
                    open?.body.append(line)
                }
            } else if words.hasPrefix("```") {
                open = (words == "```collection", [])
            }
        }
        return fences
    }

    /// The saved view this fence names among `views`: by its id, else by its
    /// name (as a person or an agent types it).
    func savedView(in views: [SavedView]) -> SavedView? {
        guard let saved else { return nil }
        return views.first { $0.id == saved } ?? views.first { $0.name.compare(saved, options: .caseInsensitive) == .orderedSame }
    }

    /// How the chat writes one, in its brief.
    static let guide = """
    To show a live list of notes inside a note (a collection, a view, a table, a board, "my active projects"), write this block in that note's text, never a copy of the rows and never a file of its own (a page of its own is another thing):
    ```collection
    tag: project
    view: board
    group: status
    filter: status = active
    sort: due desc
    ```
    Only tag is needed. view is table (the default), board, grid (cards), calendar or timeline. Repeat filter for more conditions: = is, ~ contains, > and <, "due is empty", "due is set" (all a checkbox takes: they say if it is there, not if it is ticked); match: any asks for one of them instead of all. hide: key leaves a column out. Look at the type first for its exact property keys and values. The same block can go in as many notes as the user wants. When the type already has a view that fits (its own note lists them under views:), write only tag and "saved: " with that view's id: the block then changes with the view, wherever it shows.
    """

    // MARK: Lines

    private static func sort(_ value: String) -> ViewSort? {
        let parts = value.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard let key = parts.first, parts.count <= 2 else { return nil }
        if parts.count == 2, !["asc", "desc"].contains(parts[1].lowercased()) { return nil }
        return ViewSort(key: key, ascending: parts.count == 1 || parts[1].lowercased() == "asc")
    }

    private static func filter(_ value: String) -> ViewFilter? {
        let value = value.trimmingCharacters(in: .whitespaces)
        if let m = value.range(of: #"^(\S+)\s+is\s+(empty|set)$"#, options: [.regularExpression, .caseInsensitive]) {
            let parts = value[m].split(separator: " ").map(String.init)
            guard isKey(parts[0]) else { return nil }
            return ViewFilter(key: parts[0], op: parts[2].lowercased() == "set" ? .notEmpty : .empty, text: "")
        }
        guard let glyph = value.firstIndex(where: { "=~><".contains($0) }) else { return nil }
        let key = value[..<glyph].trimmingCharacters(in: .whitespaces)
        let text = value[value.index(after: glyph)...].trimmingCharacters(in: .whitespaces)
        guard isKey(key), !key.contains(" "), !text.isEmpty else { return nil }
        let op: ViewFilter.Operator = switch value[glyph] {
        case "=": .is
        case "~": .contains
        case ">": .gt
        default: .lt
        }
        return ViewFilter(key: key, op: op, text: text)
    }

    /// A tag name: letters, digits, `_`, `-` and `/` between segments.
    static func isTag(_ s: String) -> Bool {
        !s.isEmpty && s.range(of: #"^[\p{L}\p{N}_-]+(/[\p{L}\p{N}_-]+)*$"#, options: .regularExpression) != nil
    }

    /// A property key, or one of the built-in `$title` / `$updated`.
    static func isKey(_ s: String) -> Bool {
        !s.isEmpty && s.range(of: #"^\$?[\p{L}\p{N}_][\p{L}\p{N}_ .-]*$"#, options: .regularExpression) != nil
    }
}
