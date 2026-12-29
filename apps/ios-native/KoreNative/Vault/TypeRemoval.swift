import Foundation

/// What "Remove type…" asks, on Mac and iPhone: what stays, what goes to
/// Trash, and what else changes. It names only what the vault holds.
struct TypeRemoval: Identifiable, Equatable, Sendable {
    let type: NoteType
    /// Notes that carry the tag themselves, not through a type that builds on it.
    let notes: Int
    /// The types that lose the fields they take from this one, by name.
    var building: [String] = []
    /// The name of the folder its notes live in, when it is on disk.
    var folder: String?
    /// The name of the template its notes start from, when it is on disk.
    var template: String?
    /// The definition's note says something under its title.
    var hasText = false

    var id: String { type.key }

    var title: String { "Remove the \(type.name) type?" }

    /// `connector` is the source on Kore Cloud that writes notes of this type.
    func message(connector: String? = nil) -> String {
        [staying, going, fields, connector.map { "\($0) is on and keeps adding notes with the #\(type.tag) tag." }, places]
            .compactMap(\.self).joined(separator: " ")
    }

    private var staying: String {
        switch notes {
        case 0: "No notes use it."
        case 1: "Your 1 note stays as it is and keeps the #\(type.tag) tag."
        default: "Your \(notes) notes stay as they are and keep the #\(type.tag) tag."
        }
    }

    private var going: String {
        "The type goes to Trash with its \(hasText ? "views, its settings and the text in its note" : "views and settings")."
    }

    private var fields: String? {
        guard !building.isEmpty else { return nil }
        let one = building.count == 1
        let names = one ? building[0] : building.dropLast().joined(separator: ", ") + " and " + building[building.count - 1]
        return "The \(names) \(one ? "type stops" : "types stop") getting properties from it; the values in your notes stay."
    }

    private var places: String? {
        let kept = [folder.map { "the \($0) folder" }, template.map { "the \($0) template" }].compactMap(\.self)
        guard let first = kept.first else { return nil }
        return "T" + first.dropFirst() + (kept.count == 1 ? " stays." : " and \(kept[1]) stay.")
    }
}

/// A type that was removed: what Undo needs to put it back as it was.
struct RemovedType: Sendable {
    let type: NoteType
    /// Where its definition waits, in the vault's trash.
    let trashed: String

    /// Said when Undo can't put it back: the vault has a type there again.
    var stuck: String { "Couldn’t put back the \(type.name) type. Look in the vault’s .trash folder." }
}

extension VaultStore {
    /// What removing `type` would leave and take, as the vault stands now.
    func removal(of type: NoteType) -> TypeRemoval {
        let definition = vault.typeDefinition(type.tag)
        let source = (try? vault.read(type.path)) ?? ""
        let there = { (path: String) in FileManager.default.fileExists(atPath: self.vault.url(for: path).path) }
        let below = Set(types.building(on: type.key))
        return TypeRemoval(
            type: type,
            notes: notes(ofType: type.key, ownOnly: true).count,
            building: type.properties.isEmpty ? [] : types.filter { below.contains($0.key) }.map(\.name),
            folder: type.homeFolder.flatMap { !$0.isEmpty && there($0) ? ($0 as NSString).lastPathComponent : nil },
            template: definition.template.flatMap { there($0) ? (($0 as NSString).lastPathComponent as NSString).deletingPathExtension : nil },
            hasText: TypeRemoval.saysSomething(source))
    }

    /// Moves the type's definition to the vault's trash. Its notes are not
    /// touched: they keep the tag and every value. Its pin waits in the file,
    /// as a folder's does (`shownPins`).
    func remove(_ type: NoteType) async throws -> RemovedType {
        let trashed = try await trash(at: type.path)
        await reloadTypes()
        return RemovedType(type: type, trashed: trashed)
    }

    /// Undo: the definition goes back with its views and settings. False when
    /// the vault has the type again already.
    func putBack(_ removed: RemovedType) async -> Bool {
        guard await restore(removed.trashed, to: removed.type.path) else { return false }
        await reloadTypes()
        return true
    }
}

extension TypeRemoval {
    /// A definition's note holds more than its fields and its title.
    static func saysSomething(_ source: String) -> Bool {
        let lines = NoteText.splitFrontmatter(source).1.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.first?.hasPrefix("# ") == true ? lines.count > 1 : !lines.isEmpty
    }
}
