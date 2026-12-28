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
        /// How much the map shows, which the second step is read for.
        let style: NearMap.Style
        let meaning: Bool
        let revision: Int
    }

    /// Where a click or a tap on a dot leads.
    enum Destination {
        case center
        case note(String)
        case tag(String)
        /// Notes that have no page, or no dot: their rows in the list.
        case rows([NearRowID])
    }

    private(set) var near: Nearby?
    /// No note at that path: it was moved or deleted.
    private(set) var isGone = false
    private(set) var suggestions: [RelationSuggestion] = []
    /// Search by meaning has not read the notes yet.
    private(set) var isReading = false
    /// What is pointed at, on the map or in the list, lit in both.
    private(set) var lit: Set<String> = []
    private(set) var litGroup: RelationGroup.Kind?
    /// Rows the map just sent to, shown for a moment.
    private(set) var marked: Set<NearRowID> = []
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
    func load(_ request: Request, vault: Vault) async {
        let near = await cancellableDetached { Nearby(of: request.path, in: vault, options: request.options, style: request.style) }
        guard !Task.isCancelled else { return }
        isGone = near == nil
        self.near = near
        guard let near else { return }
        // One just accepted has its place among the relations now.
        suggestions.removeAll { near.member($0.id) != nil }
        let asksMeaning = request.meaning && !near.center.isPrivate
        let named = await cancellableDetached { near.namedSuggestions(in: vault) }
        guard !Task.isCancelled else { return }
        // Later reads keep the similar ones in place until they are found again.
        if suggestions.isEmpty || !asksMeaning { suggestions = named }
        var similar = asksMeaning ? await SemanticIndex.neighbours(of: near.center.note, in: vault, limit: Self.similarLimit) : []
        while similar == nil, await SemanticIndex.shared.status().building, !Task.isCancelled {
            isReading = true
            try? await Task.sleep(for: .seconds(2))
            similar = await SemanticIndex.neighbours(of: near.center.note, in: vault, limit: Self.similarLimit)
        }
        // A newer read says for itself whether it waits.
        guard !Task.isCancelled else { return }
        isReading = false
        guard let similar, !similar.isEmpty else { return suggestions = named }
        let all = await cancellableDetached { near.suggestions(in: vault, similar: similar, after: named) }
        guard !Task.isCancelled else { return }
        suggestions = all
    }

    // MARK: The list

    /// The rows a group shows, the first few until the rest are asked for.
    func shown(_ group: RelationGroup) -> [RelationGroup.Member] {
        // One more than fits is shown: a button would take its place.
        opened.contains(group.id) || group.members.count <= Self.rows + 1 ? group.members : Array(group.members.prefix(Self.rows))
    }

    // MARK: The map

    func destination(of dot: NearMap.Dot, on map: NearMap) -> Destination {
        switch dot.kind {
        case .center: .center
        case .tag: .tag(String(dot.id.dropFirst()))
        case .more:
            .rows((near?.groups ?? []).flatMap { group in
                group.members.filter { map.dot($0.id) == nil }.map { NearRowID(group: group.id, note: $0.id) }
            })
        case .related, .linked, .suggested, .further:
            // A note not made yet has no page: its row says what can be done.
            if near?.member(dot.id).map({ $0.linked == nil }) == true {
                .rows([NearRowID(group: dot.group ?? .link, note: dot.id)])
            } else {
                .note(dot.id)
            }
        }
    }

    /// Opens the groups that hold `rows`, marks them for a moment and, once
    /// they are drawn, scrolls to the first.
    func show(_ rows: [NearRowID], scroll: @escaping (NearRowID) -> Void) {
        guard let first = rows.first else { return }
        opened.formUnion(rows.filter { row in near?.groups.first { $0.id == row.group }.map { group in !shown(group).contains { $0.id == row.note } } == true }.map(\.group))
        let wanted = Set(rows)
        marked = wanted
        Task {
            // A long group draws its rows down to the first marked one.
            try? await Task.sleep(for: .milliseconds(60))
            scroll(first)
            try? await Task.sleep(for: .seconds(2))
            if marked == wanted { marked = [] }
        }
    }

    /// Lights one note, or all of a relation's.
    func light(_ id: String?) {
        light(id.map { [$0] } ?? [], group: id.flatMap { id in near?.groups.first { $0.members.contains { $0.id == id } }?.id })
    }

    func light(group: RelationGroup?) { light(Set(group?.members.map(\.id) ?? []), group: group?.id) }

    /// Lights the notes not linked yet, or none.
    func lightSuggestions(_ isOn: Bool) { light(isOn ? Set(suggestions.map(\.id)) : [], group: nil) }

    private func light(_ ids: Set<String>, group: RelationGroup.Kind?) {
        guard ids != lit else { return }
        lit = ids
        litGroup = group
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

/// A note's row in the list: under two relations it has two.
struct NearRowID: Hashable {
    let group: RelationGroup.Kind
    let note: String
}

extension RelationGroup.Member {
    /// What a relation just made needs said of a note that isn't there yet.
    static let missing = "No note yet"
}

extension NoteSummary {
    /// Said once a link's missing note is made: where it went.
    var createdNotice: String { folder.isEmpty ? "Created \u{201C}\(displayTitle)\u{201D}" : "Created in \((folder as NSString).lastPathComponent)" }
}

extension RelationSuggestion {
    /// Why it is offered, under its name.
    var why: String {
        switch reason {
        case .named(let quote), .namedBy(let quote): quote.around(24)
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
