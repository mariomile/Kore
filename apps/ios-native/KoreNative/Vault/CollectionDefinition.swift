import Foundation

/// A reusable collection: one selection of notes kept in a note of its own,
/// shown by every ` ```collection ` fence that names it (core's
/// tags/collection-definition.ts, `kore.collection` under `koreCollection`).
struct CollectionDefinition: Equatable, Sendable {
    /// The field that must link to one note.
    struct Relation: Equatable, Sendable {
        var key: String
        var target: String
    }

    /// Alternatives: a note of any of these types is in.
    var tags: [String] = []
    /// When set, a note a type brings must match it too.
    var relation: Relation?
    /// Notes added and taken out by hand, each by its `id`, path or name.
    var include: [String] = []
    var exclude: [String] = []
    /// What a note made in the view starts with.
    var createTag: String?
    var createValues: [String: FrontmatterValue] = [:]

    // MARK: Reading

    /// The definition `source` holds, or nil when it is an ordinary note.
    static func parse(_ source: String) -> CollectionDefinition? {
        let entries = NoteFrontmatter(source).entries
        guard entries.first(where: { $0.key == "koreCollection" })?.value == .bool(true),
              let config = entries.first(where: { $0.key == "kore" })?.value["collection"],
              config["version"] == .number(1), let sources = config["sources"] else { return nil }
        var definition = CollectionDefinition(tags: sources["tags"].texts.map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 },
                                              include: sources["include"].texts, exclude: sources["exclude"].texts)
        if let relation = sources["relation"], let key = relation["key"]?.scalarText, let target = relation["target"]?.scalarText {
            definition.relation = Relation(key: key, target: target)
        }
        if let create = config["create"] {
            definition.createTag = create["tag"]?.scalarText
            for (key, node) in create["properties"].entries { definition.createValues[key] = node.value }
        }
        return definition
    }

    // MARK: Writing

    /// `source` holding this definition: its body, its other fields and what
    /// else is under `kore:` stay as written. Nil when its frontmatter is one
    /// Kore can't change without rewriting it.
    func written(into source: String) -> String? {
        let marked = NoteText.settingProperty(source, key: "koreCollection", value: .bool(true))
        guard let yaml = NoteText.splitFrontmatter(marked).0 else { return nil }
        var lines = yaml.components(separatedBy: "\n")
        if let kore = NoteText.frontmatterBlock(lines, key: "kore") {
            if lines[kore.lowerBound].dropFirst("kore:".count).allSatisfy(\.isWhitespace) {
                // Among what else `kore:` holds, at the indent it is written with.
                let children = kore.dropFirst().filter { !lines[$0].allSatisfy(\.isWhitespace) }
                let indent = children.first.map { Self.indent(lines[$0]) } ?? 2
                guard indent > 0 else { return nil }
                let block = self.lines(indent: indent)
                if let start = children.first(where: { Self.indent(lines[$0]) == indent && lines[$0].dropFirst(indent).hasPrefix("collection:") }) {
                    let end = children.first { $0 > start && Self.indent(lines[$0]) <= indent } ?? kore.upperBound
                    lines.replaceSubrange(start..<end, with: block)
                } else {
                    lines.insert(contentsOf: block, at: kore.upperBound)
                }
            } else {
                // `kore: tag`, or a map on one line: only a lone collection is ours to lay out again.
                guard case .map(let entries)? = NoteFrontmatter(source).entries.first(where: { $0.key == "kore" })?.value,
                      entries.allSatisfy({ $0.key == "collection" }) else { return nil }
                lines.replaceSubrange(kore, with: ["kore:"] + self.lines(indent: 2))
            }
        } else {
            lines += ["kore:"] + self.lines(indent: 2)
        }
        let next = NoteText.replacingFrontmatter(marked, with: lines)
        return next.flatMap(Self.parse) == self ? next : nil
    }

    private static func indent(_ line: String) -> Int { line.prefix { $0 == " " }.count }

    /// `collection:` and what is under it, `indent` spaces in.
    private func lines(indent: Int) -> [String] {
        func list(_ key: String, _ items: [String], at depth: Int) -> [String] {
            let pad = String(repeating: "  ", count: depth)
            return items.isEmpty ? ["\(pad)\(key): []"] : ["\(pad)\(key):"] + items.map { "\(pad)  - \(NoteText.quoted($0))" }
        }
        var out = ["collection:", "  version: 1", "  sources:"] + list("tags", tags, at: 2)
        if let relation {
            out += ["    relation:", "      key: \(NoteText.quoted(relation.key))", "      target: \(NoteText.quoted(relation.target))"]
        }
        out += list("include", include, at: 2) + list("exclude", exclude, at: 2)
        if createTag != nil || !createValues.isEmpty {
            out.append("  create:")
            if let createTag { out.append("    tag: \(NoteText.quoted(createTag))") }
            out.append(createValues.isEmpty ? "    properties: {}" : "    properties:")
            for (key, value) in createValues.sorted(by: { $0.key < $1.key }) {
                switch value {
                case .list(let items): out += list(key, items, at: 3)
                case .string(let text): out.append("      \(key): \(NoteText.quoted(text))")
                case .number, .bool: out.append("      \(key): \(value.text)")
                }
            }
        }
        return out.map { String(repeating: " ", count: indent) + $0 }
    }
}

private extension FrontmatterNode {
    subscript(key: String) -> FrontmatterNode? {
        if case .map(let entries) = self { entries.first { $0.key == key }?.value } else { nil }
    }

    /// The value a note's field would hold; a map is none.
    var value: FrontmatterValue? {
        switch self {
        case .string(let text): .string(text)
        case .number(let number): .number(number)
        case .bool(let flag): .bool(flag)
        case .list(let items): .list(items.compactMap(\.scalarText))
        case .null, .map: nil
        }
    }
}

private extension FrontmatterNode? {
    /// A list's items as words, empty ones left out.
    var texts: [String] {
        guard case .some(.list(let items)) = self else { return [] }
        return items.compactMap { $0.scalarText?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var entries: [(key: String, value: FrontmatterNode)] {
        if case .some(.map(let entries)) = self { entries } else { [] }
    }
}

/// What a fence shows: the notes it picks, the types whose fields they have.
struct CollectionSelection {
    var title: String
    var types: [NoteType] = []
    var notes: [NoteSummary] = []
    /// The note that defines it, and what it says; nil for a type's fence.
    var definition: (note: NoteSummary, rules: CollectionDefinition)?
    /// What the definition names and the vault does not have.
    var missing: [String] = []
    /// The fence names a definition that is not there, or is none.
    var isLost = false

    /// The fields its notes can have, a key two types share once.
    var properties: [SchemaProperty] {
        var keys = Set<String>()
        return types.flatMap(\.properties).filter { keys.insert($0.key).inserted }
    }
}

// MARK: Picking the notes

extension VaultStore {
    /// The notes `fence` shows (`listReusableCollection`), as the index stands.
    func selection(of fence: CollectionFence) -> CollectionSelection {
        switch fence.selection {
        case .tag(let tag):
            let type = self.type(NoteType.fold(tag))
            return CollectionSelection(title: type?.name ?? "#" + tag, types: [type].compactMap { $0 }, notes: notes(ofType: NoteType.fold(tag)))
        case .definition(let reference):
            guard let note = collectionNote(reference), let text = try? vault.read(note.path), let rules = CollectionDefinition.parse(text) else {
                return CollectionSelection(title: Self.bareReference(reference), isLost: true)
            }
            return selection(of: rules, in: note)
        }
    }

    private func selection(of rules: CollectionDefinition, in note: NoteSummary) -> CollectionSelection {
        var missing: [String] = []
        func paths(_ references: [String]) -> [String] {
            references.compactMap { reference in
                if let found = collectionNote(reference) { return found.path }
                missing.append(reference)
                return nil
            }
        }
        var picked: [NoteSummary] = [], seen = Set<String>()
        func add(_ notes: [NoteSummary]) { for note in notes where seen.insert(note.path).inserted { picked.append(note) } }

        let keys = rules.tags.map(NoteType.fold)
        if let relation = rules.relation {
            if let target = collectionNote(relation.target) {
                let linked = notesLinking(to: target.path, by: relation.key)
                add(keys.isEmpty ? linked.compactMap { self.note(at: $0) } : keys.flatMap { notes(ofType: $0).filter { linked.contains($0.path) } })
            } else {
                missing.append(relation.target)
            }
        } else {
            add(keys.flatMap { notes(ofType: $0) })
        }
        add(paths(rules.include).compactMap { self.note(at: $0) })
        let out = Set(paths(rules.exclude))
        picked.removeAll { out.contains($0.path) }

        var types = keys.compactMap { self.type($0) }
        for type in picked.flatMap({ self.types(of: $0.path) }) where !types.contains(where: { $0.key == type.key }) { types.append(type) }
        return CollectionSelection(title: note.displayTitle, types: types, notes: picked, definition: (note, rules), missing: missing)
    }

    /// The note a definition names: by its `id`, or as a link does. An `id`
    /// two notes claim names neither.
    func collectionNote(_ reference: String) -> NoteSummary? {
        let name = Self.bareReference(reference)
        guard !name.isEmpty else { return nil }
        let owners = vault.index?.rowsNow("SELECT path FROM notes WHERE note_id = ? LIMIT 2", [.text(name)]) { $0.text(0) } ?? []
        return owners.isEmpty ? resolve(name) : owners.count == 1 ? note(at: owners[0]) : nil
    }

    /// `[[Target|Alias]]` → `Target`.
    private static func bareReference(_ reference: String) -> String {
        let text = reference.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("[["), text.hasSuffix("]]") else { return text }
        return text.dropFirst(2).dropLast(2).split(separator: "|").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }

    /// The notes whose field `key` holds a link to `target`, or its bare name.
    private func notesLinking(to target: String, by key: String) -> Set<String> {
        let rows = vault.index?.rowsNow("""
            SELECT note_path, value, value_type FROM note_properties
            WHERE key = ? AND (value NOT LIKE '%[[%' OR note_path IN (SELECT source_path FROM backlinks WHERE target_path = ?))
            """, [.text(key), .path(target)]) { (path: $0.text(0), value: $0.text(1), kind: $0.text(2)) } ?? []
        var known: [String: Bool] = [:]
        func names(_ link: String) -> Bool {
            if let answer = known[link] { return answer }
            let answer = collectionNote(link)?.path == target
            known[link] = answer
            return answer
        }
        return Set(rows.filter { row in
            let links = row.kind == "list" ? (try? JSONDecoder().decode([String].self, from: Data(row.value.utf8))) ?? [] : [row.value]
            return links.contains(where: names)
        }.map(\.path))
    }

    // MARK: Changing a definition

    enum CollectionError: LocalizedError {
        case unreadable
        var errorDescription: String? { "The saved view is unavailable or invalid." }
    }

    /// Changes the definition in `note` over what its file holds now.
    func changeCollection(_ note: NoteSummary, _ change: (inout CollectionDefinition) -> Void) throws {
        try vault.change(note.path) { source in
            guard let source, var rules = CollectionDefinition.parse(source) else { throw CollectionError.unreadable }
            change(&rules)
            guard let next = rules.written(into: source) else { throw CollectionError.unreadable }
            return next
        }
        noteChangedOnDisk(note.path)
    }

    /// Adds a note by hand, also when it had been taken out.
    func add(_ path: String, toCollection note: NoteSummary) throws {
        let reference = collectionReference(to: path)
        try changeCollection(note) { rules in
            rules.exclude.removeAll { self.collectionNote($0)?.path == path }
            if !rules.include.contains(where: { self.collectionNote($0)?.path == path }) { rules.include.append(reference) }
        }
    }

    /// Takes a note out of the collection; the note stays.
    func remove(_ path: String, fromCollection note: NoteSummary) throws {
        let reference = collectionReference(to: path)
        try changeCollection(note) { rules in
            rules.include.removeAll { self.collectionNote($0)?.path == path }
            if !rules.exclude.contains(where: { self.collectionNote($0)?.path == path }) { rules.exclude.append(reference) }
        }
    }

    /// What a definition calls the note at `path`: its `id`, which survives a
    /// rename, or its path.
    func collectionReference(to path: String) -> String {
        guard let id = (try? vault.read(path)).flatMap({ NoteFrontmatter($0).id }), collectionNote(id)?.path ?? path == path else { return path }
        return id
    }

    /// A new note with what the collection's notes start with, and `values`
    /// over it; added by hand when that alone would leave it out.
    func newNote(inCollection note: NoteSummary, values: [String: FrontmatterValue] = [:]) throws -> NoteSummary? {
        guard let rules = CollectionDefinition.parse(try vault.read(note.path)) else { throw CollectionError.unreadable }
        let all = rules.createValues.merging(values) { $1 }
        let made: NoteSummary?
        if let tag = rules.createTag, let type = self.type(NoteType.fold(tag)) {
            made = newNote(of: type, values: all)
        } else {
            made = newNote(titled: "Untitled", in: "", values: all, tags: [rules.createTag].compactMap { $0 })
        }
        guard let made else { return nil }
        if !brings(rules, tag: rules.createTag, values: all) { try add(made.path, toCollection: note) }
        return made
    }

    /// Whether a note of `tag` with `values` is in without being added.
    private func brings(_ rules: CollectionDefinition, tag: String?, values: [String: FrontmatterValue]) -> Bool {
        guard !rules.tags.isEmpty || rules.relation != nil else { return false }
        if !rules.tags.isEmpty, !rules.tags.contains(where: { NoteType.fold($0) == tag.map(NoteType.fold) }) { return false }
        guard let relation = rules.relation else { return true }
        guard let target = collectionNote(relation.target) else { return false }
        return values[relation.key]?.items.contains { collectionNote($0)?.path == target.path } == true
    }
}
