import Foundation

/// What Kore has to say of the notes with no links: which note some of them
/// could be linked with, and the names that are linked but have no note yet.
@MainActor
@Observable
final class UnlinkedIdeas {
    struct Idea: Identifiable, Sendable {
        /// The note with no links.
        let note: NoteSummary
        /// "Mentions Harbour", "Mentioned in Harbour", "Similar to Harbour".
        let why: String
        var id: String { note.path }
    }

    private struct Asked: Equatable {
        let map: UUID
        let byMeaning: Bool
    }

    /// The paths of the notes with no links, the last changed first.
    private(set) var lone: [String] = []
    private(set) var ideas: [Idea] = []
    private(set) var missing: (count: Int, first: [MissingName]) = (0, [])
    /// What was looked at to the end: opening the notes again looks for nothing new.
    @ObservationIgnored private var done: Asked?
    /// Notes looked at by meaning, which takes longer than by name.
    private static let shown = 5, comparedByMeaning = 12, names = 40

    /// Looks through the notes `map` has no links for until enough have an idea.
    func load(_ map: VaultMap, in store: VaultStore, byMeaning: Bool) async {
        let asked = Asked(map: map.id, byMeaning: byMeaning)
        guard done != asked else { return }
        let vault = store.vault, summaries = map.unlinked.map { (note: $0, summary: store.note(at: map.notes[$0].path)) }
            .sorted { ($0.summary?.modified ?? .distantPast) > ($1.summary?.modified ?? .distantPast) }
        lone = summaries.map { map.notes[$0.note].path }
        let notes = summaries.filter { !map.notes[$0.note].isPrivate && !map.notes[$0.note].isDay }.compactMap(\.summary)
        let names = await cancellableDetached(priority: .utility) { vault.missingNames(limit: Self.names) }
        guard !Task.isCancelled else { return }
        missing = names
        var found = await cancellableDetached(priority: .utility) { Self.named(notes, in: vault) }
        guard !Task.isCancelled else { return }
        ideas = found
        if byMeaning, found.count < Self.shown {
            let named = Set(found.map(\.id))
            for note in notes.lazy.filter({ !named.contains($0.path) }).prefix(Self.comparedByMeaning) where found.count < Self.shown {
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
        done = asked
    }

    /// The first of `notes` that name another note, or that another names.
    private nonisolated static func named(_ notes: [NoteSummary], in vault: Vault) -> [Idea] {
        var found: [Idea] = []
        for note in notes where found.count < shown {
            guard !Task.isCancelled else { break }
            guard let around = vault.surroundings(of: note.path), !around.center.isPrivate, let idea = vault.namedSuggestions(around: around).first else { continue }
            let why = if case .namedBy = idea.reason { "Mentioned in " } else { "Mentions " }
            found.append(Idea(note: note, why: why + idea.note.note.displayTitle))
        }
        return found
    }
}
