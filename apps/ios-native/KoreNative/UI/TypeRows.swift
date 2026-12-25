import Foundation

/// What a type's rows, before its search, are worked out from.
struct TypeRowsKey: Equatable {
    let type: NoteType, lens: SavedView, values: [String: [String: FrontmatterValue]]
    let source: [NoteSummary]?, notes: Int, tags: [String: [String]], types: [NoteType], ownOnly: Bool

    @MainActor init(type: NoteType, lens: SavedView, values: [String: [String: FrontmatterValue]], source: TypeSource?, ownOnly: Bool, store: VaultStore) {
        (self.type, self.lens, self.values, self.source) = (type, lens, values, source?.notes)
        (notes, tags, types, self.ownOnly) = (store.notesVersion, store.noteTags, store.types, ownOnly)
    }
}

/// Every note of the type, and the rows its view keeps of them.
struct TypeRows {
    let paths: [String], kept: [TypeRow]
}

extension TypeLens {
    /// The type's notes (or a base's) through the view's filters and sorts.
    @MainActor static func kept(type: NoteType, lens: SavedView, values: [String: [String: FrontmatterValue]], source: TypeSource?, ownOnly: Bool, store: VaultStore) -> TypeRows {
        let notes = source?.notes ?? store.notes(ofType: type.key, ownOnly: ownOnly)
        let rows = notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        let kept = source != nil ? rows : sort(filter(rows, lens.filters, match: lens.match, properties: type.properties), lens.sorts, properties: type.properties)
        return TypeRows(paths: notes.map(\.path), kept: kept)
    }
}
