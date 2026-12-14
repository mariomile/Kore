import Foundation

// A type's definition note (`tags/<key>.md`), as Tauri's type editor reads and
// writes it (components/tags/tag-config-*, lib/tags/tag-type-write.ts):
//
// - The marker is `kore: tag` (an old `lore:` is dropped on save).
// - `properties:` is a list of maps, keys written in core's order: name, key,
//   type, options, target, rollup, reverse, formula, default. Each extra only
//   for its kind and only when set.
// - Only the managed keys change: the rest of the frontmatter and the body
//   stay as they were. A missing note is created; a note without the marker
//   gets it (the editor says so first); a note whose frontmatter never closes
//   is refused, never rewritten.

/// One property of a type, as the editor holds it.
struct TypeProperty: Equatable, Identifiable {
    var id = UUID()
    var name: String
    var key: String
    var type: String
    var options: [String] = []
    /// `colors:`, a palette name per option (`{ Active: green }`), kept as
    /// Tauri wrote it so a save from Native never drops it.
    var colors: [String: String] = [:]
    /// relation, relations, person: the folded tag key, empty for any note.
    var target = ""
    /// reverse: the type and the property on it that points here.
    var reverseTag = ""
    var reverseProperty = ""
    /// rollup: a relation here, a property there, and how to fold it.
    var rollupRelation = ""
    var rollupProperty = ""
    var rollupAggregation = "count"
    /// formula: the expression.
    var formula = ""
    /// `default:` as written, kept as is.
    var defaultValue: String?
    /// The key as the definition had it: renaming it is noted on save.
    var storedKey: String?

    static func == (a: Self, b: Self) -> Bool {
        a.name == b.name && a.key == b.key && a.type == b.type && a.options == b.options && a.colors == b.colors && a.target == b.target
            && a.reverseTag == b.reverseTag && a.reverseProperty == b.reverseProperty && a.rollupRelation == b.rollupRelation
            && a.rollupProperty == b.rollupProperty && a.rollupAggregation == b.rollupAggregation && a.formula == b.formula
            && a.defaultValue == b.defaultValue
    }

    var hasOptions: Bool { ["select", "multiselect", "status"].contains(type) }
    var hasTarget: Bool { ["relation", "relations", "person"].contains(type) }
}

enum TypeKinds {
    /// Core's labels (tag-config-drafts.ts PROPERTY_TYPE_LABELS).
    static let labels: [String: String] = [
        "text": "Text", "number": "Number", "checkbox": "Checkbox", "date": "Date", "created": "Created", "updated": "Updated",
        "select": "Select", "multiselect": "Multi-select", "url": "URL", "relation": "Relation", "relations": "Multi-relation",
        "person": "Person", "status": "Status", "files": "Files", "email": "Email", "phone": "Phone", "rating": "Rating",
        "formula": "Formula", "rollup": "Rollup", "reverse": "Reverse relation",
    ]
    /// The grid's first page (QUICK_PROPERTY_TYPES), then "More types".
    static let quick = ["text", "number", "checkbox", "date", "select", "multiselect", "status", "url", "email", "phone", "rating", "files", "relation", "relations", "person"]
    static let more = ["created", "updated", "formula", "rollup", "reverse"]
    static let aggregations = ["count", "empty", "original", "unique", "sum", "average", "min", "max"]

    static func label(_ type: String) -> String { labels[type] ?? type.capitalized }

    static func icon(_ type: String) -> String {
        switch type {
        case "number", "rating": "Hash"
        case "checkbox": "CheckCircle"
        case "date", "created", "updated": "Calendar"
        case "select", "multiselect", "status": "List"
        case "url": "Link"
        case "relation", "relations", "reverse", "person": "WikiLink"
        case "files": "Paperclip"
        default: "Note"
        }
    }
}

/// What the editor opens: the definition's own properties (not those
/// carried over from `extends:`), and whether saving converts a plain note.
struct TypeDefinition: Equatable {
    var tag: String
    var properties: [TypeProperty]
    /// A note at the path without the marker: saving makes it the definition.
    var needsConversion = false
    /// No note at the path yet: saving creates it.
    var isNew = false
    /// `icon:` as stored: an emoji, or `icon:<name>`; nil for none.
    var icon: String?
    /// `extends:`, the tags this one builds on (folded keys, in order).
    var parents: [String] = []

    var path: String { "tags/" + NoteType.fold(tag) + ".md" }
}

enum TypeDefinitionError: Error, Equatable {
    /// The frontmatter opens and never closes: nothing is written.
    case brokenFrontmatter
}

extension TypeDefinition {
    static let keyPattern = try! NSRegularExpression(pattern: #"^[\p{L}\p{N}][\p{L}\p{N}_-]*$"#)

    /// Why a property cannot be saved, or nil.
    static func problem(_ property: TypeProperty, among all: [TypeProperty]) -> String? {
        if property.name.trimmingCharacters(in: .whitespaces).isEmpty { return "Needs a name" }
        let key = property.key
        if key.isEmpty || keyPattern.firstMatch(in: key, range: NSRange(key.startIndex..., in: key)) == nil { return "Key not valid" }
        if NoteField.reserved.contains(key) { return "Key is reserved" }
        if all.filter({ $0.key == key }).count > 1 { return "Key used twice" }
        return nil
    }

    var isValid: Bool { properties.allSatisfy { Self.problem($0, among: properties) == nil } }

    /// Reads the definition of `tag` from `text`, the note at its path (nil:
    /// no note yet).
    static func read(tag: String, text: String?) -> TypeDefinition {
        guard let text else { return TypeDefinition(tag: tag, properties: [], isNew: true) }
        let yaml = NoteText.splitFrontmatter(text.replacingOccurrences(of: "\r\n", with: "\n")).0
        let map = yaml.map(TypeYAML.parse) ?? [:]
        let marker = (map["kore"] as? String) ?? (map["lore"] as? String)
        return TypeDefinition(tag: tag, properties: properties(map["properties"]), needsConversion: marker != "tag", icon: storedIcon(map), parents: storedParents(map))
    }

    static func storedIcon(_ map: [String: Any]) -> String? {
        (map["icon"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// An `extends:` value as core's parseTagExtends reads it: one tag or a
    /// list, `#` dropped, folded, no repeats.
    static func storedParents(_ map: [String: Any]) -> [String] {
        let raw: [Any] = (map["extends"] as? [Any]) ?? (map["extends"] as? String).map { [$0] } ?? []
        var parents: [String] = []
        for entry in raw.compactMap({ $0 as? String }) {
            let name = NoteType.fold(entry.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^#", with: "", options: .regularExpression))
            if !name.isEmpty, !parents.contains(name) { parents.append(name) }
        }
        return parents
    }

    /// The tags `own` may build on: typed tags that are not itself and do
    /// not build on it, directly or further up (that would close a loop).
    /// `builds` maps a tag to the tags it builds on.
    static func parentCandidates(own: String, types: [String], builds: [String: [String]]) -> [String] {
        func buildsOnOwn(_ key: String, seen: Set<String>) -> Bool {
            guard !seen.contains(key) else { return false }
            return (builds[key] ?? []).contains { $0 == own || buildsOnOwn($0, seen: seen.union([key])) }
        }
        return types.filter { $0 != own && !buildsOnOwn($0, seen: []) }
    }

    static func properties(_ value: Any?) -> [TypeProperty] {
        ((value as? [Any]) ?? []).compactMap { item in
            guard let map = item as? [String: Any], let key = string(map["key"]), let type = string(map["type"]) else { return nil }
            var p = TypeProperty(name: string(map["name"]) ?? key, key: key, type: type, storedKey: key)
            p.options = (map["options"] as? [Any])?.compactMap(string) ?? []
            p.colors = ((map["colors"] as? [String: Any]) ?? [:]).compactMapValues(string)
            p.target = NoteType.fold(string(map["target"]) ?? "")
            if let r = map["reverse"] as? [String: Any] {
                p.reverseTag = NoteType.fold(string(r["tag"]) ?? "")
                p.reverseProperty = string(r["property"]) ?? ""
            }
            if let r = map["rollup"] as? [String: Any] {
                p.rollupRelation = string(r["relation"]) ?? ""
                p.rollupProperty = string(r["property"]) ?? ""
                p.rollupAggregation = string(r["aggregation"]) ?? "count"
            }
            if let f = map["formula"] as? [String: Any] { p.formula = string(f["expression"]) ?? "" }
            p.defaultValue = string(map["default"])
            return p
        }
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: s
        case let n as Double: n.rounded() == n && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case let b as Bool: b ? "true" : "false"
        default: nil
        }
    }

    /// The `properties:` block, as core writes it.
    func propertiesBlock() -> [String] {
        guard !properties.isEmpty else { return ["properties: []"] }
        let q = NoteText.quoted
        // Inside `[...]` and `{...}` a comma or bracket ends the value.
        func f(_ s: String) -> String {
            let plain = q(s)
            guard plain == s, s.rangeOfCharacter(from: CharacterSet(charactersIn: ",[]{}\"'")) == nil else {
                return "'" + s.replacingOccurrences(of: "'", with: "''") + "'"
            }
            return s
        }
        var lines = ["properties:"]
        for p in properties {
            lines.append("  - name: " + q(p.name.trimmingCharacters(in: .whitespaces)))
            lines.append("    key: " + q(p.key))
            lines.append("    type: " + p.type)
            if p.hasOptions, !p.options.isEmpty { lines.append("    options: [" + p.options.map(f).joined(separator: ", ") + "]") }
            // Colors follow the options, in their order; one for an option that is gone is dropped.
            let colored = p.hasOptions ? p.options.filter { p.colors[$0] != nil } : []
            if !colored.isEmpty {
                lines.append("    colors: { " + colored.map { f($0) + ": " + f(p.colors[$0]!) }.joined(separator: ", ") + " }")
            }
            if p.hasTarget, !p.target.isEmpty { lines.append("    target: " + q(p.target)) }
            if p.type == "rollup", !p.rollupRelation.isEmpty || !p.rollupProperty.isEmpty {
                lines.append("    rollup: { relation: \(f(p.rollupRelation)), property: \(f(p.rollupProperty)), aggregation: \(p.rollupAggregation) }")
            }
            if p.type == "reverse", !p.reverseTag.isEmpty {
                lines.append("    reverse: { tag: \(f(p.reverseTag)), property: \(f(p.reverseProperty)) }")
            }
            if p.type == "formula", !p.formula.isEmpty { lines.append("    formula: { expression: \(f(p.formula)) }") }
            if let d = p.defaultValue, !d.isEmpty { lines.append("    default: " + q(d)) }
        }
        return lines
    }

    /// `text` with this definition written in: the marker set, `lore:` gone,
    /// `properties:` replaced; every other line kept. Nil text: a new note.
    func written(over text: String?) throws -> String {
        let text = text ?? ""
        if text.hasPrefix("---\n") || text.hasPrefix("---\r\n"), NoteText.splitFrontmatter(text).0 == nil {
            throw TypeDefinitionError.brokenFrontmatter
        }
        let (yaml, body) = NoteText.splitFrontmatter(text)
        var lines = yaml.map { $0.components(separatedBy: "\n") } ?? []
        Self.replace(&lines, key: "lore", with: nil)
        Self.replace(&lines, key: "kore", with: ["kore: tag"], first: true)
        Self.replace(&lines, key: "properties", with: propertiesBlock())
        // Icon and parents are touched only when they changed, so a type's
        // own spelling of them (quoted or not, a block list) is left alone.
        let stored = yaml.map(TypeYAML.parse) ?? [:]
        if Self.storedIcon(stored) != icon {
            Self.replace(&lines, key: "icon", with: icon.map { ["icon: " + NoteText.quoted($0)] })
        }
        if Self.storedParents(stored) != parents {
            Self.replace(&lines, key: "extends", with: parents.isEmpty ? nil : ["extends: [" + parents.joined(separator: ", ") + "]"])
        }
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        return "---\n" + lines.joined(separator: "\n") + "\n---\n" + body
    }

    /// Replaces the top-level `key:` and the lines under it (nil removes it),
    /// in place; a new key goes first or last.
    private static func replace(_ lines: inout [String], key: String, with block: [String]?, first: Bool = false) {
        if let start = lines.firstIndex(where: { $0.hasPrefix(key + ":") }) {
            var end = start + 1
            while end < lines.count, lines[end].first == " " || lines[end].first == "\t" || lines[end].hasPrefix("- ") { end += 1 }
            lines.replaceSubrange(start..<end, with: block ?? [])
        } else if let block {
            if first { lines.insert(contentsOf: block, at: 0) } else { lines += block }
        }
    }
}

extension Vault {
    /// The definition of `type`, read from its note (or empty, to create).
    func typeDefinition(_ tag: String) -> TypeDefinition {
        let definition = TypeDefinition(tag: tag, properties: [])
        return TypeDefinition.read(tag: tag, text: try? String(contentsOf: url(for: definition.path), encoding: .utf8))
    }

    /// Writes `definition` to its note, creating `tags/` and the note if
    /// needed. Throws without writing when the note's frontmatter is broken.
    func save(_ definition: TypeDefinition) throws {
        let target = url(for: definition.path)
        let existing = try? String(contentsOf: target, encoding: .utf8)
        let text = try definition.written(over: existing)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: target, atomically: true, encoding: .utf8)
    }
}

/// A relation's Target and a reverse's Of list only types (Tauri #930): the
/// sidebar's Types, by name, with a stored key that is no longer a type kept
/// at the end so it is never dropped.
struct TypeChoice: Identifiable, Equatable {
    /// The folded key, empty for "Any note".
    let key: String
    let name: String
    let icon: String?
    var id: String { key }

    static func targets(_ types: [NoteType], current: String, anyNote: Bool) -> [TypeChoice] {
        var out = anyNote ? [TypeChoice(key: "", name: "Any note", icon: nil)] : []
        out += types.map { TypeChoice(key: $0.key, name: $0.name, icon: $0.icon) }
        let folded = NoteType.fold(current)
        if !folded.isEmpty, !out.contains(where: { $0.key == folded }) {
            let last = folded.split(separator: "/").last.map(String.init) ?? folded
            out.append(TypeChoice(key: folded, name: last.prefix(1).uppercased() + last.dropFirst(), icon: nil))
        }
        return out
    }
}
