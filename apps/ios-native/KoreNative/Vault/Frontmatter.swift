import Foundation
import SQLite3

/// A frontmatter value as Kore's YAML writer lays it out: a string, a number,
/// a boolean or a list of strings.
enum FrontmatterValue: Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case list([String])

    /// The words a value reads as: `a, b` for a list, `5` for 5.0.
    var text: String {
        switch self {
        case let .string(s): s
        case let .number(n): n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case let .bool(b): b ? "true" : "false"
        case let .list(items): items.joined(separator: ", ")
        }
    }

    /// The entries of a list value; a lone string is a list of one.
    var items: [String] {
        switch self {
        case let .list(items): items
        case let .string(s): s.isEmpty ? [] : [s]
        default: [text]
        }
    }
}

/// Reading and writing single frontmatter keys, the way `upsertFrontmatter`
/// (packages/core/src/markdown/frontmatter.ts) leaves the block: other keys
/// and comments stay exactly as written, a list is a block list, a value that
/// would read as another type is quoted, a block left empty goes away.
extension NoteText {
    /// Top-level keys of the frontmatter in order, with typed values.
    static func frontmatterValues(_ text: String) -> [(key: String, value: FrontmatterValue)] {
        guard let yaml = splitFrontmatter(text.replacingOccurrences(of: "\r\n", with: "\n")).0 else { return [] }
        var found: [(key: String, value: FrontmatterValue)] = []
        var block: [String]?
        func closeBlock() {
            if let items = block, !found.isEmpty { found[found.count - 1].value = .list(items) }
            block = nil
        }
        for line in yaml.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if line.first == " " || line.first == "\t" || trimmed.hasPrefix("- ") || trimmed == "-" {
                if trimmed.hasPrefix("- "), block != nil || found.last.map({ $0.value == .string("") }) == true {
                    block = (block ?? []) + [unquote(String(trimmed.dropFirst(2)))]
                }
                continue
            }
            closeBlock()
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            found.append((key, scalar(String(line[line.index(after: colon)...]))))
        }
        closeBlock()
        return found
    }

    /// Sets `key` in the frontmatter (nil removes it), in place when it is
    /// already there, at the end otherwise. A note without frontmatter gets one.
    static func settingProperty(_ text: String, key: String, value: FrontmatterValue?) -> String {
        let (yaml, body) = splitFrontmatter(text)
        var lines = yaml.map { $0.components(separatedBy: "\n") } ?? []
        var replacement: [String] = []
        if let value {
            switch value {
            case let .list(items):
                replacement = items.isEmpty ? ["\(key): []"] : ["\(key):"] + items.map { "  - " + quoted($0) }
            case let .string(s): replacement = ["\(key): " + quoted(s)]
            case .number, .bool: replacement = ["\(key): " + value.text]
            }
        }
        if let start = lines.firstIndex(where: { $0.hasPrefix(key + ":") }) {
            var end = start + 1
            while end < lines.count, lines[end].first == " " || lines[end].first == "\t" || lines[end].hasPrefix("- ") { end += 1 }
            lines.replaceSubrange(start..<end, with: replacement)
        } else {
            lines += replacement
        }
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        guard lines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return String(body) }
        return "---\n" + lines.joined(separator: "\n") + "\n---\n" + body
    }

    /// Renames `key` in the frontmatter, its value and place kept.
    static func renamingProperty(_ text: String, from old: String, to new: String) -> String? {
        let (yaml, body) = splitFrontmatter(text)
        guard let yaml else { return nil }
        var lines = String(yaml).components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0.hasPrefix(old + ":") }) else { return nil }
        lines[i] = new + lines[i].dropFirst(old.count)
        return "---\n" + lines.joined(separator: "\n") + "\n---\n" + body
    }

    /// A string as a YAML scalar: plain when it reads back as that string,
    /// double-quoted when a plain one would be read as something else.
    static func quoted(_ s: String) -> String {
        let plainSafe: Bool = {
            guard let first = s.first, s == s.trimmingCharacters(in: .whitespaces) else { return false }
            if "[]{},&*#?|<>=!%@`\"'".contains(first) || s == "-" || s.hasPrefix("- ") || s.hasPrefix(": ") { return false }
            if s.contains(": ") || s.contains(" #") || s.hasSuffix(":") || s.contains("\n") { return false }
            if ["true", "false", "null", "yes", "no", "on", "off", "~"].contains(s.lowercased()) { return false }
            return Double(s) == nil && !s.lowercased().hasPrefix("0x")
        }()
        if plainSafe { return s }
        return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    private static func unquote(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
            return String(s.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\\", with: "\\")
        }
        if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") { return String(s.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'") }
        return s
    }

    private static func scalar(_ raw: String) -> FrontmatterValue {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("\"") || s.hasPrefix("'") { return .string(unquote(s)) }
        if s.hasPrefix("["), s.hasSuffix("]") {
            let inner = String(s.dropFirst().dropLast())
            // `[[Target]]` is a wiki link, not a list.
            if inner.hasPrefix("["), inner.hasSuffix("]") { return .string(s) }
            return .list(inner.split(separator: ",").map { unquote(String($0)) }.filter { !$0.isEmpty })
        }
        switch s.lowercased() {
        case "true": return .bool(true)
        case "false": return .bool(false)
        case "null", "~": return .string("")
        default: break
        }
        if !s.isEmpty, let n = Double(s), n.isFinite, !s.lowercased().hasPrefix("0x") { return .number(n) }
        return .string(s)
    }
}

// MARK: Tag schemas

/// A property a tag declares (`properties:` on its definition note, read from
/// the index's `tag_types`).
struct SchemaProperty: Sendable, Hashable {
    let name: String
    let key: String
    let type: String
    let options: [String]
    let target: String?
    /// Per-option colours (`{ Done: green }`), for select-like kinds.
    var colors: [String: String] = [:]
}

/// What a tag declares: its fields and its icon.
struct TagSchema: Sendable, Equatable {
    let tag: String
    let icon: String?
    let properties: [SchemaProperty]
}

extension Vault {
    /// The schemas of the typed tags among `tags`, in order. A sub-tag with no
    /// definition of its own inherits its nearest defined ancestor's, as core
    /// does. Empty when the vault has no index.
    func tagSchemas(for tags: [String]) -> [TagSchema] {
        guard !tags.isEmpty, let db = openIndex() else { return [] }
        defer { sqlite3_close(db) }
        func fold(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }
        func decode(_ json: String, tag: String) -> TagSchema? {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return nil }
            let props = (object["properties"] as? [[String: Any]] ?? []).compactMap { raw -> SchemaProperty? in
                guard let key = raw["key"] as? String, let type = raw["type"] as? String else { return nil }
                return SchemaProperty(name: raw["name"] as? String ?? key, key: key, type: type, options: raw["options"] as? [String] ?? [], target: raw["target"] as? String,
                                      colors: (raw["colors"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String })
            }
            return TagSchema(tag: tag, icon: object["icon"] as? String, properties: props)
        }
        func lookup(_ key: String) -> String? {
            var stmt: OpaquePointer?
            var sql = "SELECT COALESCE(resolved_json, schema_json) FROM tag_types WHERE tag_key = ?1"
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
                sqlite3_finalize(stmt)
                // An older index has no resolved column.
                sql = "SELECT schema_json FROM tag_types WHERE tag_key = ?1"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { sqlite3_finalize(stmt); return nil }
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, key, -1, Self.transient)
            return sqlite3_step(stmt) == SQLITE_ROW ? Self.text(stmt, 0) : nil
        }
        return tags.compactMap { tag in
            var key = fold(tag)
            while true {
                if let json = lookup(key) { return decode(json, tag: tag) }
                guard let slash = key.lastIndex(of: "/") else { return nil }
                key = String(key[..<slash])
            }
        }
    }
}
