import Foundation

// What a note gets when it joins a type through Kore (core's
// tags/starting-values.ts and indexing/starting-values.ts, desktop's
// create-collection-note.ts): each field's starting value, a `created` stamp,
// and for a new note the type's template. A tag typed into the text by hand
// stamps nothing, and a value the note already has is never moved.

/// The fields a note joining a type starts with, in the definition's order.
typealias StartingFields = [(key: String, value: FrontmatterValue)]

extension StartingValue {
    /// The value `property` starts with now, nil when it declares none or one
    /// its type can't hold (propertyStartingValue). `next` gives the next free
    /// number of a key.
    static func value(of property: TypeProperty, at now: Date, next: (String) -> Double?) -> FrontmatterValue? {
        if property.type == "created" { return .string(NoteTemplates.isoDay(now)) }
        guard let declared = property.defaultValue, let stored = stored(declared, type: property.type, options: property.options) else { return nil }
        // An option named `today` is a fixed value, not a date.
        switch property.hasOptions ? .fixed : kind(stored) {
        case .none: return nil
        case .today: return .string(NoteTemplates.isoDay(now))
        case .now: return .string(NoteTemplates.moment(now, "YYYY-MM-DD HH:mm"))
        case .nextNumber: return next(property.key).map(FrontmatterValue.number)
        case .fixed:
            switch property.type {
            case "number", "rating": return Double(stored).map(FrontmatterValue.number)
            case "checkbox": return .bool(stored == "true")
            case "multiselect": return .list([stored])
            default: return .string(stored)
            }
        }
    }
}

extension Vault {
    /// The fields a note joining `tag` starts with. `members` are the notes of
    /// the type and of the tags nested under it, read only when a field takes
    /// the next number; nil finds them.
    func startingFields(for tag: String, members: [String]? = nil, at now: Date = .now) -> StartingFields {
        var highest: [String: Double]?
        func next(_ key: String) -> Double? {
            if highest == nil { highest = highestNumbers(in: members ?? self.members(of: tag)) }
            return ((highest?[key]).map { $0.rounded(.down) } ?? 0) + 1
        }
        return inheritedProperties(tag, seen: []).compactMap { property in
            StartingValue.value(of: property, at: now, next: next).map { (property.key, $0) }
        }
    }

    /// The type's own fields, then those of the tags it builds on.
    private func inheritedProperties(_ tag: String, seen: Set<String>) -> [TypeProperty] {
        let key = NoteType.fold(tag)
        guard !seen.contains(key) else { return [] }
        let definition = typeDefinition(tag)
        guard !definition.isNew, !definition.needsConversion else { return [] }
        var own = definition.properties
        for parent in definition.parents {
            own += inheritedProperties(parent, seen: seen.union([key])).filter { property in !own.contains { $0.key == property.key } }
        }
        return own
    }

    private func members(of tag: String) -> [String] {
        let key = NoteType.fold(tag)
        return frontmatterTags(of: notePaths()).filter { $0.value.contains { $0 == key || $0.hasPrefix(key + "/") } }.map(\.key)
    }

    private func highestNumbers(in paths: [String]) -> [String: Double] {
        var highest: [String: Double] = [:]
        for path in paths {
            guard let text = try? read(path) else { continue }
            for case let (key, .number(n)) in NoteText.frontmatterValues(text) { highest[key] = max(highest[key] ?? n, n) }
        }
        return highest
    }

    /// The body a new note of `type` titled `title` starts from: its template
    /// with the placeholders expanded, without the template's own title and
    /// properties; empty when the type names none or it is gone
    /// (bodyForCollectionCreate).
    func startingBody(of type: NoteType, titled title: String) -> String {
        guard let template = typeDefinition(type.tag).template, NoteTemplates.isTemplate(template, in: self), let source = try? read(template) else { return "" }
        let body = NoteTemplates.expand(NoteTemplates.body(source), NoteTemplates.values(title: title, root: root))
        return body.replacingOccurrences(of: #"^\s*#([ \t][^\n]*)?(\n|$)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension NoteText {
    /// `text` typed as `tag`, with the starting fields it does not have yet;
    /// nil when it already carries the tag.
    static func joining(_ text: String, tag: String, fields: StartingFields) -> String? {
        guard let tagged = addingTag(text, tag: tag) else { return nil }
        let present = Set(frontmatterValues(tagged).map(\.key))
        return fields.filter { !present.contains($0.key) }.reduce(tagged) { settingProperty($0, key: $1.key, value: $1.value) }
    }
}
