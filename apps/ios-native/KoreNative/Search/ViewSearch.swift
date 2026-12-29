import Foundation

/// A type's saved view that search can open by name, or by its type's.
struct ViewHit: NamedPage, Hashable, Identifiable {
    let type: NoteType
    let view: SavedView

    var id: String { type.key + "/" + view.id }
    var title: String { view.name }
    var keywords: [String] { [type.name.lowercased(), type.tag.lowercased()] }
}

extension Sequence where Element == NoteType {
    /// The saved views `words` name, best first.
    func views(named words: String) -> [ViewHit] {
        flatMap { type in type.views.map { ViewHit(type: type, view: $0) } }.named(by: words)
    }
}

extension VaultStore {
    /// The notes `view` keeps of `type`, in its order, with their fields.
    func rows(of type: NoteType, in view: SavedView) async -> [TypeRow] {
        let properties = type.properties
        return await reading(type) { rows in
            TypeLens.sort(TypeLens.filter(rows, view.filters, match: view.match, properties: properties), view.sorts, properties: properties)
        }
    }

    /// What `work` makes of the type's notes with their fields, off the main thread.
    func reading<Result: Sendable>(_ type: NoteType, _ work: @escaping @Sendable ([TypeRow]) -> Result) async -> Result {
        let notes = notes(ofType: type.key), vault = vault
        return await Task.detached(priority: .userInitiated) {
            let values = vault.frontmatter(of: notes.map(\.path))
            return work(notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) })
        }.value
    }
}
