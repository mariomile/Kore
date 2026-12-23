import Foundation

/// The titles of the notes an answer links. It keeps where each link leads, so
/// an answer drawn again at every word asks the vault's index once per note.
@MainActor final class ReplyTitles {
    private var paths: [String: String] = [:]

    /// The title of the note `target` names; nil when the vault has none.
    func title(_ target: String, in store: VaultStore) -> String? {
        if let path = paths[target], let note = store.note(at: path) { return note.displayTitle }
        let vault = store.vault
        func find(_ link: String) -> String? { vault.resolve(link: link, waiting: false) }
        guard let path = find(target) ?? AnswerLinks.note(for: target, roots: [vault.root.path], resolve: find) else { return nil }
        paths[target] = path
        return ActivityRuns.name(path, in: store)
    }
}
