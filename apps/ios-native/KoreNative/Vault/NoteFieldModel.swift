import Foundation

/// One property of a note as the page edits it: what it is called, the kind
/// of value it holds, and the value now. Typed fields come from the note's
/// tags (`tag_types` in the index); any other frontmatter key is a loose
/// field whose kind is read from its value, as Kore's `deriveCollectionPropertySchema`.
struct NoteField: ListedField, Equatable {
    enum Kind: Equatable { case text, number, checkbox, date, select, multiselect, rating, relation, relations }

    let key: String
    let name: String
    let kind: Kind
    let options: [String]
    /// The tag a relation's picker is limited to.
    let target: String?
    var value: FrontmatterValue?
    /// Declared by one of the note's tags: its name and kind belong to the
    /// tag, so the note can clear its value but not rename or drop it.
    var typed: Bool { owner != nil }
    /// The key of the type that declares it.
    var owner: String?
    /// A choice field's option colours, from its type (select-colors.ts).
    var colors: [String: String] = [:]
    var id: String { key }

    /// One glyph per kind, as Kore's `PROPERTY_TYPE_ICONS`.
    var icon: String {
        switch kind {
        case .text: "Pencil"
        case .number: "Hash"
        case .checkbox: "CheckCircle"
        case .date: "Calendar"
        case .select: "SortVertical"
        case .multiselect: "List"
        case .rating: "Star"
        case .relation, .relations: "WikiLink"
        }
    }

    /// The frontmatter key for a name ("Read on" is `read-on`), as core's `propertyKeyForName`.
    static func key(for name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
    }

    /// Keys the page keeps for itself (core's `RESERVED_FRONTMATTER_KEYS`).
    static let reserved: Set<String> = ["id", "title", "aliases", "private", "pinned", "gist", "ignoredContacts", "lore", "properties", "template", "cover", "cover_y", "icon", "kore", "koreCollection", "tags", "up"]

    /// Whether a note can keep a field under `key` (core's `isPropertyKey`).
    static func isKey(_ key: String) -> Bool {
        !reserved.contains(key) && TypeDefinition.keyPattern.firstMatch(in: key, range: NSRange(key.startIndex..., in: key)) != nil
    }

    private static let isoDate = try! NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2}$"#)

    /// The fields of a note: what its typed tags declare, then the loose keys.
    static func fields(values: [(key: String, value: FrontmatterValue)], schemas: [TagSchema]) -> [NoteField] {
        let stored = Dictionary(values.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        var fields: [NoteField] = []
        for (schema, property) in schemas.flatMap({ schema in schema.properties.map { (schema, $0) } }) where !fields.contains(where: { $0.key == property.key }) {
            // A computed field (created, formula…) shows when the file holds a value for it.
            guard let kind = kind(of: property.type) ?? stored[property.key].map(inferred) else { continue }
            fields.append(NoteField(key: property.key, name: property.name, kind: kind, options: property.options, target: property.target, value: stored[property.key], owner: NoteType.fold(schema.tag), colors: property.shownColors))
        }
        for (key, value) in values where !reserved.contains(key) && !fields.contains(where: { $0.key == key }) {
            fields.append(NoteField(key: key, name: key, kind: inferred(value), options: [], target: nil, value: value))
        }
        return fields
    }

    private static func kind(of type: String) -> Kind? {
        switch type {
        case "text", "url", "email", "phone", "files": .text
        case "number": .number
        case "checkbox": .checkbox
        case "date": .date
        case "select", "status": .select
        case "multiselect": .multiselect
        case "rating": .rating
        case "relation", "person": .relation
        case "relations": .relations
        // Created, updated, formula, rollup and reverse are computed, never typed in.
        default: nil
        }
    }

    private static func inferred(_ value: FrontmatterValue) -> Kind {
        switch value {
        case .bool: return .checkbox
        case .number: return .number
        case let .list(items): return items.allSatisfy { $0.hasPrefix("[[") } && !items.isEmpty ? .relations : .multiselect
        case let .string(s):
            let range = NSRange(location: 0, length: (s as NSString).length)
            if isoDate.firstMatch(in: s, range: range) != nil { return .date }
            return s.hasPrefix("[[") && s.hasSuffix("]]") ? .relation : .text
        }
    }

    var isEmpty: Bool {
        guard let value else { return true }
        switch value {
        case let .string(s): return s.isEmpty
        case let .list(items): return items.isEmpty
        default: return false
        }
    }

    /// Nothing to read. A checkbox never counts: unticked is an answer.
    var isBlank: Bool { isEmpty && kind != .checkbox }

    /// The value as a pill or a row shows it.
    var display: String {
        guard let value else { return "" }
        switch kind {
        case .rating:
            guard case let .number(n) = value, n >= 1, n <= 5 else { return value.text }
            return String(repeating: "★", count: Int(n)) + String(repeating: "☆", count: 5 - Int(n))
        case .relation, .relations: return value.items.map(Self.linkLabel).joined(separator: ", ")
        default: return value.text
        }
    }

    /// `[[Target|Alias]]` as the words it shows.
    static func linkLabel(_ raw: String) -> String {
        guard raw.hasPrefix("[["), raw.hasSuffix("]]") else { return raw }
        let inner = String(raw.dropFirst(2).dropLast(2))
        let parts = inner.split(separator: "|", maxSplits: 1)
        return String(parts.last ?? Substring(inner))
    }
}
