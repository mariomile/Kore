import Foundation

/// A note named under a property of another one: adds it, and takes it out,
/// changing nothing else that is written there.
enum RelationEdit {
    enum Refusal: LocalizedError, Equatable {
        /// The name is one Kore keeps for itself.
        case reserved(String)
        case badName
        /// The property holds more than names and links.
        case notLinks(String)
        /// The note is no longer there.
        case gone

        var errorDescription: String? {
            switch self {
            case .reserved(let name): "Kore already uses \u{201C}\(name)\u{201D}. Pick another name."
            case .badName: "Use only letters, numbers and spaces."
            case .notLinks(let name): "\u{201C}\(name)\u{201D} holds text, not only links. Change it in the note."
            case .gone: "That relation is no longer there."
            }
        }
    }

    /// Names with a job of their own in Kore, on top of `NoteField.reserved`.
    private static let kept: Set<String> = ["type", "date", "created", "updated", "status"]
    private static let reservedKeys = Set(kept.union(NoteField.reserved).map(Relation.key))

    /// Why `name` can't be a relation's; nil when it can.
    static func refusal(of name: String) -> Refusal? {
        let key = NoteField.key(for: name)
        guard !key.isEmpty, name.wholeMatch(of: /[\p{L}\p{N}][\p{L}\p{M}\p{N} _-]*/) != nil else { return .badName }
        return isReserved(name) ? .reserved(name) : nil
    }

    /// Whether Kore keeps the property for itself: never offered as a
    /// relation, even when a note has a link there.
    static func isReserved(_ name: String) -> Bool { reservedKeys.contains(Relation.key(name)) }

    /// The property of `text` that `relation` is written under, whatever its
    /// capitals and dashes, exactly as spelled there.
    static func storedKey(of relation: String, in text: String) -> String? {
        NoteText.frontmatterValues(text).first { Relation.key(unquoted($0.key)) == Relation.key(relation) }?.key
    }

    /// What a relation holds, one entry per link or name, nothing when `text`
    /// has no such property. Throws when it holds more than that, so a text is
    /// never taken for an empty property.
    static func entries(under relation: String, in text: String) throws -> [String] {
        try storedKey(of: relation, in: text).map { try entries(of: $0, in: text) } ?? []
    }

    /// `text` with `link` (`[[Ada]]`) under `relation`: after what is there,
    /// or in its place when the property holds one note (`single`). Nil when
    /// nothing changes. `isSame` tells whether a target already names the note.
    static func adding(_ link: String, under relation: String, single: Bool, in text: String, isSame: (String) -> Bool) throws -> String? {
        let stored = storedKey(of: relation, in: text)
        if isReserved(relation) { throw Refusal.reserved(relation) }
        if stored == nil, let refusal = refusal(of: relation) { throw refusal }
        let key = stored ?? NoteField.key(for: relation)
        let entries = try entries(under: relation, in: text)
        if entries.contains(where: { target($0).map(isSame) == true }) && (!single || entries.count == 1) { return nil }
        let value: FrontmatterValue = single || entries.isEmpty ? .string(link) : .list(entries + [link])
        return NoteText.settingProperty(text, key: key, value: value)
    }

    /// `text` without the links under `relation` that `isSame` picks; the
    /// property goes with its last one.
    static func removing(from relation: String, in text: String, where isSame: (String) -> Bool) throws -> String {
        guard let key = storedKey(of: relation, in: text) else { throw Refusal.gone }
        let entries = try entries(of: key, in: text)
        let left = entries.filter { target($0).map(isSame) != true }
        guard left.count < entries.count else { throw Refusal.gone }
        return NoteText.settingProperty(text, key: key, value: left.isEmpty ? nil : left.count == 1 ? .string(left[0]) : .list(left))
    }

    // MARK: Reading a value

    /// What a property holds, one entry per link or name. A sentence with a
    /// link in it, a nested map and a comment are refused: writing the list
    /// back would lose them.
    private static func entries(of key: String, in text: String) throws -> [String] {
        let refused = Refusal.notLinks(unquoted(key))
        let lines = NoteText.splitFrontmatter(text).0?.components(separatedBy: "\n") ?? []
        guard let block = NoteText.frontmatterBlock(lines, key: key), let value = NoteText.frontmatterValues(text).first(where: { $0.key == key })?.value else { return [] }
        let under = lines[block].dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard under.allSatisfy({ $0.hasPrefix("- ") || $0 == "-" }) else { throw refused }
        return try value.items.flatMap { item -> [String] in
            let links = item.matches(of: anyLink).map { String($0.output) }
            if links.isEmpty { return item.isEmpty ? [] : [item] }
            // `[[A]], [[B]]`, and the `[[[A]], [[B]]]` of a list on one line.
            guard item.replacing(anyLink, with: "").allSatisfy({ " ,[]\"'".contains($0) }) else { throw refused }
            return links
        }
    }

    /// The target of an entry that is a link; nil for a name in plain text.
    static func target(_ entry: String) -> String? {
        guard entry.wholeMatch(of: anyLink) != nil else { return nil }
        let inside = entry.dropFirst(2).dropLast(2)
        return inside.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).first.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func unquoted(_ key: String) -> String { key.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }

    nonisolated(unsafe) private static let anyLink = /\[\[[^\[\]\n]+\]\]/
}
