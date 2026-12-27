import CryptoKit
import Foundation

/// A note close to the one at the centre and not linked with it, the reason,
/// and the relation Kore would write.
struct RelationSuggestion: Identifiable, Hashable, Sendable {
    enum Reason: Hashable, Sendable {
        /// The one at the centre names it in its text: the line that does.
        case named(SourceQuote)
        /// It names the one at the centre.
        case namedBy(SourceQuote)
        case similar
    }

    let note: LinkedNote
    let reason: Reason
    /// Nil when neither the types nor the vault say how such notes are tied.
    let relation: RelationGroup.Written?
    var id: String { note.id }
}

extension Vault {
    /// How many suggestions a page shows: a nudge, not a report.
    static let suggestionLimit = 5

    /// Notes to tie to the one `around` is about: those its text names, then
    /// those that name it. Looks through the vault's titles and texts, so
    /// off the main thread.
    func namedSuggestions(around: Surroundings) -> [RelationSuggestion] {
        guard !around.center.isDaily, let text = try? read(around.center.id) else { return [] }
        let reasons = namedNotes(in: text).map { (path: $0.path, reason: RelationSuggestion.Reason.named($0.quote)) }
            + unlinkedMentions(to: around.center.id)
            .filter { UnlinkedMentions.isName($0.targetTitle, in: $0.quote) }
            .map { (path: $0.note.path, reason: .namedBy($0.quote)) }
        return suggestions(around: around, text: text, for: reasons, after: [])
    }

    /// `named` and, in the room it leaves, the notes `similar` to the centre
    /// (paths from search by meaning, best first). Reads files.
    func similarSuggestions(around: Surroundings, similar: [String], after named: [RelationSuggestion]) -> [RelationSuggestion] {
        guard !around.center.isDaily, let text = try? read(around.center.id) else { return named }
        return suggestions(around: around, text: text, for: similar.map { (path: $0, reason: .similar) }, after: named)
    }

    /// Never a private note, a day, one linked already or one the person waved off.
    private func suggestions(around: Surroundings, text: String, for reasons: [(path: String, reason: RelationSuggestion.Reason)],
                             after first: [RelationSuggestion]) -> [RelationSuggestion] {
        let center = around.center.id
        let dismissed = DismissedSuggestions.load(root: root)
        var seen = Set(first.map(\.id)).union([center])
        var found = first
        for (path, reason) in reasons where found.count < Self.suggestionLimit {
            guard around.notes[path] == nil, seen.insert(path).inserted, !dismissed.contains(center, path),
                  let note = linkedNote(path), !note.isPrivate, !note.isDaily else { continue }
            found.append(RelationSuggestion(note: note, reason: reason, relation: proposedRelation(from: around.center, in: text, to: note)))
        }
        return found
    }

    /// The notes `text` names without a link, each with the line that does.
    private func namedNotes(in text: String) -> [(path: String, quote: SourceQuote)] {
        let body = String(NoteText.splitFrontmatter(text).1)
        let words = Set(UnlinkedMentions.words(body))
        guard !words.isEmpty else { return [] }
        let titles = index?.rows("SELECT path, title FROM notes WHERE kind = 'note' AND is_private = 0 AND size >= 0 ORDER BY mtime DESC, path") {
            (path: $0.text(0), title: $0.text(1).trimmingCharacters(in: .whitespacesAndNewlines))
        } ?? []
        var found: [(path: String, quote: SourceQuote)] = []
        for (path, title) in titles where UnlinkedMentions.isWorthFinding(title) && UnlinkedMentions.words(title).allSatisfy(words.contains) {
            guard let place = UnlinkedMentions.occurrence(of: title, in: text) else { continue }
            let quote = QuotedSource(text).quote(ofWordsAt: place)
            guard UnlinkedMentions.isName(title, in: quote) else { continue }
            found.append((path, quote))
            if found.count == Self.suggestionLimit * 2 { break }
        }
        return found
    }

    // MARK: The relation to propose

    /// The property of the centre's type that wants a note of this type and
    /// is empty, or one of the other's type that wants the centre; else the
    /// relation the vault ties two such notes with most.
    private func proposedRelation(from center: LinkedNote, in text: String, to other: LinkedNote) -> RelationGroup.Written? {
        guard let centerType = center.type, let otherType = other.type else { return nil }
        if let key = property(of: text, wanting: otherType) { return .init(relation: key, side: .out) }
        guard let otherText = try? read(other.id) else { return nil }
        if let key = property(of: otherText, wanting: centerType) { return .init(relation: key, side: .in) }
        let out = mostUsedRelation(from: centerType, to: otherType).flatMap { hasRoom(for: $0.name, in: text) ? $0 : nil }
        let into = mostUsedRelation(from: otherType, to: centerType).flatMap { hasRoom(for: $0.name, in: otherText) ? $0 : nil }
        switch (out, into) {
        case let (out?, into?): return out.count >= into.count ? .init(relation: out.name, side: .out) : .init(relation: into.name, side: .in)
        case let (out?, nil): return .init(relation: out.name, side: .out)
        case let (nil, into?): return .init(relation: into.name, side: .in)
        case (nil, nil): return nil
        }
    }

    /// Whether a link can be written under `relation` with nothing lost: it
    /// holds several, or nothing yet, and no text.
    private func hasRoom(for relation: String, in text: String) -> Bool {
        guard !RelationEdit.isReserved(relation), let entries = try? RelationEdit.entries(under: relation, in: text) else { return false }
        return entries.isEmpty || !holdsOne(relation, in: text)
    }

    /// The relation a note's types declare for notes of `type`, when there is room for one.
    private func property(of text: String, wanting type: String) -> String? {
        tagSchemas(for: Self.typedTags(text)).flatMap(\.properties).first { property in
            guard ["relation", "relations", "person"].contains(property.type), let target = property.target, NoteType.fold(target) == "type/" + type || NoteType.fold(target) == type else { return false }
            return hasRoom(for: property.key, in: text)
        }?.key
    }

    /// The name most relations go by from notes of one type to notes of
    /// another. Once is chance; what replaces a note is not a habit.
    private func mostUsedRelation(from source: String, to target: String) -> (name: String, count: Int)? {
        let rows = index?.rows("""
            SELECT b.relation, count(*) FROM tags s CROSS JOIN backlinks b ON b.source_path = s.note_path JOIN tags t ON t.note_path = b.target_path
            WHERE s.tag_key = ? AND s.member = 1 AND t.tag_key = ? AND t.member = 1 AND b.relation IS NOT NULL
            GROUP BY b.relation ORDER BY count(*) DESC, b.relation
            """, [.text("type/" + source), .text("type/" + target)]) { (name: $0.text(0), count: Int($0.int(1))) } ?? []
        return rows.first { $0.count > 1 && !RelationEdit.isReserved($0.name) && !Relation.replaces($0.name) && !Relation.isReplacedBy($0.name) }
    }
}

extension UnlinkedMentions {
    /// A title worth looking for in a text: long enough to mean something,
    /// and not a bare number or date (the CLI's `is_mention_title`).
    static func isWorthFinding(_ title: String) -> Bool { title.count >= 4 && title.contains(where: \.isLetter) }

    /// Whether the line names the note rather than using a common word that
    /// happens to be its title: one word has to be written the same.
    static func isName(_ title: String, in quote: SourceQuote) -> Bool {
        title.contains(where: \.isWhitespace) || quote.text.contains(title)
    }

    /// The words of `text`, folded, to rule a title out without scanning.
    static func words(_ text: String) -> [String] {
        TextRules.fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

/// The pairs of notes the person said not to suggest, in the vault's
/// `.kore.json` so every device agrees. A pair is kept as a fingerprint of
/// its two paths: the file is synced, and a private note's name must not be.
struct DismissedSuggestions: Equatable {
    private var pairs: Set<String>
    private static let fileKey = "graph", listKey = "notSuggested"

    static func load(root: URL) -> DismissedSuggestions {
        DismissedSuggestions(pairs: read((try? ConnectorSettingsStore.readVaultFile(root: root)) ?? [:]))
    }

    func contains(_ one: String, _ other: String) -> Bool { pairs.contains(Self.fingerprint(one, other)) }

    /// Stops suggesting the two notes to each other, or suggests them again.
    static func set(_ dismissed: Bool, _ one: String, _ other: String, root: URL) throws {
        try ConnectorSettingsStore.updateVaultFile(root: root) { file in
            var pairs = read(file)
            if dismissed { pairs.insert(fingerprint(one, other)) } else { pairs.remove(fingerprint(one, other)) }
            var entry = file[fileKey] as? [String: Any] ?? [:]
            entry[listKey] = pairs.isEmpty ? nil : pairs.sorted()
            file[fileKey] = entry.isEmpty ? nil : entry
        }
    }

    private static func read(_ file: [String: Any]) -> Set<String> {
        Set((file[fileKey] as? [String: Any])?[listKey] as? [String] ?? [])
    }

    private static func fingerprint(_ one: String, _ other: String) -> String {
        SHA256.hash(data: Data([one, other].sorted().joined(separator: "\n").precomposedStringWithCanonicalMapping.utf8))
            .prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
