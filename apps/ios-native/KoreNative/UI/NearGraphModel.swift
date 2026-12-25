import Foundation
import Observation

/// A page of the Graph around one note, on both apps: what it shows, what the
/// pointer lights, and the notes offered as new relations.
@MainActor @Observable
final class NearGraphModel {
    /// Everything that changes what is read.
    struct Request: Hashable {
        let path: String
        let options: Nearby.Options
        let meaning: Bool
        let revision: Int
    }

    private(set) var near: Nearby?
    /// No note at that path: it was moved or deleted.
    private(set) var isGone = false
    private(set) var suggestions: [RelationSuggestion] = []
    /// What is pointed at, on the map or in the list, lit in both.
    private(set) var lit: Set<String> = []
    private(set) var litGroup: RelationGroup.Kind?
    /// Notes at a second step, on the map and left out of it; nil on one step.
    var steps: (shown: Int, left: Int)?
    /// Groups opened past their first rows.
    var opened: Set<RelationGroup.Kind> = []

    /// Rows a group shows before "Show N more".
    static let rows = 5
    /// Notes asked of search by meaning: some are linked already.
    private static let similarLimit = 12

    /// Shows what was read before the page opened, so its first frame is whole.
    func start(with near: Nearby) { if self.near == nil { self.near = near } }

    /// The links first, then notes named in the text, then similar ones: each
    /// shows as soon as it is known.
    func load(_ request: Request, vault: Vault, style: NearMap.Style) async {
        let near = await cancellableDetached { Nearby(of: request.path, in: vault, options: request.options, style: style) }
        guard !Task.isCancelled else { return }
        isGone = near == nil
        self.near = near
        guard let near else { return }
        let named = await cancellableDetached { near.suggestions(in: vault, similar: []) }
        guard !Task.isCancelled else { return }
        // Later reads keep the similar ones in place until they are found again.
        if suggestions.isEmpty || !request.meaning { suggestions = named }
        guard request.meaning, !near.center.isPrivate else { return }
        let similar = await SemanticIndex.neighbours(of: near.center.note, in: vault, limit: Self.similarLimit) ?? []
        let all = await cancellableDetached { near.suggestions(in: vault, similar: similar) }
        guard !Task.isCancelled else { return }
        suggestions = all
    }

    /// Lights one note, or all of a relation's.
    func light(_ id: String?) {
        let next: Set<String> = id.map { [$0] } ?? []
        guard next != lit else { return }
        lit = next
        litGroup = id.flatMap { id in near?.groups.first { $0.members.contains { $0.id == id } }?.id }
    }

    func light(group: RelationGroup?) {
        lit = Set(group?.members.map(\.id) ?? [])
        litGroup = group?.id
    }

    /// Takes a suggestion away for good, with a way back.
    func dismiss(_ suggestion: RelationSuggestion, vault: Vault) throws -> RelationEditor.Done {
        guard let center = near?.center.id else { throw RelationEdit.Refusal.gone }
        try DismissedSuggestions.set(true, center, suggestion.id, root: vault.root)
        let place = suggestions.firstIndex(of: suggestion)
        suggestions.removeAll { $0 == suggestion }
        return RelationEditor.Done(notice: "Kore won\u{2019}t suggest it again") { [weak self] in
            try DismissedSuggestions.set(false, center, suggestion.id, root: vault.root)
            guard let self, near?.center.id == center, let place else { return }
            suggestions.insert(suggestion, at: min(place, suggestions.count))
        }
    }
}

extension RelationSuggestion {
    /// Why it is offered, under its name.
    var why: String {
        switch reason {
        case .named(let quote): quote.around(24)
        case .similar: "Similar in meaning"
        }
    }
}

private extension SourceQuote {
    /// Its words with at most `length` letters before the name, so a row that is cut keeps the name.
    func around(_ length: Int) -> String {
        var before = "", after = "", isPast = false
        for piece in pieces {
            switch piece {
            case .here(let words): if isPast { after += words } else { after = words; isPast = true }
            case .words(let words): if isPast { after += words } else { before += words }
            }
        }
        let kept = before.suffix(length)
        let start = kept.count < before.count ? "\u{2026}" + kept.drop { !$0.isWhitespace }.drop(while: \.isWhitespace) : String(kept)
        return start + after
    }
}
