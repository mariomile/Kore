import Foundation

/// The notes an answer's links lead to, and their titles. It keeps what it
/// found, and what it didn't, until the vault's notes change: an answer drawn
/// again at every word asks the index once per link.
@MainActor final class ReplyTitles {
    private var version = -1
    private var paths: [String: String?] = [:]

    /// The title of the note `target` names; nil when the vault has none.
    func title(_ target: String, in store: VaultStore) -> String? {
        path(target, in: store).map { ActivityRuns.name($0, in: store) }
    }

    /// The note `target` names, by path.
    func path(_ target: String, in store: VaultStore) -> String? {
        if version != store.notesVersion {
            version = store.notesVersion
            paths = [:]
        }
        if let known = paths[target] { return known }
        let vault = store.vault
        func find(_ link: String) -> String? { vault.resolve(link: link, waiting: false) }
        let path = find(target) ?? AnswerLinks.note(for: target, roots: [vault.root.path], resolve: find)
        paths[target] = .some(path)
        return path
    }
}
