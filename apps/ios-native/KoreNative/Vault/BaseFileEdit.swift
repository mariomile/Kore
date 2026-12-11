import Foundation

// Editing a `.base` file's views from Kore's view bar
// (packages/core/src/bases/base-file-edit.ts): layout, sort, grouping,
// filters, columns, and the views themselves (add, rename, move, remove).
// The TS edits the YAML document; here the edit works on the file's lines,
// touching only the view keys it changes, so whatever Kore does not touch
// (formulas, `properties`, plugin options such as `columnOrders`, comments,
// key order) comes back byte for byte and the file stays a base Obsidian
// opens as before. Values are written the way Obsidian writes them
// (`direction: ASC`, `groupBy: { property, direction }` as a block).
// The simple filter-bar rules come from simple-filters.ts.

/// A view's filters as the filter bar shows them.
struct BaseViewFilterState: Equatable, Sendable {
    /// The simple rules the bar edits.
    var filters: [ViewFilter]
    var match: FilterMatch
    /// Rules the bar can't show (a formula, an `or` inside an `and`): kept as
    /// they are on every edit, and always required alongside the bar's rules.
    var advanced: [BaseFilter]
}

enum BaseFileEdit {
    /// One change to one view, as the view bar makes it.
    enum ViewEdit: Sendable {
        /// The Obsidian view type: `table`, `cards`, `list`, or `kanban` (Kore's board).
        case type(String)
        case name(String)
        case sort([BaseSort])
        /// The property to group by (`note.status`), or nil for none.
        case group(String?)
        case filters(BaseViewFilterState)
        /// The visible columns, as property ids, in order.
        case columns([String])
    }

    // MARK: Simple rules (simple-filters.ts)

    private static let reservedNames: Set<String> = ["file", "formula", "this", "note", "today", "now", "true", "false", "null"]

    /// A property reference (`status`, `note.status`, `note["x"]`), or nil for anything else.
    static func propertyOf(_ expression: BaseExpr) -> String? {
        switch expression {
        case let .identifier(name):
            return ["file", "formula", "this", "note", "today", "now"].contains(name) ? nil : name
        case let .member(.identifier("note"), name):
            return name
        case let .index(.identifier("note"), .literal(.string(key))):
            return key
        default:
            return nil
        }
    }

    private static func literalText(_ expression: BaseExpr) -> String? {
        guard case let .literal(value) = expression else { return nil }
        switch value {
        case let .string(s): return s
        case let .number(n): return BaseValue.numberText(n, rounded: false)
        case let .bool(b): return b ? "true" : "false"
        case .null: return nil
        }
    }

    /// One filter-bar rule for a simple comparison, or nil when it isn't one.
    static func filterOf(_ expression: BaseExpr?) -> ViewFilter? {
        guard let expression else { return nil }
        switch expression {
        case let .binary(op, left, right):
            let mapped: ViewFilter.Operator? = switch op {
            case "==": .is
            case ">": .gt
            case "<": .lt
            default: nil
            }
            guard let mapped, let key = propertyOf(left), let text = literalText(right) else { return nil }
            if mapped != .is {
                guard case .literal(.number) = right else { return nil }
            }
            return ViewFilter(key: key, op: mapped, text: text)
        case let .call(.member(object, name), args):
            guard let key = propertyOf(object) else { return nil }
            if name == "isEmpty", args.isEmpty { return ViewFilter(key: key, op: .empty, text: "") }
            if name == "contains", args.count == 1 {
                return literalText(args[0]).map { ViewFilter(key: key, op: .contains, text: $0) }
            }
            return nil
        case let .unary("!", inner):
            if let key = propertyOf(inner) { return ViewFilter(key: key, op: .empty, text: "") }
            guard let nested = filterOf(inner), nested.op == .empty else { return nil }
            return ViewFilter(key: nested.key, op: .notEmpty, text: nested.text)
        default:
            return propertyOf(expression).map { ViewFilter(key: $0, op: .notEmpty, text: "") }
        }
    }

    /// A string as JSON writes it, the literal form the TS uses in expressions.
    private static func json(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20: out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }

    /// A key as a base expression names it: bare when it is an identifier, else `note["..."]`.
    private static func propertyReference(_ key: String) -> String {
        let identifier = key.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil
        return identifier && !reservedNames.contains(key) ? key : "note[\(json(key))]"
    }

    /// A comparison value: a number stays a number, anything else is a quoted string.
    private static func valueLiteral(_ text: String, numeric: Bool) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = jsNumber(trimmed)
        return numeric && !trimmed.isEmpty && n.isFinite ? BaseValue.numberText(n, rounded: false) : json(text)
    }

    /// The base expression for one filter-bar rule; reads back through `filterOf`.
    static func expression(_ filter: ViewFilter) -> String {
        let key = propertyReference(filter.key)
        switch filter.op {
        case .is: return "\(key) == \(valueLiteral(filter.text, numeric: true))"
        case .contains: return "\(key).contains(\(json(filter.text)))"
        case .gt: return "\(key) > \(valueLiteral(filter.text, numeric: true))"
        case .lt: return "\(key) < \(valueLiteral(filter.text, numeric: true))"
        case .empty: return "\(key).isEmpty()"
        case .notEmpty: return "!\(key).isEmpty()"
        }
    }

    private static func simple(_ filter: BaseFilter) -> ViewFilter? {
        guard case let .expression(source) = filter else { return nil }
        return filterOf(try? BaseExpression.parse(source))
    }

    /// Reads a view's own `filters` into the filter bar's rules.
    static func filterState(_ view: BaseViewDefinition) -> BaseViewFilterState {
        guard let node = view.filters else { return BaseViewFilterState(filters: [], match: .all, advanced: []) }
        // `or` of simple rules: the bar's "any" mode.
        if case let .or(items) = node {
            let rules = items.map(simple)
            if rules.allSatisfy({ $0 != nil }) { return BaseViewFilterState(filters: rules.compactMap { $0 }, match: .any, advanced: []) }
            return BaseViewFilterState(filters: [], match: .all, advanced: [node])
        }
        let items: [BaseFilter]
        switch node {
        case let .and(list): items = list
        case .expression: items = [node]
        default: return BaseViewFilterState(filters: [], match: .all, advanced: [node])
        }
        var filters: [ViewFilter] = []
        var advanced: [BaseFilter] = []
        var anyGroup: [ViewFilter]?
        for item in items {
            if let rule = simple(item) {
                filters.append(rule)
                continue
            }
            if case let .or(nestedItems) = item {
                let nested = nestedItems.map(simple)
                if !nested.isEmpty, nested.allSatisfy({ $0 != nil }) {
                    let rules = nested.compactMap { $0 }
                    // Equality picks on one property OR together inside "all"
                    // (the bar's own rule), written as one `or` per property.
                    if rules.allSatisfy({ $0.op == .is && $0.key == rules[0].key }) {
                        filters += rules
                        continue
                    }
                    // One nested `or` of mixed rules is how the bar writes
                    // "any" while keeping advanced rules.
                    if anyGroup == nil {
                        anyGroup = rules
                        continue
                    }
                }
            }
            advanced.append(item)
        }
        if let anyGroup, filters.isEmpty { return BaseViewFilterState(filters: anyGroup, match: .any, advanced: advanced) }
        if let anyGroup { advanced.append(.or(anyGroup.map { .expression(expression($0)) })) }
        return BaseViewFilterState(filters: filters, match: .all, advanced: advanced)
    }

    /// The `filters` value for the bar's rules plus the kept advanced rules, or nil for none.
    static func filtersValue(_ state: BaseViewFilterState) -> BaseFilter? {
        let simple = state.filters.map { BaseFilter.expression(expression($0)) }
        if state.match == .any, !simple.isEmpty {
            let anyOf = BaseFilter.or(simple)
            return state.advanced.isEmpty ? anyOf : .and(state.advanced + [anyOf])
        }
        // "All" ORs the equality picks on one property, as the filter bar does.
        var pickKeys: [String] = []
        var picks: [String: [BaseFilter]] = [:]
        var rest: [BaseFilter] = []
        for filter in state.filters {
            if filter.op == .is {
                if picks[filter.key] == nil { pickKeys.append(filter.key) }
                picks[filter.key, default: []].append(.expression(expression(filter)))
            } else {
                rest.append(.expression(expression(filter)))
            }
        }
        let all = state.advanced + pickKeys.map { key -> BaseFilter in
            let sources = picks[key]!
            return sources.count == 1 ? sources[0] : .or(sources)
        } + rest
        return all.isEmpty ? nil : .and(all)
    }

    // MARK: View edits

    /// Applies one edit to view `index` of the base `text`.
    static func edit(_ text: String, view index: Int, _ edit: ViewEdit) throws -> String {
        var doc = try Doc(text)
        switch edit {
        case let .type(type): try doc.set(view: index, "type", .string(type))
        case let .name(name): try doc.set(view: index, "name", .string(name))
        case let .sort(sorts):
            try doc.set(view: index, "sort", sorts.isEmpty ? nil : .list(sorts.map(sortNode)))
        case let .group(property):
            guard let property else {
                try doc.set(view: index, "groupBy", nil)
                try doc.set(view: index, "groupOrder", nil)
                break
            }
            // Same property: keep its direction and lane order.
            if let current = try doc.map(view: index)["groupBy"] as? [String: Any], current["property"] as? String == property {
                return text
            }
            try doc.set(view: index, "groupBy", .map([("property", .string(property)), ("direction", .raw("ASC"))]))
            try doc.set(view: index, "groupOrder", nil)
        case let .filters(state):
            try doc.set(view: index, "filters", filtersValue(state).map(filterNode))
        case let .columns(order):
            try doc.set(view: index, "order", order.isEmpty ? nil : .list(order.map(YNode.string)))
        }
        return doc.text
    }

    /// Appends a view; it starts from `from`'s columns, sort and grouping when given.
    static func addView(_ text: String, type: String, name: String, from: BaseViewDefinition? = nil) throws -> String {
        var doc = try Doc(text)
        var pairs: [(String, YNode)] = [("type", .string(type)), ("name", .string(name))]
        if let from {
            if !from.order.isEmpty { pairs.append(("order", .list(from.order.map(YNode.string)))) }
            if let group = from.groupBy {
                pairs.append(("groupBy", .map([("property", .string(group.property)), ("direction", .raw(group.ascending ? "ASC" : "DESC"))])))
            }
            if !from.sort.isEmpty { pairs.append(("sort", .list(from.sort.map(sortNode)))) }
        }
        try doc.append(view: .map(pairs))
        return doc.text
    }

    /// Removes view `index`; the last view of a base can't be removed.
    static func removeView(_ text: String, at index: Int) throws -> String {
        var doc = try Doc(text)
        try doc.remove(view: index)
        return doc.text
    }

    /// Moves view `from` to position `to`.
    static func moveView(_ text: String, from: Int, to: Int) throws -> String {
        var doc = try Doc(text)
        try doc.move(view: from, to: to)
        return doc.text
    }

    /// A view name not taken yet: `Board`, then `Board 2`, `Board 3`...
    static func freeName(_ views: [BaseViewDefinition], _ wanted: String) -> String {
        let taken = Set(views.map(\.name))
        if !taken.contains(wanted) { return wanted }
        var suffix = 2
        while taken.contains("\(wanted) \(suffix)") { suffix += 1 }
        return "\(wanted) \(suffix)"
    }

    private static func sortNode(_ sort: BaseSort) -> YNode {
        .map([("property", .string(sort.property)), ("direction", .raw(sort.ascending ? "ASC" : "DESC"))])
    }

    /// The YAML value of a filter tree node, as `BaseFile.filter` reads it back.
    private static func filterNode(_ filter: BaseFilter) -> YNode {
        switch filter {
        case let .expression(source): .string(source)
        case let .and(items): .map([("and", .list(items.map(filterNode)))])
        case let .or(items): .map([("or", .list(items.map(filterNode)))])
        case let .not(items): .map([("not", .list(items.map(filterNode)))])
        }
    }
}

// MARK: Line-level YAML

/// A YAML value to write: a scalar already in its written form, a list, or a map.
private indirect enum YNode {
    case raw(String)
    case list([YNode])
    case map([(String, YNode)])

    static func string(_ s: String) -> YNode { .raw(yamlString(s)) }

    /// A string as a YAML scalar that reads back as the same string, plain
    /// when it can be; single-quoted when it holds a quote or a backslash.
    static func yamlString(_ s: String) -> String {
        let plain: Bool = {
            guard let first = s.first, s == s.trimmingCharacters(in: .whitespaces) else { return false }
            if "[]{},&*#?|<>=!%@`\"'".contains(first) || s == "-" || s.hasPrefix("- ") { return false }
            if s.contains(": ") || s.contains(" #") || s.hasSuffix(":") || s.contains("\n") || s.contains("\t") { return false }
            if ["true", "false", "null", "yes", "no", "on", "off", "~"].contains(s.lowercased()) { return false }
            return Double(s) == nil && !s.lowercased().hasPrefix("0x")
        }()
        if plain { return s }
        if s.contains("\"") || s.contains("\\") { return "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }
        return "\"" + s.replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    /// `key: value` lines at `indent`.
    func lines(key: String, indent: Int) -> [String] {
        let pad = String(repeating: " ", count: indent)
        switch self {
        case let .raw(s): return ["\(pad)\(key): \(s)"]
        case let .list(items): return items.isEmpty ? ["\(pad)\(key): []"] : ["\(pad)\(key):"] + Self.items(items, indent: indent + 2)
        case let .map(pairs):
            return pairs.isEmpty ? ["\(pad)\(key): {}"] : ["\(pad)\(key):"] + pairs.flatMap { $1.lines(key: $0, indent: indent + 2) }
        }
    }

    /// `- item` lines at `indent`.
    static func items(_ items: [YNode], indent: Int) -> [String] {
        let pad = String(repeating: " ", count: indent)
        return items.flatMap { item -> [String] in
            var lines: [String]
            switch item {
            case let .raw(s): return ["\(pad)- \(s)"]
            case let .list(inner): lines = Self.items(inner, indent: indent + 2)
            case let .map(pairs): lines = pairs.flatMap { $1.lines(key: $0, indent: indent + 2) }
            }
            guard !lines.isEmpty else { return ["\(pad)- {}"] }
            lines[0] = pad + "- " + lines[0].dropFirst(indent + 2)
            return lines
        }
    }
}

private func indentOf(_ line: String) -> Int { line.prefix { $0 == " " }.count }
private func isBlank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).isEmpty }
private func isComment(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
private func isDash(_ line: String) -> Bool {
    let t = line.trimmingCharacters(in: .whitespaces)
    return t == "-" || t.hasPrefix("- ")
}

/// A `.base` file as lines, with the `views:` sequence located and its
/// items edited in place.
private struct Doc {
    var lines: [String]

    init(_ text: String) throws {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        try BaseFile.checkMapping(normalized)
        if normalized.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
            throw BaseError.file("a base written as a flow mapping can't be edited")
        }
        lines = normalized.components(separatedBy: "\n")
        while let last = lines.last, isBlank(last) { lines.removeLast() }
    }

    var text: String { lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n" }

    private func topKey(_ name: String) -> Int? {
        lines.firstIndex { line in
            guard indentOf(line) == 0, !isComment(line), let c = TypeYAML.keyColon(line) else { return false }
            return TypeYAML.unquote(String(line[..<c]).trimmingCharacters(in: .whitespaces)) == name
        }
    }

    private func blockEnd(after start: Int) -> Int {
        var end = start + 1
        while end < lines.count, isBlank(lines[end]) || indentOf(lines[end]) > 0 || lines[end].hasPrefix("-") { end += 1 }
        while end > start + 1, isBlank(lines[end - 1]) { end -= 1 }
        return end
    }

    private struct Views {
        let indent: Int
        /// Each item's lines, its leading comments included, and its `- ` line.
        let items: [(range: Range<Int>, dash: Int)]
        let end: Int
    }

    /// The `views` sequence, created with one table when the file has none.
    private mutating func views() -> Views {
        let defaultItem = YNode.items([.map([("type", .raw("table")), ("name", .raw("Table"))])], indent: 2)
        guard let start = topKey("views") else {
            lines += ["views:"] + defaultItem
            return views()
        }
        let end = blockEnd(after: start)
        let line = lines[start]
        let inline = String(line[line.index(after: TypeYAML.keyColon(line)!)...]).trimmingCharacters(in: .whitespaces)
        let firstDash = (start + 1 ..< end).first { !isComment(lines[$0]) && isDash(lines[$0]) }
        if !inline.isEmpty || firstDash == nil {
            // A flow list (`views: [...]`) or no list at all: rewritten as a block.
            var block = defaultItem
            if inline.hasPrefix("["), inline.hasSuffix("]") {
                let parts = TypeYAML.split(String(inline.dropFirst().dropLast()))
                if !parts.isEmpty {
                    block = parts.flatMap { part -> [String] in
                        guard part.hasPrefix("{"), part.hasSuffix("}") else { return ["  - " + part] }
                        let pairs = TypeYAML.split(String(part.dropFirst().dropLast())).compactMap { pair -> (String, YNode)? in
                            guard let c = TypeYAML.keyColon(pair) else { return nil }
                            return (String(pair[..<c]).trimmingCharacters(in: .whitespaces),
                                    .raw(String(pair[pair.index(after: c)...]).trimmingCharacters(in: .whitespaces)))
                        }
                        return YNode.items([.map(pairs)], indent: 2)
                    }
                }
            }
            lines.replaceSubrange(start ..< end, with: ["views:"] + block)
            return views()
        }
        let indent = indentOf(lines[firstDash!])
        let dashes = (start + 1 ..< end).filter { indentOf(lines[$0]) == indent && isDash(lines[$0]) }
        var starts: [Int] = []
        for (k, dash) in dashes.enumerated() {
            var s = dash
            let floor = k == 0 ? start + 1 : dashes[k - 1] + 1
            while s - 1 >= floor, isComment(lines[s - 1]), indentOf(lines[s - 1]) >= indent { s -= 1 }
            starts.append(s)
        }
        let items = dashes.indices.map { k in (range: starts[k] ..< (k + 1 < starts.count ? starts[k + 1] : end), dash: dashes[k]) }
        return Views(indent: indent, items: items, end: end)
    }

    /// The item's `- ` line made a map's first key line: its prefix and the
    /// column its keys start at. A flow map item is rewritten as a block first.
    private mutating func mapItem(_ index: Int) throws -> (dash: Int, end: Int, prefix: String, inner: Int) {
        let all = views()
        guard all.items.indices.contains(index) else { throw BaseError.file("the base has no view \(index + 1)") }
        let item = all.items[index]
        let line = lines[item.dash]
        let afterDash = line.index(line.startIndex, offsetBy: all.indent + 1)
        let spaces = line[afterDash...].prefix { $0 == " " }.count
        let inner = all.indent + 1 + spaces
        let rest = String(line.dropFirst(inner)).trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("{"), rest.hasSuffix("}") {
            let pairs = TypeYAML.split(String(rest.dropFirst().dropLast())).compactMap { pair -> (String, YNode)? in
                guard let c = TypeYAML.keyColon(pair) else { return nil }
                return (String(pair[..<c]).trimmingCharacters(in: .whitespaces), .raw(String(pair[pair.index(after: c)...]).trimmingCharacters(in: .whitespaces)))
            }
            guard !pairs.isEmpty else {
                lines[item.dash] = String(repeating: " ", count: all.indent) + "- {}"
                throw BaseError.file("the base has no view \(index + 1)")
            }
            lines.replaceSubrange(item.dash ... item.dash, with: YNode.items([.map(pairs)], indent: all.indent))
            return try mapItem(index)
        }
        guard rest.isEmpty || TypeYAML.keyColon(rest) != nil else { throw BaseError.file("the base has no view \(index + 1)") }
        let prefix = String(line.prefix(inner))
        return (item.dash, item.range.upperBound, prefix, rest.isEmpty ? (item.dash + 1 < item.range.upperBound ? indentOf(lines[item.dash + 1]) : inner) : inner)
    }

    /// The key lines of an item: `(line, end)` for each key, `end` past its value.
    private func keys(dash: Int, end: Int, inner: Int) -> [(name: String, line: Int, end: Int)] {
        var found: [(name: String, line: Int, end: Int)] = []
        var i = dash
        while i < end {
            let line = lines[i]
            let content = i == dash ? String(line.dropFirst(inner)) : String(line.dropFirst(min(inner, indentOf(line))))
            let isKeyLine = (i == dash || (indentOf(line) == inner && !isDash(line) && !isComment(line)))
            guard isKeyLine, let c = TypeYAML.keyColon(content) else { i += 1; continue }
            let name = TypeYAML.unquote(String(content[..<c]).trimmingCharacters(in: .whitespaces))
            let emptyValue = String(content[content.index(after: c)...]).trimmingCharacters(in: .whitespaces).isEmpty
            var j = i + 1
            while j < end {
                let next = lines[j]
                if isBlank(next) || indentOf(next) > inner || (emptyValue && indentOf(next) == inner && isDash(next)) { j += 1 } else { break }
            }
            while j > i + 1, isBlank(lines[j - 1]) { j -= 1 }
            found.append((name, i, j))
            i = j
        }
        return found
    }

    /// The view's keys as TypeYAML reads them.
    mutating func map(view index: Int) throws -> [String: Any] {
        let item = try mapItem(index)
        let body = lines[item.dash ..< item.end].enumerated().map { offset, line -> String in
            if offset == 0 { return String(line.dropFirst(item.inner)) }
            return String(line.dropFirst(min(item.inner, indentOf(line))))
        }
        return TypeYAML.parse(body.joined(separator: "\n"))
    }

    /// Sets (or, with nil, removes) one key of view `index`, in place when the
    /// view has it, at the end of the view otherwise.
    mutating func set(view index: Int, _ key: String, _ value: YNode?) throws {
        let item = try mapItem(index)
        let found = keys(dash: item.dash, end: item.end, inner: item.inner).first { $0.name == key }
        guard let value else {
            guard let found else { return }
            lines.removeSubrange(found.line ..< found.end)
            guard found.line == item.dash else { return }
            // The first key went: the next one moves onto the `- ` line.
            let remaining = item.end - (found.end - found.line)
            if let next = (item.dash ..< remaining).first(where: { !isBlank(lines[$0]) && !isComment(lines[$0]) && indentOf(lines[$0]) == item.inner }) {
                lines[next] = item.prefix + lines[next].dropFirst(item.inner)
            } else {
                lines.insert(String(repeating: " ", count: indentOf(item.prefix)) + "- {}", at: item.dash)
            }
            return
        }
        var rendered = value.lines(key: key, indent: item.inner)
        if let found {
            if found.line == item.dash { rendered[0] = item.prefix + rendered[0].dropFirst(item.inner) }
            lines.replaceSubrange(found.line ..< found.end, with: rendered)
        } else {
            var at = item.end
            while at > item.dash + 1, isBlank(lines[at - 1]) { at -= 1 }
            lines.insert(contentsOf: rendered, at: at)
        }
    }

    mutating func append(view: YNode) throws {
        let all = views()
        lines.insert(contentsOf: YNode.items([view], indent: all.indent), at: all.end)
    }

    mutating func remove(view index: Int) throws {
        let all = views()
        guard all.items.count > 1 else { throw BaseError.file("a base keeps at least one view") }
        guard all.items.indices.contains(index) else { return }
        lines.removeSubrange(all.items[index].range)
    }

    mutating func move(view from: Int, to: Int) throws {
        let all = views()
        guard all.items.indices.contains(from) else { throw BaseError.file("the base has no view \(from + 1)") }
        var blocks = all.items.map { Array(lines[$0.range]) }
        // Every block ends on its content, so moving one never strands a blank line.
        blocks = blocks.map { block in
            var b = block
            while b.count > 1, let last = b.last, isBlank(last) { b.removeLast() }
            return b
        }
        let moved = blocks.remove(at: from)
        blocks.insert(moved, at: max(0, min(to, blocks.count)))
        lines.replaceSubrange(all.items.first!.range.lowerBound ..< all.end, with: blocks.flatMap { $0 })
    }
}
