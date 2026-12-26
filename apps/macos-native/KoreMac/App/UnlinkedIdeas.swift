import Foundation

/// What Kore has to say of the notes with no links: which note some of them
/// could be linked with, and the names that are linked but have no note yet.
@MainActor
@Observable
final class UnlinkedIdeas {
    struct Idea: Identifiable, Sendable {
        /// The note with no links.
        let note: NoteSummary
        /// "Mentions Harbour", "Similar to Harbour".
        let why: String
        var id: String { note.path }
    }

    private(set) var ideas: [Idea] = []
    private(set) var missing: (count: Int, first: [MissingName]) = (0, [])
    /// Each note looked at is searched for in every text of the vault.
    private static let shown = 5, lookedAt = 12, names = 40

    /// Looks at the first of `notes`, which come in the order they matter.
    func load(_ notes: [NoteSummary], in vault: Vault, byMeaning: Bool) async {
        missing = await cancellableDetached(priority: .utility) { vault.missingNames(limit: Self.names) }
        var found: [Idea] = [], silent: [NoteSummary] = []
        for note in notes.prefix(Self.lookedAt) where found.count < Self.shown {
            let named = await cancellableDetached(priority: .utility) { () -> String? in
                guard let around = vault.surroundings(of: note.path), !around.center.isPrivate else { return nil }
                return vault.namedSuggestions(around: around).first?.note.note.displayTitle
            }
            guard !Task.isCancelled else { return }
            if let named { found.append(Idea(note: note, why: "Mentions " + named)) } else { silent.append(note) }
        }
        ideas = found
        guard byMeaning else { return }
        for note in silent where found.count < Self.shown {
            guard let near = await SemanticIndex.neighbours(of: note, in: vault, limit: Self.shown) else { return }
            let similar = await cancellableDetached(priority: .utility) { () -> String? in
                guard let around = vault.surroundings(of: note.path), !around.center.isPrivate else { return nil }
                return vault.similarSuggestions(around: around, similar: near, after: []).first?.note.note.displayTitle
            }
            guard !Task.isCancelled else { return }
            if let similar {
                found.append(Idea(note: note, why: "Similar to " + similar))
                ideas = found
            }
        }
    }
}
