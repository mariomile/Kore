import Foundation

// Running one view of a base over the vault's notes
// (packages/core/src/bases/run-view.ts): global and view filters, formulas,
// sort, limit and grouping, down to display-ready cells. Then the same base
// read as a database the way a type's page shows one (base-database.ts,
// base-fields.ts): fields as a schema, each view as a layout, a sort chain,
// a grouping, filter-bar rules and visible columns, its rows listed by the
// engine itself so Kore lists exactly what Obsidian lists. Pure.

/// One vault note as a base's input.
struct BaseNote: Sendable {
    /// Graph-relative, e.g. `Active/Atlas.md`.
    let path: String
    let modified: Date
    let created: Date
    let size: Int
    let frontmatter: [String: FrontmatterValue]
    /// Without `#`.
    let tags: [String]
    /// Outgoing link targets as resolved paths.
    let links: [String]
    /// The note's display title; its file name without `.md` by default.
    let title: String

    init(path: String, modified: Date, created: Date, size: Int, frontmatter: [String: FrontmatterValue],
         tags: [String], links: [String], title: String? = nil) {
        self.path = path
        self.modified = modified
        self.created = created
        self.size = size
        self.frontmatter = frontmatter
        self.tags = tags
        self.links = links
        self.title = title ?? BaseValues.basenameOf(path)
    }
}

/// Shared lookups every row's evaluation needs (run-view.ts createBaseVault).
struct BaseVault {
    let rows: [BaseRow]
    let titleOf: (String) -> String
    let resolve: (String) -> String?

    init(rows: [BaseRow]) {
        self.rows = rows
        var titles: [String: String] = [:]
        var byPathKey: [String: String] = [:]
        var byName: [String: String] = [:]
        for row in rows {
            if titles[row.path] == nil { titles[row.path] = row.title }
            if byPathKey[row.path.lowercased()] == nil { byPathKey[row.path.lowercased()] = row.path }
            let basename = BaseValues.basenameOf(row.path).lowercased()
            if byName[basename] == nil { byName[basename] = row.path }
            let title = row.title.lowercased()
            if byName[title] == nil { byName[title] = row.path }
        }
        titleOf = { path in
            titles[path] ?? (path.lowercased().hasSuffix(".md") ? String(path.dropLast(3)) : path)
        }
        resolve = { target in
            var cleaned = target.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.hasPrefix("[[") { cleaned.removeFirst(2) }
            if cleaned.hasSuffix("]]") { cleaned.removeLast(2) }
            cleaned = cleaned.split(separator: "|", omittingEmptySubsequences: false).first.map(String.init) ?? cleaned
            cleaned = cleaned.split(separator: "#", omittingEmptySubsequences: false).first.map(String.init) ?? cleaned
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if cleaned.isEmpty { return nil }
            return byPathKey[cleaned] ?? byPathKey[cleaned + ".md"] ?? byName[cleaned]
        }
    }

    /// The vault of `notes`, backlinks derived from their links. Created is
    /// the `created` (or `date`) frontmatter value when it parses, as the
    /// index reads it (rows.ts), else the note's own `created`.
    init(notes: [BaseNote]) {
        var incoming: [String: [String]] = [:]
        for note in notes {
            for target in Set(note.links) where target != note.path {
                incoming[target, default: []].append(note.path)
            }
        }
        self.init(rows: notes.map { note in
            var ctime = note.created.timeIntervalSince1970 * 1000
            for key in ["created", "date"] {
                if case let .string(s)? = note.frontmatter[key], let date = BaseDates.parse(s) {
                    ctime = date.ms
                    break
                }
            }
            var seen = Set<String>()
            return BaseRow(path: note.path, title: note.title, mtime: note.modified.timeIntervalSince1970 * 1000, ctime: ctime,
                           size: note.size, tags: note.tags, properties: note.frontmatter,
                           links: note.links.filter { $0 != note.path && seen.insert($0).inserted },
                           backlinks: incoming[note.path] ?? [])
        })
    }

    func context(_ row: BaseRow, _ definition: BaseDefinition, now: Double) -> BaseContext {
        BaseContext(row: row, now: now, formulas: definition.formulas, titleOf: titleOf, resolve: resolve)
    }
}

/// How Kore lays a view out. Plugin view types map onto the nearest one.
enum BaseLayout: String, Sendable { case table, cards, list, board }

struct BaseColumn: Equatable, Sendable {
    /// Property id as written in the base (`file.name`, `formula.age`, `status`).
    let id: String
    let label: String
    /// The frontmatter key an edit writes; nil for computed columns.
    let editKey: String?
}

struct BaseCellLink: Equatable, Sendable {
    let path: String
    let title: String
}

struct BaseCell: Equatable, Sendable {
    let text: String
    /// Notes the value points at (`file.name`, links, backlinks); may be empty.
    let links: [BaseCellLink]
    /// Set when the value failed to evaluate; `text` is empty then.
    let error: String?
}

struct BaseResultRow: Equatable, Sendable {
    let path: String
    let title: String
    /// One cell per column.
    let cells: [BaseCell]
}

struct BaseResultGroup: Equatable, Sendable {
    /// Grouping value as text; `""` for notes without one.
    let key: String
    let rows: [BaseResultRow]
}

/// What a note created from a view starts with (new-note.ts).
struct BaseNewNotePrefill: Equatable, Sendable {
    /// Graph-relative folder (`""` is the vault root); nil keeps the vault's new-note folder.
    var folder: String?
    /// Frontmatter values the view's equality filters imply.
    var properties: [String: FrontmatterValue]
    /// Tags the view's filters require, without `#`.
    var tags: [String]
}

struct BaseViewResult: Sendable {
    let name: String
    /// The view type as written (`table`, `kanban`, `masonry`...).
    let type: String
    let layout: BaseLayout
    /// True when `type` is a plugin view Kore shows in a stand-in layout.
    let approximated: Bool
    let columns: [BaseColumn]
    /// Matching notes after sort and limit.
    let rows: [BaseResultRow]
    /// Set when the view groups (`groupBy`), in display order.
    let groups: [BaseResultGroup]?
    /// Matching notes before `limit`.
    let total: Int
    /// The frontmatter key the grouping reads, when cards can move between lanes.
    let groupEditKey: String?
    let newNote: BaseNewNotePrefill
}

enum BaseRun {
    private static let defaultLabels: [String: String] = [
        "file.name": "Name", "file.basename": "Name", "file.path": "Path", "file.folder": "Folder",
        "file.ext": "Extension", "file.size": "Size", "file.ctime": "Created", "file.mtime": "Modified",
        "file.tags": "Tags", "file.links": "Links", "file.backlinks": "Backlinks",
    ]

    /// Frontmatter keys Kore keeps for itself (tag-type.ts RESERVED_FRONTMATTER_KEYS).
    static let reservedKeys: Set<String> = [
        "id", "title", "aliases", "private", "pinned", "gist", "ignoredContacts", "lore", "properties",
        "template", "cover", "cover_y", "icon", "kore", "koreCollection", "tags",
    ]

    static func columnLabel(_ id: String, _ definition: BaseDefinition) -> String {
        let bare = id.hasPrefix("note.") ? String(id.dropFirst(5)) : id
        if let label = definition.displayNames[id] ?? definition.displayNames["note." + bare] ?? definition.displayNames[bare] ?? defaultLabels[id] {
            return label
        }
        for prefix in ["note.", "formula.", "file."] where id.hasPrefix(prefix) { return String(id.dropFirst(prefix.count)) }
        return id
    }

    static func layout(_ view: BaseViewDefinition) -> (layout: BaseLayout, approximated: Bool) {
        let type = view.type.lowercased()
        if let native = BaseLayout(rawValue: type), native != .board { return (native, false) }
        let plugin: BaseLayout? = switch type {
        case "masonry", "gallery": .cards
        case "kanban", "board": .board
        default: nil
        }
        if plugin == .board, view.groupBy == nil { return (.cards, true) }
        return (plugin ?? .table, true)
    }

    /// The frontmatter key a column writes, or nil for a computed column
    /// (`file.*`, `formula.*`, `this.*`) or a key Kore reserves (edit.ts baseEditableKey).
    static func editableKey(_ columnId: String) -> String? {
        if columnId.hasPrefix("file.") || columnId.hasPrefix("formula.") || columnId.hasPrefix("this.") { return nil }
        let key = columnId.hasPrefix("note.") ? String(columnId.dropFirst(5)) : columnId
        if key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || key.contains(".") || reservedKeys.contains(key) { return nil }
        return key
    }

    /// Does the row in `context` pass `filter`? A rule that fails to evaluate fails.
    static func matches(_ filter: BaseFilter?, _ context: BaseContext, _ cache: BaseFormulaCache) -> Bool {
        guard let filter else { return true }
        switch filter {
        case let .expression(source):
            return (try? BaseExpression.evaluate(source, context, cache: cache).isTruthy) ?? false
        case let .and(items): return items.allSatisfy { matches($0, context, cache) }
        case let .or(items): return items.contains { matches($0, context, cache) }
        case let .not(items): return !items.contains { matches($0, context, cache) }
        }
    }

    private typealias Evaluated = Result<BaseValue, BaseError>

    private static func cell(_ id: String, _ result: Evaluated, _ row: BaseRow) -> BaseCell {
        let value: BaseValue
        switch result {
        case let .failure(error): return BaseCell(text: "", links: [], error: error.message)
        case let .success(v): value = v
        }
        if id == "file.name" || id == "file.basename" || id == "file.path" {
            return BaseCell(text: row.title, links: [BaseCellLink(path: row.path, title: row.title)], error: nil)
        }
        var links: [BaseCellLink] = []
        func collect(_ item: BaseValue) {
            switch item {
            case let .link(path?, text): links.append(BaseCellLink(path: path, title: text))
            case let .file(other): links.append(BaseCellLink(path: other.path, title: other.title))
            case let .list(items): items.forEach(collect)
            default: break
            }
        }
        collect(value)
        return BaseCell(text: value.text, links: links, error: nil)
    }

    private static func evaluated(_ id: String, _ context: BaseContext, _ cache: BaseFormulaCache) -> Evaluated {
        do { return .success(try BaseExpression.propertyValue(id, context, cache: cache)) }
        catch let error as BaseError { return .failure(error) }
        catch { return .failure(.evaluation(String(describing: error))) }
    }

    private static func sortValue(_ value: Evaluated?) -> BaseValue {
        guard case let .success(v)? = value else { return .null }
        if case let .list(items) = v { return .number(Double(items.count)) }
        return v
    }

    /// Nulls and `""` last in either direction.
    static func compareNullsLast(_ left: BaseValue, _ right: BaseValue, ascending: Bool) -> Double {
        if left.isEmptyText || right.isEmptyText {
            return left.isEmptyText == right.isEmptyText ? 0 : left.isEmptyText ? 1 : -1
        }
        var order = BaseValues.compare(left, right) ?? 0
        if order.isNaN { order = 0 }
        return ascending ? order : -order
    }

    /// Runs the view at `viewIndex` of `definition` over `vault`.
    /// - Parameter now: evaluation time (epoch ms) for `now()` and `today()`.
    static func run(_ definition: BaseDefinition, view viewIndex: Int, vault: BaseVault, now: Double) -> BaseViewResult {
        let view = definition.views.indices.contains(viewIndex) ? definition.views[viewIndex] : definition.views[0]
        let columnIds = view.order.isEmpty ? ["file.name"] : view.order
        let columns = columnIds.map { BaseColumn(id: $0, label: columnLabel($0, definition), editKey: editableKey($0)) }
        var sortIds = view.sort.map(\.property)
        if let group = view.groupBy { sortIds.append(group.property) }
        var wanted: [String] = []
        for id in columnIds + sortIds where !wanted.contains(id) { wanted.append(id) }

        var matched: [(row: BaseRow, values: [String: Evaluated])] = []
        for row in vault.rows {
            let context = vault.context(row, definition, now: now)
            let cache = BaseFormulaCache()
            guard matches(definition.filters, context, cache), matches(view.filters, context, cache) else { continue }
            var values: [String: Evaluated] = [:]
            for id in wanted { values[id] = evaluated(id, context, cache) }
            matched.append((row, values))
        }

        // Stable, like Array.prototype.sort, ending on the title.
        matched = matched.enumerated().sorted { a, b in
            for sort in view.sort {
                let order = compareNullsLast(sortValue(a.element.values[sort.property]), sortValue(b.element.values[sort.property]), ascending: sort.ascending)
                if order != 0 { return order < 0 }
            }
            let title = jsLocaleCompare(a.element.row.title, b.element.row.title, numeric: true)
            return title != 0 ? title < 0 : a.offset < b.offset
        }.map(\.element)

        let limited = view.limit.map { Array(matched.prefix($0)) } ?? matched
        let rows = limited.map { entry in
            BaseResultRow(path: entry.row.path, title: entry.row.title,
                          cells: columns.map { cell($0.id, entry.values[$0.id] ?? .success(.null), entry.row) })
        }
        let (layout, approximated) = layout(view)
        let groupEditKey = view.groupBy.flatMap { editableKey($0.property) }
        return BaseViewResult(
            name: view.name, type: view.type, layout: layout, approximated: approximated, columns: columns, rows: rows,
            groups: view.groupBy.map { group(by: $0, limited, rows) }, total: matched.count, groupEditKey: groupEditKey,
            newNote: BaseNewNote.prefill([definition.filters, view.filters])
        )
    }

    private static func group(by groupBy: BaseGroupBy, _ matched: [(row: BaseRow, values: [String: Evaluated])], _ rows: [BaseResultRow]) -> [BaseResultGroup] {
        var keys: [String] = []
        var groups: [String: (value: BaseValue, rows: [BaseResultRow])] = [:]
        for (index, entry) in matched.enumerated() {
            let value: BaseValue = if case let .success(v)? = entry.values[groupBy.property] { v } else { .null }
            let key = value.text
            if groups[key] == nil {
                keys.append(key)
                groups[key] = (value, [])
            }
            groups[key]!.rows.append(rows[index])
        }
        let explicit = groupBy.order.map { $0.lowercased() }
        return keys.enumerated().sorted { a, b in
            let leftRank = explicit.firstIndex(of: a.element.lowercased())
            let rightRank = explicit.firstIndex(of: b.element.lowercased())
            if leftRank != nil || rightRank != nil {
                let l = leftRank ?? Int.max, r = rightRank ?? Int.max
                return l != r ? l < r : a.offset < b.offset
            }
            let order = compareNullsLast(groups[a.element]!.value, groups[b.element]!.value, ascending: groupBy.ascending)
            return order != 0 ? order < 0 : a.offset < b.offset
        }.map { BaseResultGroup(key: $0.element, rows: groups[$0.element]!.rows) }
    }

    /// Whether a note just created from the view at `viewIndex` will show in
    /// it: the view's filters run over the note as written (no links yet,
    /// created and modified `now`). False means a condition the prefill
    /// can't satisfy (`or`, `not`, dates, formulas) leaves it out.
    static func noteFitsView(_ definition: BaseDefinition, view viewIndex: Int, path: String, title: String,
                             properties: [String: FrontmatterValue], tags: [String], now: Double) -> Bool {
        let row = BaseRow(path: path, title: title, mtime: now, ctime: now, size: 0, tags: tags, properties: properties, links: [], backlinks: [])
        return run(definition, view: viewIndex, vault: BaseVault(rows: [row]), now: now).total > 0
    }
}

// MARK: New notes (new-note.ts)

/// Adding a note from a base, as Notion adds a row to a database: the note
/// starts with what the view's filters require of it, so it lands in the
/// view it was created from. Only conditions every matching note must meet
/// are read: an `and` chain of `prop == value`, `file.hasTag(...)`,
/// `file.tags.contains(...)`, `file.inFolder(...)` and `file.folder == ...`.
enum BaseNewNote {
    private static func literal(_ expression: BaseExpr) -> FrontmatterValue? {
        guard case let .literal(value) = expression else { return nil }
        switch value {
        case let .string(s): return .string(s)
        case let .number(n): return .number(n)
        case let .bool(b): return .bool(b)
        case .null: return nil
        }
    }

    /// The property id a reference names: `status`, `note.status`, `note["status"]`, `file.folder`.
    private static func propertyId(_ expression: BaseExpr) -> String? {
        switch expression {
        case let .identifier(name): return name
        case let .member(.identifier(object), name): return object + "." + name
        case let .index(.identifier("note"), .literal(.string(key))): return "note." + key
        default: return nil
        }
    }

    private static func cleanFolder(_ folder: String) -> String {
        folder.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func addEquality(_ draft: inout BaseNewNotePrefill, _ id: String, _ value: FrontmatterValue) {
        if id == "file.folder" {
            if case let .string(s) = value, draft.folder == nil { draft.folder = cleanFolder(s) }
            return
        }
        if let key = BaseRun.editableKey(id), draft.properties[key] == nil { draft.properties[key] = value }
    }

    private static func addCall(_ draft: inout BaseNewNotePrefill, _ callee: BaseExpr, _ args: [BaseExpr]) {
        guard case let .member(object, name) = callee, let first = args.first, case let .string(argument)? = literal(first) else { return }
        let target = propertyId(object)
        // `hasTag(a, b)` matches either tag, so only the first is a sure bet.
        var tag: String?
        if (target == "file" && name == "hasTag") || (target == "file.tags" && name == "contains") {
            let trimmed = argument.trimmingCharacters(in: .whitespacesAndNewlines)
            tag = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        }
        if let tag, !tag.isEmpty, !draft.tags.contains(tag) {
            draft.tags.append(tag)
        } else if tag == nil, target == "file", name == "inFolder", draft.folder == nil {
            draft.folder = cleanFolder(argument)
        }
    }

    private static func walk(_ draft: inout BaseNewNotePrefill, _ expression: BaseExpr) {
        switch expression {
        case let .call(callee, args):
            addCall(&draft, callee, args)
        case let .binary("&&", left, right):
            walk(&draft, left)
            walk(&draft, right)
        case let .binary("==", left, right):
            for (reference, value) in [(left, right), (right, left)] {
                if let id = propertyId(reference), let constant = literal(value) {
                    addEquality(&draft, id, constant)
                    return
                }
            }
        default:
            break
        }
    }

    private static func collect(_ draft: inout BaseNewNotePrefill, _ filter: BaseFilter?) {
        switch filter {
        case let .and(items)?: items.forEach { collect(&draft, $0) }
        case let .expression(source)?:
            // An expression Kore can't parse already matches nothing; it implies nothing either.
            if let expression = try? BaseExpression.parse(source) { walk(&draft, expression) }
        default: break
        }
    }

    /// The prefill a view's global and view filters imply (both must hold).
    static func prefill(_ filters: [BaseFilter?]) -> BaseNewNotePrefill {
        var draft = BaseNewNotePrefill(folder: nil, properties: [:], tags: [])
        for filter in filters { collect(&draft, filter) }
        return draft
    }
}

// MARK: The base as a database (base-database.ts, base-fields.ts)

/// One field a base's view bar can show, sort, group or filter by.
struct BaseField: Equatable, Sendable {
    /// Property id as a base writes it: `note.status`, `formula.days`, `file.name`.
    let id: String
    /// The frontmatter key a note field reads, nil for formulas and file fields.
    let key: String?
    let label: String
    let type: String
}

struct BaseDatabaseRow: Equatable, Sendable {
    let path: String
    /// `formula.*` values as text, only the non-empty ones.
    let computed: [String: FrontmatterValue]
}

struct BaseViewSummary: Equatable, Sendable {
    let index: Int
    let name: String
    let layout: SavedView.Layout
}

/// One base view as the database page shows it.
struct BaseDatabaseView: Sendable {
    let index: Int
    let name: String
    let layout: SavedView.Layout
    /// The sort chain as page sorts (`$title`, `$updated`, property keys).
    let sorts: [ViewSort]
    /// The grouping property key, or nil.
    let group: String?
    /// The filter bar's rules and how they combine.
    let filters: [ViewFilter]
    let match: FilterMatch
    /// Rules the bar can't show, kept on every filter edit.
    let advanced: [BaseFilter]
    /// Visible property keys, in column order (the title always shows).
    let columns: [String]
    /// The view's rows, filtered, sorted and limited by the base engine.
    let rows: [BaseDatabaseRow]
    /// What a note created from this view starts with.
    let newNote: BaseNewNotePrefill

    /// The bar's state, as `BaseFileEdit.ViewEdit.filters` takes it back.
    var filterState: BaseViewFilterState { BaseViewFilterState(filters: filters, match: match, advanced: advanced) }
}

/// A base as a database: schema, editable keys, its views, and one view.
struct BaseDatabase: Sendable {
    /// Note properties then formulas (`formula.x`), kinds read from the values.
    let fields: [SchemaProperty]
    /// Keys a cell may edit (note properties; never formulas).
    let editableKeys: Set<String>
    /// Every field the view bar can show, sort, group or filter by, file fields included.
    let baseFields: [BaseField]
    let views: [BaseViewSummary]
    let view: BaseDatabaseView
}

enum BaseDatabases {
    /// The Obsidian type each page layout writes (BASE_VIEW_TYPES).
    static func viewType(for layout: SavedView.Layout) -> String {
        switch layout {
        case .board: "kanban"
        case .grid: "cards"
        default: "table"
        }
    }

    /// The page layouts a base offers when adding a view.
    static let addableLayouts: [SavedView.Layout] = [.table, .board, .grid]

    /// The page layout for a base view type (`list` reads as a table).
    static func layout(_ view: BaseViewDefinition) -> SavedView.Layout {
        switch view.type.lowercased() {
        case "cards", "masonry", "gallery": .grid
        case "kanban", "board": view.groupBy == nil ? .grid : .board
        default: .table
        }
    }

    /// A property id as the page keys it: `note.x`/`x` to `x`, `formula.x` stays, file ids nil.
    static func pageKey(_ id: String) -> String? {
        if id.hasPrefix("formula.") { return id }
        if id.hasPrefix("file.") || id.hasPrefix("this.") { return nil }
        return id.hasPrefix("note.") ? String(id.dropFirst(5)) : id
    }

    /// A base sort id as a page sort key (`file.name` to `$title`, `file.mtime` to `$updated`).
    static func sortKey(_ id: String) -> String? {
        if id == "file.name" || id == "file.basename" { return ViewSort.title }
        if id == "file.mtime" { return ViewSort.updated }
        return pageKey(id)
    }

    /// The base property id a page sort or group key writes back (`$title` to `file.name`).
    static func propertyId(_ key: String) -> String {
        if key == ViewSort.title { return "file.name" }
        if key == ViewSort.updated { return "file.mtime" }
        return key
    }

    /// The base sort chain for a page sort chain.
    static func baseSort(_ sorts: [ViewSort]) -> [BaseSort] {
        sorts.map { BaseSort(property: propertyId($0.key), ascending: $0.ascending) }
    }

    /// The view's `order` after showing or hiding `key`: file columns and the
    /// other columns keep their places; a shown column joins at the end.
    static func columnsToggled(_ view: BaseViewDefinition, _ key: String) -> [String] {
        let shown = view.order.contains { pageKey($0) == key }
        return shown ? view.order.filter { pageKey($0) != key } : view.order + [key]
    }

    /// The notes the base's own (global) filters keep, before any view's.
    static func members(_ definition: BaseDefinition, _ vault: BaseVault, now: Double) -> [BaseRow] {
        vault.rows.filter { BaseRun.matches(definition.filters, vault.context($0, definition, now: now), BaseFormulaCache()) }
    }

    private static let fileFields: [BaseField] = [
        BaseField(id: "file.name", key: nil, label: "Name", type: "text"),
        BaseField(id: "file.mtime", key: nil, label: "Modified", type: "updated"),
        BaseField(id: "file.ctime", key: nil, label: "Created", type: "created"),
        BaseField(id: "file.folder", key: nil, label: "Folder", type: "text"),
        BaseField(id: "file.tags", key: nil, label: "Tags", type: "multiselect"),
    ]

    /// Distinct values at or under which repeated text reads as a pick list.
    private static let selectMaxOptions = 24

    /// A field's kind from its values: all booleans a checkbox, all numbers a
    /// number, any list a multi-select, all dates a date, and text that
    /// repeats a select (base-fields.ts kindOf).
    static func kind(_ values: [FrontmatterValue]) -> String {
        let present = values.filter { $0 != .string("") }
        if present.isEmpty { return "text" }
        if present.allSatisfy({ if case .bool = $0 { true } else { false } }) { return "checkbox" }
        if present.allSatisfy({ if case .number = $0 { true } else { false } }) { return "number" }
        if present.contains(where: { if case .list = $0 { true } else { false } }) { return "multiselect" }
        let texts = present.map { value -> String in
            if case let .number(n) = value { return BaseValue.numberText(n, rounded: false) }
            return value.text
        }
        if texts.allSatisfy({ BaseDates.parse($0) != nil }) { return "date" }
        // Every value one `[[link]]`: a relation, so cells and cards show the
        // linked note's name rather than the raw brackets.
        if texts.allSatisfy({ $0.range(of: #"^\[\[[^\]]+\]\]$"#, options: .regularExpression) != nil }) { return "relation" }
        if texts.contains(where: { $0.contains("[[") || $0.range(of: "^https?://", options: .regularExpression) != nil }) { return "text" }
        let distinct = Set(texts)
        return distinct.count <= selectMaxOptions && distinct.count < texts.count ? "select" : "text"
    }

    private static func label(_ definition: BaseDefinition, _ id: String, _ fallback: String) -> String {
        definition.displayNames[id] ?? definition.displayNames[fallback] ?? fallback
    }

    /// The view bar's fields for a base (base-fields.ts baseFieldSet): note
    /// fields by label, formulas, then the file's fields.
    static func fieldSet(_ definition: BaseDefinition, members: [BaseRow]) -> (fields: [BaseField], noteFields: [BaseField]) {
        var keys: [String] = []
        var valuesByKey: [String: [FrontmatterValue]] = [:]
        for row in members {
            for key in row.properties.keys.sorted() where !BaseRun.reservedKeys.contains(key) {
                if valuesByKey[key] == nil { keys.append(key) }
                valuesByKey[key, default: []].append(row.properties[key]!)
            }
        }
        let noteFields = keys.map { key in
            BaseField(id: "note." + key, key: key, label: label(definition, "note." + key, key), type: kind(valuesByKey[key]!))
        }.sorted { jsLocaleCompare($0.label, $1.label, numeric: false) < 0 }
        let formulaFields = definition.formulaNames.map {
            BaseField(id: "formula." + $0, key: nil, label: label(definition, "formula." + $0, $0), type: "formula")
        }
        return ([fileFields[0]] + noteFields + formulaFields + fileFields.dropFirst(), noteFields)
    }
}

/// Reads `definition` as a database showing `view` (the first when nil).
/// `thisPath` is accepted for the embedding note, but `this` reads null as
/// it does in core's evaluator, so it changes nothing yet.
func baseDatabase(_ definition: BaseDefinition, view: Int?, notes: [BaseNote], now: Date, thisPath: String = "") -> BaseDatabase {
    let vault = BaseVault(notes: notes)
    let nowMs = now.timeIntervalSince1970 * 1000
    let members = BaseDatabases.members(definition, vault, now: nowMs)
    let (allFields, noteFields) = BaseDatabases.fieldSet(definition, members: members)
    let index = view.flatMap { definition.views.indices.contains($0) ? $0 : nil } ?? 0
    let definitionView = definition.views[index]

    // A grouping's lane order (`groupOrder`) becomes the field's options, so
    // the board's lanes come in the order the base sets. A field some view
    // groups by is a pick list, whatever its values look like.
    var laneOrders: [String: [String]] = [:]
    for v in definition.views {
        guard let group = v.groupBy, let key = BaseDatabases.pageKey(group.property) else { continue }
        if laneOrders[key] == nil || laneOrders[key]!.isEmpty {
            laneOrders[key] = group.order.filter { $0 != "" && $0 != "null" }
        }
    }
    let properties: [SchemaProperty] = noteFields.map { field in
        let key = field.key!
        guard let order = laneOrders[key], field.type == "select" || field.type == "text" else {
            return SchemaProperty(name: field.label, key: key, type: field.type, options: [], target: nil)
        }
        var options = order
        for row in members {
            if case let .string(s)? = row.properties[key], !s.isEmpty, !options.contains(s) { options.append(s) }
        }
        return SchemaProperty(name: field.label, key: key, type: "select", options: options, target: nil)
    } + definition.formulaNames.map {
        SchemaProperty(name: definition.displayNames["formula." + $0] ?? $0, key: "formula." + $0, type: "text", options: [], target: nil)
    }

    // Formula cells, computed once per member note.
    var computed: [String: [String: FrontmatterValue]] = [:]
    for row in members where !definition.formulaNames.isEmpty {
        let context = vault.context(row, definition, now: nowMs)
        let cache = BaseFormulaCache()
        var values: [String: FrontmatterValue] = [:]
        for name in definition.formulaNames {
            let text = (try? BaseExpression.propertyValue("formula." + name, context, cache: cache).text) ?? ""
            if !text.isEmpty { values["formula." + name] = .string(text) }
        }
        computed[row.path] = values
    }
    let memberPaths = Set(members.map(\.path))
    let result = BaseRun.run(definition, view: index, vault: vault, now: nowMs)
    let known = Set(properties.map(\.key))
    let state = BaseFileEdit.filterState(definitionView)
    return BaseDatabase(
        fields: properties,
        editableKeys: Set(noteFields.compactMap(\.key)),
        baseFields: allFields,
        views: definition.views.enumerated().map { BaseViewSummary(index: $0, name: $1.name, layout: BaseDatabases.layout($1)) },
        view: BaseDatabaseView(
            index: index,
            name: definitionView.name,
            layout: BaseDatabases.layout(definitionView),
            sorts: definitionView.sort.compactMap { sort in
                BaseDatabases.sortKey(sort.property).map { ViewSort(key: $0, ascending: sort.ascending) }
            },
            group: definitionView.groupBy.flatMap { BaseDatabases.pageKey($0.property) },
            filters: state.filters,
            match: state.match,
            advanced: state.advanced,
            columns: definitionView.order.compactMap(BaseDatabases.pageKey).filter(known.contains),
            rows: result.rows.filter { memberPaths.contains($0.path) }.map { BaseDatabaseRow(path: $0.path, computed: computed[$0.path] ?? [:]) },
            newNote: result.newNote
        )
    )
}
