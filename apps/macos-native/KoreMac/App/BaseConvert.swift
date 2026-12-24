import Foundation

/// Turning Obsidian bases into their types' own views (core
/// bases/to-type-views.ts, convert-fields.ts and the desktop's
/// lib/bases/convert-bases.ts). A base that lists one tag's notes
/// (`file.hasTag("project")`) adds each of its views as a tab of that type
/// (layout, sort, grouping, simple filters) and its plain columns as fields,
/// typed from the values the notes hold. The `.base` files are only read;
/// converting a base again replaces its earlier tabs (ids `base-<file>-<n>`).
enum BaseConvert {
    struct Converted: Equatable {
        let path: String
        let tag: String
        let views: Int
        let fields: Int
        let notes: [String]
    }

    struct Report: Equatable {
        var converted: [Converted] = []
        var skipped: [(path: String, reason: String)] = []

        static func == (a: Report, b: Report) -> Bool {
            a.converted == b.converted && a.skipped.map(\.path) == b.skipped.map(\.path) && a.skipped.map(\.reason) == b.skipped.map(\.reason)
        }
    }

    enum Plan: Equatable {
        case converted(tag: String, views: [SavedView], columns: [Column], notes: [String])
        case skipped(String)
    }

    struct Column: Equatable {
        let key: String
        let name: String
    }

    private struct Condition {
        let source: String
        let expression: BaseExpr?
    }

    // MARK: One base (to-type-views.ts)

    /// The `and` parts of a filter, or nil when it combines rules with `or` or `not`.
    private static func conjuncts(_ filter: BaseFilter?) -> [Condition]? {
        guard let filter else { return [] }
        switch filter {
        case let .expression(source):
            return [Condition(source: source, expression: try? BaseExpression.parse(source))]
        case let .and(items):
            var all: [Condition] = []
            for item in items {
                guard let parts = conjuncts(item) else { return nil }
                all += parts
            }
            return all
        case .or, .not:
            return nil
        }
    }

    private static func isTagName(_ s: String) -> Bool {
        !s.isEmpty && s.range(of: #"^[\p{L}\p{N}_-]+(/[\p{L}\p{N}_-]+)*$"#, options: .regularExpression) != nil
    }

    /// The folded tag a `file.hasTag("x")` / `file.tags.contains("x")` call names.
    private static func tagOf(_ expression: BaseExpr?) -> String? {
        guard case let .call(.member(object, name), args)? = expression else { return nil }
        let onFile: Bool = { if case .identifier("file") = object { return name == "hasTag" }; return false }()
        let onTags: Bool = {
            guard name == "contains" || name == "containsAny" else { return false }
            if case .identifier("tags") = object { return true }
            if case .member(.identifier("file"), "tags") = object { return true }
            return false
        }()
        guard onFile || onTags, args.count == 1, case let .literal(.string(raw)) = args[0] else { return nil }
        let tag = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^#"#, with: "", options: .regularExpression)
        return isTagName(tag) ? tag.precomposedStringWithCanonicalMapping.lowercased() : nil
    }

    /// `file.ext == "md"`: every note Kore lists already satisfies it.
    private static func isAlwaysTrue(_ expression: BaseExpr?) -> Bool {
        guard case let .binary("==", .member(.identifier("file"), "ext"), .literal(.string("md")))? = expression else { return false }
        return true
    }

    /// A plain note property (`status`, `note.status`), nil for formulas and file fields.
    private static func plainProperty(_ id: String) -> String? {
        guard let key = BaseDatabases.pageKey(id), !key.hasPrefix("formula.") else { return nil }
        return key
    }

    private static func sortKey(_ id: String) -> String? {
        if id == "file.name" || id == "file.basename" { return ViewSort.title }
        if id == "file.mtime" { return ViewSort.updated }
        return plainProperty(id)
    }

    private static func layout(_ type: String) -> SavedView.Layout? {
        switch type.lowercased() {
        case "table", "list": .table
        case "cards", "masonry", "gallery": .grid
        case "kanban", "board": .board
        case "calendar": .calendar
        case "timeline", "gantt": .timeline
        default: nil
        }
    }

    private static func zoom(_ value: String?) -> SavedView.Zoom? {
        switch value {
        case "day", "week": .week
        case "quarter", "year": .quarter
        case "month": .month
        default: nil
        }
    }

    private static func idPart(_ text: String) -> String {
        let dashed = text.lowercased().replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return dashed.isEmpty ? "view" : dashed
    }

    static func plan(path: String, base: BaseDefinition) -> Plan {
        guard let global = conjuncts(base.filters) else { return .skipped("its filter combines rules with \"or\" or \"not\"") }
        let tags = Set(global.compactMap { tagOf($0.expression) })
        guard tags.count == 1, let tag = tags.first else {
            return .skipped(tags.isEmpty ? "it selects notes by folder or formula, not by one tag" : "it combines more than one tag")
        }
        var notes: [String] = []
        var shared: [ViewFilter] = []
        for condition in global where tagOf(condition.expression) == nil && !isAlwaysTrue(condition.expression) {
            guard let filter = BaseFileEdit.filterOf(condition.expression) else {
                return .skipped("it narrows #\(tag) with a rule a type's views can't hold (\(condition.source))")
            }
            shared.append(filter)
        }

        let stem = idPart(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
        var columns: [Column] = []
        func addColumn(_ key: String) {
            if !columns.contains(where: { $0.key == key }) {
                columns.append(Column(key: key, name: base.displayNames["note.\(key)"] ?? base.displayNames[key] ?? key))
            }
        }
        var formulas: [String] = []
        func noteFormula(_ property: String) {
            guard property.hasPrefix("formula.") else { return }
            let name = base.displayNames[property] ?? String(property.dropFirst("formula.".count))
            if !formulas.contains(name) { formulas.append(name) }
        }

        let views: [SavedView] = base.views.enumerated().map { index, view in
            var kind = layout(view.type)
            if kind == nil {
                notes.append("\"\(view.name)\": the \(view.type) layout opens as a table")
                kind = .table
            }
            var shape = kind ?? .table
            let groupKey = view.groupBy.flatMap { plainProperty($0.property) }
            if let groupBy = view.groupBy {
                noteFormula(groupBy.property)
                if let groupKey { addColumn(groupKey) } else { notes.append("\"\(view.name)\": grouping by \(groupBy.property) not carried") }
            }
            var start: String?, end: String?, zoomed: SavedView.Zoom?
            if shape == .timeline {
                for (edge, source) in [("start", view.start), ("end", view.end)] {
                    if let source, let key = plainProperty(source) {
                        if edge == "start" { start = key } else { end = key }
                        addColumn(key)
                    } else if let source {
                        notes.append("\"\(view.name)\": the timeline's \(edge) (\(source)) is not carried")
                    }
                }
                zoomed = zoom(view.zoom)
            }
            if shape == .board, groupKey == nil {
                notes.append("\"\(view.name)\": a board needs a field to group by, so it opens as a table")
                shape = .table
            }
            var sorts: [ViewSort] = []
            for sort in view.sort {
                noteFormula(sort.property)
                guard let key = sortKey(sort.property) else {
                    notes.append("\"\(view.name)\": sort by \(sort.property) not carried")
                    continue
                }
                sorts.append(ViewSort(key: key, ascending: sort.ascending))
            }
            for property in view.order {
                noteFormula(property)
                if let key = plainProperty(property) { addColumn(key) }
            }
            if let limit = view.limit { notes.append("\"\(view.name)\": the limit of \(limit) rows is not carried") }
            var filters = shared
            var match = FilterMatch.all
            if let own = conjuncts(view.filters) {
                for condition in own where tagOf(condition.expression) != tag && !isAlwaysTrue(condition.expression) {
                    if let filter = BaseFileEdit.filterOf(condition.expression) { filters.append(filter) } else {
                        notes.append("\"\(view.name)\": filter not carried: \(condition.source)")
                    }
                }
            } else {
                var anyOf: [ViewFilter]?
                if case let .or(items)? = view.filters, shared.isEmpty {
                    let parsed = items.map { item -> ViewFilter? in
                        guard case let .expression(source) = item else { return nil }
                        return BaseFileEdit.filterOf(try? BaseExpression.parse(source))
                    }
                    if parsed.allSatisfy({ $0 != nil }) { anyOf = parsed.compactMap { $0 } }
                }
                if let anyOf {
                    filters += anyOf
                    match = .any
                } else {
                    notes.append("\"\(view.name)\": its filter combining rules with \"or\" is not carried")
                }
            }
            for filter in filters { addColumn(filter.key) }
            return SavedView(id: "base-\(stem)-\(index + 1)", name: view.name, view: shape, sorts: sorts,
                             group: shape == .board ? groupKey : nil, tableGroup: shape == .board ? nil : groupKey,
                             match: match, start: start, end: end, zoom: zoomed, filters: filters)
        }
        for name in formulas { notes.append("Formula \"\(name)\" not carried: Kore can't run base formulas in a type's views") }
        return .converted(tag: tag, views: views, columns: columns, notes: notes)
    }

    /// A tab from the same base (same id) is replaced in place, a new one appended,
    /// the user's own tabs never touched.
    static func merge(_ existing: [SavedView], _ converted: [SavedView]) -> [SavedView] {
        var incoming = converted
        let merged = existing.map { view -> SavedView in
            if let i = incoming.firstIndex(where: { $0.id == view.id }) { return incoming.remove(at: i) }
            return view
        }
        return merged + incoming
    }

    // MARK: Fields (convert-fields.ts)

    private static let isoDate = try! NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2})?)?"#)
    private static let maxOptions = 20

    private static func matches(_ regex: NSRegularExpression, _ s: String) -> Bool {
        regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    private static func isWikiLink(_ s: String) -> Bool { s.range(of: #"^\[\[[^\]]+\]\]$"#, options: .regularExpression) != nil }
    private static func isURL(_ s: String) -> Bool { s.range(of: #"^https?://\S+$"#, options: .regularExpression) != nil }

    /// The field a column becomes, judged from the values the notes hold: only
    /// a date, number, checkbox, link or choice when every value agrees.
    static func field(key: String, name: String, values: [FrontmatterValue]) -> TypeProperty {
        func make(_ type: String, _ options: [String] = []) -> TypeProperty { TypeProperty(name: name, key: key, type: type, options: options) }
        guard !values.isEmpty else { return make("text") }
        if values.allSatisfy({ if case .number = $0 { true } else { false } }) { return make("number") }
        if values.allSatisfy({ if case .bool = $0 { true } else { false } }) { return make("checkbox") }
        let lists = values.compactMap { if case let .list(items) = $0 { items } else { nil } }
        if lists.count == values.count {
            let items = lists.flatMap { $0 }
            if !items.isEmpty, items.allSatisfy(isWikiLink) { return make("relations") }
            let distinct = Array(Set(items)).sorted { $0.localizedCompare($1) == .orderedAscending }
            return !distinct.isEmpty && distinct.count <= maxOptions ? make("multiselect", distinct) : make("text")
        }
        let texts = values.compactMap { if case let .string(s) = $0 { s.trimmingCharacters(in: .whitespaces) } else { nil } }
        guard texts.count == values.count else { return make("text") }
        if texts.allSatisfy({ matches(isoDate, $0) }) { return make("date") }
        if texts.allSatisfy(isWikiLink) { return make("relation") }
        if texts.allSatisfy(isURL) { return make("url") }
        let distinct = Array(Set(texts)).sorted { $0.localizedCompare($1) == .orderedAscending }
        if distinct.count <= maxOptions, values.count >= distinct.count * 2 { return make("select", distinct) }
        return make("text")
    }

    private static func isFieldKey(_ s: String) -> Bool {
        !s.isEmpty && !s.hasPrefix("$") && s.range(of: #"^[\p{L}\p{N}_][\p{L}\p{N}_ .-]*$"#, options: .regularExpression) != nil
    }

    // MARK: The vault (convert-bases.ts)

    /// Converts `paths`, one write per type. `members` lists a tag's notes.
    static func run(_ paths: [String], vault: Vault, members: (String) -> [String]) -> Report {
        var report = Report()
        var byTag: [(tag: String, plans: [(path: String, views: [SavedView], columns: [Column], notes: [String])])] = []
        for path in paths {
            let plan: Plan
            do {
                let text = try vault.read(path)
                plan = Self.plan(path: path, base: try BaseFile.parse(text))
            } catch {
                report.skipped.append((path, "it couldn’t be read (\((error as? BaseError)?.message ?? error.localizedDescription))"))
                continue
            }
            switch plan {
            case let .skipped(reason): report.skipped.append((path, reason))
            case let .converted(tag, views, columns, notes):
                let entry = (path: path, views: views, columns: columns, notes: notes)
                if let i = byTag.firstIndex(where: { $0.tag == tag }) { byTag[i].plans.append(entry) } else { byTag.append((tag, [entry])) }
            }
        }
        for (tag, plans) in byTag {
            var definition = vault.typeDefinition(tag)
            if definition.needsConversion {
                for plan in plans {
                    report.skipped.append((plan.path, "\(definition.path) is a regular note, so #\(tag) can't become a type without your say"))
                }
                continue
            }
            do {
                // Fields first: every plain column the type doesn't declare yet.
                var known = Set(definition.properties.map(\.key))
                let wanted = plans.flatMap(\.columns).filter { column in
                    guard isFieldKey(column.key), !known.contains(column.key) else { return false }
                    known.insert(column.key)
                    return true
                }
                var added: [TypeProperty] = []
                if !wanted.isEmpty {
                    let texts = members(tag).compactMap { try? vault.read($0) }
                    let values = texts.map { Dictionary(NoteText.frontmatterValues($0).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a }) }
                    added = wanted.map { column in field(key: column.key, name: column.name, values: values.compactMap { $0[column.key] }) }
                }
                if !added.isEmpty || definition.isNew {
                    definition.properties += added
                    try vault.save(definition)
                }
                // Then the tabs, merged into the definition's `views:`.
                let text = try vault.read(definition.path)
                let existing = TypeViews.parse(TypeYAML.parse(NoteText.splitFrontmatter(text).0 ?? "")["views"])
                let views = plans.reduce(existing) { merge($0, $1.views) }
                let next = TypeViews.written(views, over: text)
                if next != text {
                    try next.write(to: vault.url(for: definition.path), atomically: true, encoding: .utf8)
                    Vault.wrote(vault.url(for: definition.path))
                }
                for plan in plans {
                    report.converted.append(Converted(path: plan.path, tag: tag, views: plan.views.count,
                                                      fields: added.filter { field in plan.columns.contains { $0.key == field.key } }.count,
                                                      notes: plan.notes))
                }
            } catch {
                for plan in plans { report.skipped.append((plan.path, error.localizedDescription)) }
            }
        }
        return report
    }
}
