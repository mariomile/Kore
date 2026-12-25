import Foundation

/// Names, renames and removes the relations of one note, in the properties
/// of the note each is written in, and says what it did with a way back.
/// The Mac and the iPhone give it the way they change a note's text: through
/// the open editor, else in the file.
@MainActor
struct RelationEditor {
    /// What was written, for the notice, and how to take it back.
    struct Done {
        let notice: String
        let undo: @MainActor () throws -> Void
    }

    let vault: Vault
    let center: String
    /// The name a note goes by, for the notice.
    let title: (String) -> String
    /// Changes the text of the note at a path; does nothing for a note that is
    /// gone, and throws when the text could not be saved.
    let edit: (_ path: String, _ change: @escaping (String) -> String) throws -> Void

    // MARK: What the page asks

    /// Names the relation between the centre and `end`.
    func add(_ relation: RelationGroup.Written, to end: RelationGroup.End) throws -> Done {
        let (saved, replaced) = try write(relation, to: end)
        return done(replaced.map { "Replaced \u{201C}\(Self.cut($0, 20))\u{201D} in the properties of \(quoted(saved.path))" }
            ?? "Saved in the properties of \(quoted(saved.path))", [saved])
    }

    func remove(_ relation: RelationGroup.Written, from end: RelationGroup.End) throws -> Done {
        let saved = try erase(relation, from: end)
        return done("Removed from the properties of \(quoted(saved.path))", [saved])
    }

    /// Gives a relation another name, or turns it around.
    func change(_ old: RelationGroup.Written, to new: RelationGroup.Written, for end: RelationGroup.End) throws -> Done {
        let (added, _) = try write(new, to: end)
        do {
            let removed = try erase(old, from: end)
            return done(removed.path == added.path ? "Saved in the properties of \(quoted(added.path))"
                : "Changed the properties of \(quoted(removed.path, 20)) and \(quoted(added.path, 20))", [added, removed])
        } catch {
            try restore(added)
            throw error
        }
    }

    /// The note a relation already holds when it can hold only one: what a
    /// new one would take the place of.
    func replaced(by relation: RelationGroup.Written) -> String? {
        guard relation.side == .out, let text = try? vault.read(center), vault.holdsOne(relation.relation, in: text) else { return nil }
        return RelationEdit.targets(of: relation.relation, in: text).first.map(name)
    }

    // MARK: Writing

    /// One property as it was and as it was left.
    private struct Saved {
        let path: String
        let relation: String
        let before: String
        let after: String
    }

    /// Where a relation is written, and what its link names.
    private func ends(_ relation: RelationGroup.Written, _ end: RelationGroup.End) throws -> (path: String, link: String, isSame: (String) -> Bool) {
        let target = relation.side == .in ? RelationGroup.End.path(center) : end.target
        guard case .path(let path) = relation.side == .out ? .path(center) : end.target else { throw RelationEdit.Refusal.gone }
        switch target {
        case .path(let note): return (path, vault.wikiLink(to: note), { vault.resolve(link: $0, waiting: false) == note })
        case .name(let name): return (path, "[[\(name)]]", { TextRules.fold($0) == TextRules.fold(name) })
        }
    }

    private func write(_ relation: RelationGroup.Written, to end: RelationGroup.End) throws -> (Saved, replaced: String?) {
        let (path, link, isSame) = try ends(relation, end)
        var replaced: String?
        let saved = try rewrite(path, relation.relation) { text in
            let single = vault.holdsOne(relation.relation, in: text)
            if single { replaced = RelationEdit.targets(of: relation.relation, in: text).first { !isSame($0) } }
            return try RelationEdit.adding(link, under: relation.relation, single: single, in: text, isSame: isSame) ?? text
        }
        return (saved, replaced.map(name))
    }

    private func erase(_ relation: RelationGroup.Written, from end: RelationGroup.End) throws -> Saved {
        let (path, _, isSame) = try ends(relation, end)
        return try rewrite(path, relation.relation) { try RelationEdit.removing(from: relation.relation, in: $0, where: isSame) }
    }

    /// A refusal leaves the text as it is and comes back as the error.
    private func rewrite(_ path: String, _ relation: String, _ change: @escaping (String) throws -> String) throws -> Saved {
        var result: Result<Saved, any Error> = .failure(RelationEdit.Refusal.gone)
        try edit(path) { text in
            result = Result { Saved(path: path, relation: relation, before: text, after: try change(text)) }
            return (try? result.get().after) ?? text
        }
        return try result.get()
    }

    private func done(_ notice: String, _ saved: [Saved]) -> Done {
        Done(notice: notice) { for one in saved.reversed() { try restore(one) } }
    }

    private func restore(_ saved: Saved) throws {
        try edit(saved.path) { now in
            now == saved.after ? saved.before : RelationEdit.restoring(saved.relation, from: saved.before, in: now)
        }
    }

    // MARK: Words

    private func name(_ target: String) -> String {
        vault.resolve(link: target, waiting: false).map(title) ?? (target as NSString).lastPathComponent
    }

    private func quoted(_ path: String, _ length: Int = 26) -> String { "\u{201C}\(Self.cut(title(path), length))\u{201D}" }

    /// A title short enough for a notice of one line.
    private static func cut(_ title: String, _ length: Int) -> String {
        title.count > length ? title.prefix(length - 1).trimmingCharacters(in: .whitespaces) + "\u{2026}" : title
    }
}

private extension RelationGroup.End {
    enum Target {
        case path(String)
        case name(String)
    }

    var target: Target {
        switch self {
        case .note(let linked): .path(linked.id)
        case .missing(let name): .name(name)
        }
    }

    static func path(_ path: String) -> Target { .path(path) }
}

extension RelationEdit {
    /// `now` with `relation`'s property as `before` had it, and everything
    /// else as it is now: the way back once the note was edited again.
    static func restoring(_ relation: String, from before: String, in now: String) -> String {
        let old = storedKey(of: relation, in: before).flatMap { RemovedProperty($0, from: before) }
        guard let key = storedKey(of: relation, in: now) else { return old?.restored(in: now) ?? now }
        guard let old else { return RemovedProperty(key, from: now)?.text ?? now }
        var lines = NoteText.splitFrontmatter(now).0?.components(separatedBy: "\n") ?? []
        guard let block = NoteText.frontmatterBlock(lines, key: key) else { return now }
        lines.replaceSubrange(block, with: old.lines)
        return NoteText.replacingFrontmatter(now, with: lines) ?? now
    }
}

extension Vault {
    /// A `[[link]]` to the note at `path`: its file name (#872), or all of its
    /// path when another note answers to that name.
    func wikiLink(to path: String) -> String {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return resolve(link: name, waiting: false) == path ? "[[\(name)]]" : "[[\((path as NSString).deletingPathExtension)]]"
    }

    /// Whether a type of the note says that `relation` holds one note
    /// (`relation`, `person`). One no type declares can hold many.
    func holdsOne(_ relation: String, in text: String) -> Bool {
        tagSchemas(for: Self.typedTags(text)).flatMap(\.properties)
            .first { Relation.key($0.key) == Relation.key(relation) }
            .map { ["relation", "person"].contains($0.type) } ?? false
    }
}
