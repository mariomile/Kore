import Foundation

/// A type page's saved views and its lens, as Kore keeps them
/// (packages/core/src/tags/tag-views.ts): the list lives in the type's
/// definition note under `views:`, so a view made on the Mac opens here too.
/// Frozen columns and widths stay on this device.
struct SavedView: Hashable, Identifiable, Sendable {
    enum Layout: String, CaseIterable, Identifiable, Sendable {
        case table, list, board, calendar, timeline, grid

        var id: String { rawValue }

        /// The label Kore gives the layout: a new view's default name too.
        var label: String {
            switch self {
            case .table: "Table"
            case .list: "List"
            case .board: "Board"
            case .calendar: "Calendar"
            case .timeline: "Timeline"
            case .grid: "Grid"
            }
        }

        var icon: String {
            switch self {
            case .table: "TableView"
            case .list: "List"
            case .board: "BoardView"
            case .calendar: "Calendar"
            case .timeline: "TimelineView"
            case .grid: "LayoutGrid"
            }
        }

        var summary: String {
            switch self {
            case .table: "Rows and columns"
            case .list: "Whole titles"
            case .board: "Cards by status"
            case .calendar: "Notes on their day"
            case .timeline: "Notes along the weeks"
            case .grid: "Cards"
            }
        }
    }

    enum Zoom: String, CaseIterable, Sendable {
        case week, month, quarter
        var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        /// Points per day.
        var dayWidth: Double {
            switch self { case .week: 44; case .month: 18; case .quarter: 6 }
        }
        /// Days of air around the bars.
        var margin: Int {
            switch self { case .week: 14; case .month: 45; case .quarter: 120 }
        }
    }

    var id: String
    var name: String
    var view: Layout
    var sorts: [ViewSort] = []
    /// The board's lane field.
    var group: String?
    /// The table's and timeline's row grouping; nil is flat.
    var tableGroup: String?
    var match: FilterMatch = .all
    var start: String?
    var end: String?
    var zoom: Zoom?
    var filters: [ViewFilter] = []
    /// The fields it leaves out; nil while nobody chose them for this view.
    var hidden: [String]?

    /// How a note's block draws it: a list, the iPhone page's own, as a table.
    var noteLayout: Layout { CollectionFence.layouts.contains(view) ? view : .table }

    /// The id of the one view a type without saved views shows.
    static let liveID = "__live"
}

struct ViewSort: Equatable, Hashable, Sendable {
    var key: String
    var ascending: Bool

    static let title = "$title"
    static let updated = "$updated"
}

enum FilterMatch: String, Sendable { case all, any }

struct ViewFilter: Equatable, Hashable, Sendable {
    enum Operator: String, CaseIterable, Sendable { case `is`, contains, gt, lt, empty, notEmpty }
    var key: String
    var op: Operator
    var text: String
}

extension SavedView {
    /// Whether the view asks for `value` in the field `key`.
    func asks(for value: String, in key: String) -> Bool { filters.contains(ViewFilter(key: key, op: .is, text: value)) }

    /// Asks for `value` in the field `key`, or no longer. Several of one
    /// field show the notes with any of them.
    mutating func toggle(_ value: String, in key: String) {
        let filter = ViewFilter(key: key, op: .is, text: value)
        if filters.contains(filter) { filters.removeAll { $0 == filter } } else { filters.append(filter) }
    }
}

// MARK: Reading and writing `views:`

enum TypeViews {
    /// The views a definition's frontmatter holds: malformed entries dropped,
    /// a repeated id kept once (core's parseTagViews).
    static func parse(_ value: Any?) -> [SavedView] {
        guard let list = value as? [Any] else { return [] }
        var seen = Set<String>()
        var views: [SavedView] = []
        for item in list {
            guard let map = item as? [String: Any], let view = view(map), seen.insert(view.id).inserted else { continue }
            views.append(view)
        }
        return views
    }

    /// The views the definition note `text` holds.
    static func parse(in text: String) -> [SavedView] {
        parse(TypeYAML.parse(NoteText.splitFrontmatter(text).0 ?? "")["views"])
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: s.isEmpty ? nil : s
        case let n as Double: n == n.rounded() ? String(Int(n)) : String(n)
        case let b as Bool: b ? "true" : "false"
        default: nil
        }
    }

    private static func view(_ map: [String: Any]) -> SavedView? {
        guard let id = string(map["id"]), let name = string(map["name"]),
              let raw = string(map["view"]), let kept = SavedView.Layout(rawValue: raw) else { return nil }
        let layout = kept == .table && string(map["look"]) == "list" ? .list : kept
        // `sort` (one, or null) is the older spelling of `sorts`.
        let rawSorts = map["sorts"] ?? map["sort"]
        let sortList: [Any] = (rawSorts as? [Any]) ?? ((rawSorts as? [String: Any]).map { [$0] } ?? [])
        let sorts = sortList.compactMap { item -> ViewSort? in
            guard let m = item as? [String: Any], let key = string(m["key"]),
                  let dir = string(m["direction"]), dir == "asc" || dir == "desc" else { return nil }
            return ViewSort(key: key, ascending: dir == "asc")
        }
        let filters = ((map["filters"] as? [Any]) ?? []).compactMap { item -> ViewFilter? in
            guard let m = item as? [String: Any], let key = string(m["key"]),
                  let op = string(m["operator"]).flatMap(ViewFilter.Operator.init(rawValue:)) else { return nil }
            let text: String
            if m["text"] == nil { return nil }
            text = string(m["text"]) ?? ""
            return ViewFilter(key: key, op: op, text: text)
        }
        return SavedView(id: id, name: name, view: layout, sorts: sorts,
                         group: string(map["group"]), tableGroup: string(map["tableGroup"]),
                         match: string(map["match"]) == "any" ? .any : .all,
                         start: string(map["start"]), end: string(map["end"]),
                         zoom: string(map["zoom"]).flatMap(SavedView.Zoom.init(rawValue:)), filters: filters,
                         hidden: (map["hidden"] as? [Any])?.compactMap(string))
    }

    /// The `views:` block, key by key in core's order, defaults left out.
    static func yaml(_ views: [SavedView]) -> [String] {
        guard !views.isEmpty else { return [] }
        var lines = ["views:"]
        for v in views {
            lines.append("  - id: \(quote(v.id))")
            lines.append("    name: \(quote(v.name))")
            // A list is written as a table with a look: an app that knows no
            // lists drops a view whose layout it cannot read, and shows this
            // one as the table it also is.
            lines.append("    view: \((v.view == .list ? .table : v.view).rawValue)")
            if v.view == .list { lines.append("    look: list") }
            if !v.sorts.isEmpty {
                lines.append("    sorts:")
                for s in v.sorts {
                    lines.append("      - key: \(quote(s.key))")
                    lines.append("        direction: \(s.ascending ? "asc" : "desc")")
                }
            }
            if let g = v.group { lines.append("    group: \(quote(g))") }
            if let g = v.tableGroup { lines.append("    tableGroup: \(quote(g))") }
            if let s = v.start { lines.append("    start: \(quote(s))") }
            if let e = v.end { lines.append("    end: \(quote(e))") }
            if let z = v.zoom, z != .month { lines.append("    zoom: \(z.rawValue)") }
            if !v.filters.isEmpty {
                lines.append("    filters:")
                for f in v.filters {
                    lines.append("      - key: \(quote(f.key))")
                    lines.append("        operator: \(f.op.rawValue)")
                    lines.append("        text: \(quote(f.text, always: true))")
                }
            }
            if v.match == .any { lines.append("    match: any") }
            if let hidden = v.hidden {
                if hidden.isEmpty { lines.append("    hidden: []") } else {
                    lines.append("    hidden:")
                    lines += hidden.map { "      - \(quote($0))" }
                }
            }
        }
        return lines
    }

    /// A YAML scalar that reads back as the same string.
    static func quote(_ s: String, always: Bool = false) -> String {
        let plain = !s.isEmpty && s.range(of: #"^[A-Za-z0-9_$][A-Za-z0-9 _./\-]*$"#, options: .regularExpression) != nil
            && !s.hasSuffix(" ") && !["true", "false", "null", "yes", "no", "~"].contains(s.lowercased()) && Double(s) == nil
        if plain && !always { return s }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// `text` with its `views:` block replaced (removed when empty), every
    /// other key left as it was.
    static func written(_ views: [SavedView], over text: String) -> String {
        let (yaml, body) = NoteText.splitFrontmatter(text)
        var lines = yaml.map { $0.components(separatedBy: "\n") } ?? []
        let block = Self.yaml(views)
        if let start = lines.firstIndex(where: { $0.hasPrefix("views:") }) {
            var end = start + 1
            while end < lines.count, lines[end].first == " " || lines[end].first == "\t" || lines[end].hasPrefix("- ") { end += 1 }
            lines.replaceSubrange(start..<end, with: block)
        } else {
            lines += block
        }
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        return "---\n" + lines.joined(separator: "\n") + "\n---\n" + body
    }

    /// `Board`, then `Board 2`, `Board 3`... (core's uniqueCollectionViewName).
    static func uniqueName(_ base: String, among names: [String]) -> String {
        let taken = Set(names.map { $0.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }
}

extension Vault {
    /// The views saved on `type`'s definition note.
    func savedViews(of type: NoteType) -> [SavedView] {
        (try? read(type.path)).map(TypeViews.parse(in:)) ?? []
    }
}

// MARK: Cells, filters, sorts

/// One note of a type page with what its fields hold.
struct TypeRow: Identifiable, Sendable {
    let note: NoteSummary
    let values: [String: FrontmatterValue]
    var id: String { note.path }
}

enum TypeLens {
    /// What an empty view of a type says when it is the search, or its
    /// filters, that leave nothing.
    static func noMatch(in name: String, query: String) -> String {
        let words = query.trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? "Nothing in \(name) fits this view’s filters." : "Nothing in \(name) has “\(words)” in it."
    }

    /// Kore's grouping fields: a board lanes by these, a table and a timeline
    /// group by all of them but multi-select.
    static let boardGroupable: Set<String> = ["select", "status", "checkbox", "relation", "person", "multiselect"]
    static let tableGroupable: Set<String> = ["select", "status", "checkbox", "relation", "person"]

    /// `[[Target|alias]]` reads as `alias`, `[[Target]]` as `Target`.
    static func linkLabel(_ s: String) -> String {
        guard s.hasPrefix("[["), s.hasSuffix("]]") else { return s }
        let inner = s.dropFirst(2).dropLast(2)
        if let bar = inner.firstIndex(of: "|") { return String(inner[inner.index(after: bar)...]) }
        return String(inner)
    }

    /// What a cell reads as (core's readCellValue): its text, whether a
    /// checkbox is ticked, and whether the stored value does not fit the field.
    static func cell(_ value: FrontmatterValue?, _ property: SchemaProperty) -> (text: String, checked: Bool, mismatch: Bool) {
        guard let value else { return ("", false, false) }
        switch property.type {
        case "checkbox":
            if case let .bool(b) = value { return ("", b, false) }
            return (value.text, false, true)
        case "number":
            if case .number = value { return (value.text, false, false) }
            return (value.text, false, true)
        case "relation", "person":
            if case let .string(s) = value { return (linkLabel(s), false, false) }
            return (value.text, false, true)
        case "relations", "reverse", "multiselect":
            if case let .list(items) = value { return (items.map(linkLabel).joined(separator: ", "), false, false) }
            if case let .string(s) = value { return (linkLabel(s), false, false) }
            return (value.text, false, false)
        case "files":
            return (value.items.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "), false, false)
        default:
            if case .list = value { return (value.text, false, true) }
            return (value.text, false, false)
        }
    }

    /// A row's cell, `updated` taken from when the note last changed.
    static func cell(_ row: TypeRow, _ property: SchemaProperty) -> (text: String, checked: Bool, mismatch: Bool) {
        if property.type == "updated" { return (dayFormat.string(from: row.note.modified), false, false) }
        return cell(row.values[property.key], property)
    }

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The operators a field offers (core's operatorsFor).
    static func operators(_ kind: String) -> [ViewFilter.Operator] {
        switch kind {
        case "number", "rating", "date", "created", "updated": [.is, .gt, .lt, .empty, .notEmpty]
        case "select", "status": [.is, .empty, .notEmpty]
        case "checkbox": [.empty, .notEmpty]
        default: [.is, .contains, .empty, .notEmpty]
        }
    }

    static func holds(_ filter: ViewFilter, _ row: TypeRow, _ property: SchemaProperty) -> Bool {
        let stored: FrontmatterValue? = property.type == "updated" ? .string("") : row.values[property.key]
        let text = cell(row, property).text
        switch filter.op {
        case .is: return text == filter.text
        case .contains: return text.lowercased().contains(filter.text.lowercased())
        case .gt, .lt:
            guard !text.isEmpty else { return false }
            let order: ComparisonResult
            if ["number", "rating"].contains(property.type), let a = Double(text), let b = Double(filter.text), a.isFinite, b.isFinite {
                order = a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
            } else {
                order = text.localizedCompare(filter.text)
            }
            return filter.op == .gt ? order == .orderedDescending : order == .orderedAscending
        case .empty: return stored == nil || (text.isEmpty && property.type != "checkbox")
        case .notEmpty: return stored != nil && (!text.isEmpty || property.type == "checkbox")
        }
    }

    /// The rows the filters keep (core's applyCollectionFilters): with
    /// Match all, `is` filters on one field are alternatives and the rest
    /// all hold; with Match any, one filter is enough.
    static func filter(_ rows: [TypeRow], _ filters: [ViewFilter], match: FilterMatch, properties: [SchemaProperty]) -> [TypeRow] {
        guard !filters.isEmpty else { return rows }
        let byKey = Dictionary(properties.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return rows.filter { row in
            switch match {
            case .any:
                return filters.contains { f in byKey[f.key].map { holds(f, row, $0) } ?? false }
            case .all:
                let grouped = Dictionary(grouping: filters, by: \.key)
                return grouped.allSatisfy { key, list in
                    guard let property = byKey[key] else { return true }
                    let isFilters = list.filter { $0.op == .is }
                    let others = list.filter { $0.op != .is }
                    return (isFilters.isEmpty || isFilters.contains { holds($0, row, property) })
                        && others.allSatisfy { holds($0, row, property) }
                }
            }
        }
    }

    /// The fields a note made in a view starts with, so that it shows there:
    /// the one value each `is` filter asks for, and today for a date that has
    /// to be set. With Match any over several filters, none of them.
    static func starting(_ view: SavedView, _ properties: [SchemaProperty], today: Date = Date()) -> [String: FrontmatterValue] {
        guard view.match == .all || view.filters.count == 1 else { return [:] }
        var values: [String: FrontmatterValue] = [:]
        for filter in view.filters where values[filter.key] == nil {
            guard let property = properties.first(where: { $0.key == filter.key }) else { continue }
            switch (filter.op, property.type) {
            case (.is, "number"), (.is, "rating"): values[filter.key] = Double(filter.text).map(FrontmatterValue.number)
            case (.is, "multiselect"): values[filter.key] = .list([filter.text])
            case (.is, "relation"), (.is, "person"): values[filter.key] = .string("[[\(filter.text)]]")
            case (.is, "relations"): values[filter.key] = .list(["[[\(filter.text)]]"])
            // Kore keeps these itself, or their text is not what is stored.
            case (_, "created"), (_, "updated"), (_, "reverse"), (_, "files"), (_, "checkbox"): continue
            case (.is, _): values[filter.key] = .string(filter.text)
            case (.notEmpty, "date"): values[filter.key] = .string(dayFormat.string(from: today))
            default: continue
            }
        }
        return values
    }

    /// The field that says where a note stands: its status, or its first choice.
    static func choiceField(_ properties: [SchemaProperty]) -> SchemaProperty? {
        properties.first { $0.type == "status" } ?? properties.first { $0.type == "select" }
    }

    /// The filters in a few words: the one there is, or how many.
    static func summary(_ words: [String]) -> String? {
        guard let first = words.first else { return nil }
        let all = words.count == 1 ? first : "\(words.count) filters"
        return all.count > 32 ? all.prefix(31) + "…" : all
    }

    /// The label of a filter (core's filterLabel).
    static func label(_ filter: ViewFilter, properties: [SchemaProperty]) -> String {
        let name = properties.first { $0.key == filter.key }?.name ?? filter.key
        switch filter.op {
        case .empty: return "\(name) is empty"
        case .notEmpty: return "\(name) is set"
        case .is: return "\(name): \(filter.text)"
        case .contains: return "\(name) contains \(filter.text)"
        case .gt: return "\(name) > \(filter.text)"
        case .lt: return "\(name) < \(filter.text)"
        }
    }

    /// Search: every word in the title or a cell, accents and case aside.
    static func search(_ rows: [TypeRow], _ query: String, properties: [SchemaProperty]) -> [TypeRow] {
        let words = TypeSearch.words(query)
        guard !words.isEmpty else { return rows }
        return rows.filter { row in
            TypeSearch.matches(words, title: row.note.displayTitle, cells: properties.map { cell(row, $0).text })
        }
    }

    /// The sort chain (core's collections.ts): empty values last whatever the
    /// direction, numbers before text, text compared without case or accents,
    /// a full tie newest first. No chain keeps the most recently edited first.
    static func sort(_ rows: [TypeRow], _ chain: [ViewSort], properties: [SchemaProperty]) -> [TypeRow] {
        let byKey = Dictionary(properties.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        // A choice sorts by its place among the options, one the type no longer lists after them.
        let places = Dictionary(uniqueKeysWithValues: byKey.values.filter { $0.type == "select" || $0.type == "status" }.map { property in
            (property.key, Dictionary(property.options.enumerated().map { ($0.element, Double($0.offset)) }, uniquingKeysWith: { first, _ in first }))
        })
        enum Key { case none, number(Double), text(String), date(Date) }
        func key(_ row: TypeRow, _ sort: ViewSort) -> Key {
            if sort.key == ViewSort.updated || byKey[sort.key]?.type == "updated" { return .date(row.note.modified) }
            if sort.key == ViewSort.title { return .text(row.note.displayTitle) }
            guard let value = row.values[sort.key] else { return .none }
            switch value {
            case let .number(n): return .number(n)
            case let .bool(b): return .text(b ? "true" : "false")
            default:
                let text = byKey[sort.key].map { cell(value, $0).text } ?? value.text
                if let place = places[sort.key]?[text] { return .number(place) }
                return text.isEmpty ? .none : .text(text)
            }
        }
        func compare(_ a: Key, _ b: Key) -> ComparisonResult? {
            switch (a, b) {
            case (.none, .none): return .orderedSame
            case (.none, _), (_, .none): return nil
            case let (.number(x), .number(y)): return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
            case (.number, _): return .orderedAscending
            case (_, .number): return .orderedDescending
            case let (.date(x), .date(y)): return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
            case let (.text(x), .text(y)): return x.compare(y, options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            default: return .orderedSame
            }
        }
        // Each row's keys once, not at every comparison.
        let keyed = rows.map { row in (row: row, keys: chain.map { key(row, $0) }) }
        return keyed.sorted { one, other in
            let a = one.row, b = other.row
            for (place, sort) in chain.enumerated() {
                let ka = one.keys[place], kb = other.keys[place]
                // Empty values sink, whichever way the sort runs.
                if case .none = ka, case .none = kb { continue }
                if case .none = ka { return false }
                if case .none = kb { return true }
                guard let order = compare(ka, kb), order != .orderedSame else { continue }
                return sort.ascending ? order == .orderedAscending : order == .orderedDescending
            }
            if a.note.modified != b.note.modified { return a.note.modified > b.note.modified }
            return a.note.path < b.note.path
        }.map(\.row)
    }

    /// The fields a sort offers: Title, the type's fields, then Updated.
    static func sortFields(_ properties: [SchemaProperty]) -> [(key: String, name: String)] {
        [(ViewSort.title, "Title")] + properties.map { ($0.key, $0.name) }
            + (properties.contains { $0.type == "updated" } ? [] : [(ViewSort.updated, "Updated")])
    }

    static func sortName(_ key: String, properties: [SchemaProperty]) -> String {
        sortFields(properties).first { $0.key == key }?.name ?? key
    }

    /// `None`, `Due ↑`, `Due ↓ +1`.
    static func sortSummary(_ chain: [ViewSort], properties: [SchemaProperty]) -> String {
        guard let first = chain.first else { return "None" }
        return "\(sortName(first.key, properties: properties)) \(first.ascending ? "↑" : "↓")" + (chain.count > 1 ? " +\(chain.count - 1)" : "")
    }

    /// A header tap: start ascending, then descending, then off.
    static func cycle(_ chain: [ViewSort], key: String) -> [ViewSort] {
        guard chain.count == 1, let first = chain.first, first.key == key else { return [ViewSort(key: key, ascending: true)] }
        return first.ascending ? [ViewSort(key: key, ascending: false)] : []
    }

    /// The values a field's filter page offers to pick: declared options,
    /// then what the notes hold, 24 at most.
    static func inventory(_ rows: [TypeRow], _ property: SchemaProperty) -> [String] {
        guard property.type != "checkbox" else { return [] }
        var seen = Set<String>(), values: [String] = []
        for option in property.options where seen.insert(option).inserted { values.append(option) }
        for row in rows {
            let text = cell(row, property).text
            if !text.isEmpty, seen.insert(text).inserted { values.append(text) }
        }
        return Array(values.prefix(24))
    }
}

// MARK: Lanes and groups

/// A board lane or a table group: its label, the value a card moved here
/// gets (nil clears the field), and its notes.
struct TypeLane: Identifiable, Sendable {
    let label: String
    let commit: FrontmatterValue?
    /// The option the lane stands for, for its colour (select, status, multi-select).
    let option: String?
    var rows: [TypeRow]
    var id: String { label }
}

extension TypeLens {
    /// Kore's boardColumns: declared options first (empty lanes kept), stray
    /// values after; a multi-select card shows in every lane it holds; the
    /// `No <Name>` lane always last.
    static func lanes(_ rows: [TypeRow], by property: SchemaProperty) -> [TypeLane] {
        let none = "No \(property.name)"
        var lanes: [TypeLane] = []
        var index: [String: Int] = [:]
        var empty: [TypeRow] = []
        func add(_ label: String, commit: FrontmatterValue?, option: String?) {
            guard index[label] == nil else { return }
            index[label] = lanes.count
            lanes.append(TypeLane(label: label, commit: commit, option: option, rows: []))
        }
        switch property.type {
        case "checkbox":
            add("\(property.name) ✓", commit: .bool(true), option: nil)
            for row in rows {
                if cell(row, property).checked { lanes[0].rows.append(row) } else { empty.append(row) }
            }
            lanes.append(TypeLane(label: none, commit: .bool(false), option: nil, rows: empty))
            return lanes
        case "multiselect":
            for option in property.options { add(option, commit: .string(option), option: option) }
            for row in rows {
                let items = row.values[property.key]?.items.filter { !$0.isEmpty } ?? []
                if items.isEmpty { empty.append(row); continue }
                for item in items {
                    add(item, commit: .string(item), option: item)
                    lanes[index[item]!].rows.append(row)
                }
            }
        case "select", "status":
            for option in property.options { add(option, commit: .string(option), option: option) }
            for row in rows {
                let c = cell(row, property)
                if c.text.isEmpty || c.mismatch { empty.append(row); continue }
                add(c.text, commit: .string(c.text), option: c.text)
                lanes[index[c.text]!].rows.append(row)
            }
        default: // relation, person
            var byLabel: [String: (raw: String, rows: [TypeRow])] = [:]
            for row in rows {
                let c = cell(row, property)
                guard !c.text.isEmpty, !c.mismatch, case let .string(raw)? = row.values[property.key] else { empty.append(row); continue }
                byLabel[c.text, default: (raw, [])].rows.append(row)
            }
            for label in byLabel.keys.sorted(by: { $0.localizedCompare($1) == .orderedAscending }) {
                lanes.append(TypeLane(label: label, commit: .string(byLabel[label]!.raw), option: nil, rows: byLabel[label]!.rows))
            }
        }
        // A card's manual rank (`order:`), ranked first, the rest as sorted.
        for i in lanes.indices { lanes[i].rows = ranked(lanes[i].rows) }
        lanes.append(TypeLane(label: none, commit: nil, option: nil, rows: ranked(empty)))
        return lanes
    }

    private static func ranked(_ rows: [TypeRow]) -> [TypeRow] {
        func order(_ row: TypeRow) -> Double? {
            if case let .number(n)? = row.values["order"] { return n }
            return nil
        }
        var withRank: [(index: Int, rank: Double, row: TypeRow)] = []
        for (i, r) in rows.enumerated() { if let rank = order(r) { withRank.append((i, rank, r)) } }
        withRank.sort { $0.rank == $1.rank ? $0.index < $1.index : $0.rank < $1.rank }
        return withRank.map { $0.row } + rows.filter { order($0) == nil }
    }

    /// What a card moved from `from` to `to` writes (core's laneMove); nil
    /// when nothing changes. A multi-select swaps the one value.
    static func move(_ row: TypeRow, from: TypeLane, to: TypeLane, property: SchemaProperty) -> FrontmatterValue?? {
        guard from.id != to.id else { return nil }
        guard property.type == "multiselect" else { return .some(to.commit) }
        var items = (row.values[property.key]?.items ?? []).filter { $0 != from.label && $0 != to.label }
        if case let .string(s)? = to.commit { items.append(s) }
        return .some(items.isEmpty ? nil : .list(items))
    }

    /// The value a note created in a lane starts with.
    static func laneValue(_ lane: TypeLane, property: SchemaProperty) -> FrontmatterValue? {
        guard let commit = lane.commit else { return nil }
        if property.type == "multiselect", case let .string(s) = commit { return .list([s]) }
        return commit
    }
}

// MARK: Calendar and timeline

extension TypeLens {
    /// The calendar's field: the first date field.
    static func dateField(_ properties: [SchemaProperty]) -> SchemaProperty? {
        properties.first { $0.type == "date" }
    }

    /// The day a value names, `YYYY-MM-DD` (a time after it is ignored).
    static func day(_ text: String) -> String? {
        CivilDay(stored: text) == nil ? nil : String(text.prefix(10))
    }
}
