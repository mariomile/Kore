import Foundation

/// The `.base` file format of Obsidian Bases (packages/core/src/bases/base-file.ts):
/// YAML with a global `filters` tree, named `formulas`, per-property
/// `displayName`s and a list of `views`. Kore reads the file as Obsidian
/// wrote it and edits only the view keys the view bar owns
/// (`BaseFileEdit.swift`), so the file stays Obsidian's.
///
/// Parsing is lenient, like the TS: unknown keys (plugin view options,
/// `columnSize`, `image`) are ignored, and a malformed view or filter node
/// is skipped rather than failing the whole base.

/// A filter tree node: an expression, or `and` / `or` / `not` over nodes.
indirect enum BaseFilter: Equatable, Sendable {
    case expression(String)
    case and([BaseFilter])
    case or([BaseFilter])
    case not([BaseFilter])

    /// `and`, `or` or `not`, as the YAML key names it; nil for an expression.
    var kind: String? {
        switch self {
        case .expression: nil
        case .and: "and"
        case .or: "or"
        case .not: "not"
        }
    }
}

struct BaseSort: Equatable, Sendable {
    /// Property id: `file.mtime`, `note.status`, `formula.age`, or bare `status`.
    var property: String
    var ascending: Bool
}

struct BaseGroupBy: Equatable, Sendable {
    var property: String
    var ascending: Bool
    /// Explicit lane order (kanban plugins' `groupOrder`), when given.
    var order: [String]
}

struct BaseViewDefinition: Equatable, Sendable {
    /// Obsidian view type (`table`, `cards`, `list`, or a plugin's `kanban`, `masonry`...).
    var type: String
    var name: String
    var filters: BaseFilter?
    /// Columns, as property ids, in display order.
    var order: [String]
    var sort: [BaseSort]
    var limit: Int?
    var groupBy: BaseGroupBy?
    /// A timeline view's bar fields (`note.start`) and zoom, as the base wrote them.
    var start: String?
    var end: String?
    var zoom: String?

    static let defaultTable = BaseViewDefinition(type: "table", name: "Table", filters: nil, order: [], sort: [], limit: nil, groupBy: nil)
}

struct BaseDefinition: Equatable, Sendable {
    var filters: BaseFilter?
    /// The `formulas:` section, by name.
    var formulas: [String: String]
    /// Formula names in the order the file lists them (a field list shows them so).
    var formulaNames: [String]
    /// Column labels from `properties.<id>.displayName`.
    var displayNames: [String: String]
    var views: [BaseViewDefinition]
}

/// A `.base` file that is not YAML, or not a mapping at the top; an
/// expression that does not parse; an evaluation that fails.
enum BaseError: Error, Equatable {
    case file(String)
    case syntax(String)
    case evaluation(String)

    var message: String {
        switch self {
        case let .file(m), let .syntax(m), let .evaluation(m): m
        }
    }
}

enum BaseFile {
    /// Whether a graph-relative path or link target names a `.base` file (embeds.ts isBasePath).
    static func isBase(_ path: String) -> Bool {
        let target = (path.split(separator: "#", omittingEmptySubsequences: false).first.map(String.init) ?? path)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return target.lowercased().hasSuffix(".base")
    }

    /// A base's display name: its file name without `.base` (embeds.ts baseDisplayName).
    static func displayName(_ path: String) -> String {
        let name = path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? path
        return name.lowercased().hasSuffix(".base") ? String(name.dropLast(5)) : name
    }

    /// Parses the text of a `.base` file.
    /// - Throws: `BaseError.file` when the text is not a YAML mapping.
    static func parse(_ text: String) throws -> BaseDefinition {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        try checkMapping(normalized)
        let root = TypeYAML.parse(normalized)
        var formulas: [String: String] = [:]
        if let node = root["formulas"] as? [String: Any] {
            for (name, source) in node {
                if let s = source as? String { formulas[name] = s }
                else if let n = source as? Double { formulas[name] = BaseValue.numberText(n, rounded: false) }
            }
        }
        // TypeYAML maps are unordered; the file's own key order names the formulas.
        let listed = topLevelChildKeys(normalized, of: "formulas").filter { formulas[$0] != nil }
        let names = listed + formulas.keys.filter { !listed.contains($0) }.sorted()
        var displayNames: [String: String] = [:]
        if let node = root["properties"] as? [String: Any] {
            for (id, options) in node {
                if let map = options as? [String: Any], let label = map["displayName"] as? String { displayNames[id] = label }
            }
        }
        let views = ((root["views"] as? [Any]) ?? []).enumerated().compactMap { view($1, index: $0) }
        return BaseDefinition(filters: filter(root["filters"]), formulas: formulas, formulaNames: names,
                              displayNames: displayNames, views: views.isEmpty ? [.defaultTable] : views)
    }

    /// The YAML value of one filter node, as `filter(_:)` reads it back.
    static func filter(_ node: Any?) -> BaseFilter? {
        switch node {
        case let s as String:
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            // TypeYAML keeps a YAML null as text; the TS sees no filter there.
            return trimmed.isEmpty || trimmed == "null" || trimmed == "~" ? nil : .expression(s)
        case let b as Bool:
            return .expression(b ? "true" : "false")
        case let n as Double:
            return .expression(BaseValue.numberText(n, rounded: false))
        case let map as [String: Any]:
            for kind in ["and", "or", "not"] {
                guard let items = map[kind] as? [Any] else { continue }
                let nodes = items.compactMap(filter)
                switch kind {
                case "and": return .and(nodes)
                case "or": return .or(nodes)
                default: return .not(nodes)
                }
            }
            return nil
        default:
            return nil
        }
    }

    private static func ascending(_ value: Any?) -> Bool {
        (value as? String)?.lowercased() != "desc"
    }

    private static func sort(_ node: Any?) -> BaseSort? {
        guard let map = node as? [String: Any], let property = map["property"] as? String else { return nil }
        return BaseSort(property: property, ascending: ascending(map["direction"]))
    }

    private static func strings(_ node: Any?) -> [String] {
        // An empty `- ` entry reads as "" here and as null in YAML, which the TS drops.
        ((node as? [Any]) ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let s = value as? String, !s.isEmpty else { return nil }
        return s
    }

    private static func view(_ node: Any, index: Int) -> BaseViewDefinition? {
        guard let map = node as? [String: Any] else { return nil }
        var limit: Int?
        if let n = map["limit"] as? Double, n > 0, n.isFinite { limit = Int(n.rounded(.down)) }
        let name = (map["name"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        return BaseViewDefinition(
            type: (map["type"] as? String) ?? "table",
            name: name ?? "View \(index + 1)",
            filters: filter(map["filters"]),
            order: strings(map["order"]),
            sort: ((map["sort"] as? [Any]) ?? []).compactMap(sort),
            limit: limit,
            groupBy: sort(map["groupBy"]).map { BaseGroupBy(property: $0.property, ascending: $0.ascending, order: strings(map["groupOrder"])) },
            start: nonEmpty(map["start"]), end: nonEmpty(map["end"]), zoom: nonEmpty(map["zoom"])
        )
    }

    /// Throws unless the first content line opens a mapping (`key:` or `{`).
    static func checkMapping(_ text: String) throws {
        guard let first = text.components(separatedBy: "\n").first(where: {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.hasPrefix("#") && t != "---"
        }) else { return }
        let t = first.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("{") { return }
        if t.hasPrefix("- ") || t == "-" || TypeYAML.keyColon(t) == nil {
            throw BaseError.file("a base must be a YAML mapping")
        }
    }

    /// The keys directly under a top-level `key:` block, in file order.
    private static func topLevelChildKeys(_ text: String, of key: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { line in
            guard let c = TypeYAML.keyColon(line), line.first != " " else { return false }
            return TypeYAML.unquote(String(line[..<c]).trimmingCharacters(in: .whitespaces)) == key
        }) else { return [] }
        var keys: [String] = []
        var indent: Int?
        for line in lines[(start + 1)...] {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            let n = line.prefix { $0 == " " }.count
            if n == 0 { break }
            if indent == nil { indent = n }
            guard n == indent, let c = TypeYAML.keyColon(t) else { continue }
            keys.append(TypeYAML.unquote(String(t[..<c]).trimmingCharacters(in: .whitespaces)))
        }
        return keys
    }
}
