import Foundation

/// A type's saved view that search can open by name, or by its type's.
struct ViewHit: NamedPage, Hashable, Identifiable {
    let type: NoteType
    let view: SavedView

    var id: String { type.key + "/" + view.id }
    var title: String { view.name }
    var keywords: [String] { [type.name.lowercased(), type.tag.lowercased()] }

    static func == (one: ViewHit, other: ViewHit) -> Bool { one.id == other.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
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
        let notes = notes(ofType: type.key), vault = vault, properties = type.properties
        return await Task.detached(priority: .userInitiated) {
            let values = vault.frontmatter(of: notes.map(\.path))
            let rows = notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
            return TypeLens.sort(TypeLens.filter(rows, view.filters, match: view.match, properties: properties), view.sorts, properties: properties)
        }.value
    }
}
