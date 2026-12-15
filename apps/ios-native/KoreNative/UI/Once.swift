import Foundation

/// A list worked out once per change of what it reads, not on every draw.
/// Keep it in `@State` and put everything the work reads in the key: building
/// the key is also what has SwiftUI draw again when one of them changes.
/// Arrays, sets and dictionaries that did not change compare at once.
@MainActor
final class Once<Key: Equatable, Value> {
    private var last: (key: Key, value: Value)?

    func callAsFunction(_ key: Key, _ work: () -> Value) -> Value {
        if let last, last.key == key { return last.value }
        let value = work()
        last = (key, value)
        return value
    }
}

/// What a type's rows, before its search, are worked out from.
struct TypeRowsKey: Equatable {
    let type: NoteType, lens: SavedView, values: [String: [String: FrontmatterValue]]
    let source: [NoteSummary]?, notes: Int, tags: [String: [String]]

    @MainActor init(type: NoteType, lens: SavedView, values: [String: [String: FrontmatterValue]], source: TypeSource?, store: VaultStore) {
        (self.type, self.lens, self.values, self.source) = (type, lens, values, source?.notes)
        (notes, tags) = (store.notesVersion, store.noteTags)
    }
}

/// Every note of the type, and the rows its view keeps of them.
struct TypeRows {
    let paths: [String], kept: [TypeRow]
}

extension TypeLens {
    /// The type's notes (or a base's) through the view's filters and sorts.
    @MainActor static func kept(type: NoteType, lens: SavedView, values: [String: [String: FrontmatterValue]], source: TypeSource?, store: VaultStore) -> TypeRows {
        let notes = source?.notes ?? store.notes(ofType: type.key)
        let rows = notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        let kept = source != nil ? rows : sort(filter(rows, lens.filters, match: lens.match, properties: type.properties), lens.sorts, properties: type.properties)
        return TypeRows(paths: notes.map(\.path), kept: kept)
    }
}
