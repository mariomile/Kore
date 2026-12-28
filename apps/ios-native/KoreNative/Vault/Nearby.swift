import Foundation

/// What the Graph shows around one note, read at once off the main thread:
/// the notes by relation, and those a second step away.
struct Nearby: Sendable {
    /// What is shown besides the notes linked with the centre.
    struct Options: Hashable, Sendable {
        /// The notes linked with those on the map.
        var twoSteps = false
        var tags = false
        var daily = false
    }

    let center: LinkedNote
    /// Without the days, unless they are shown.
    let groups: [RelationGroup]
    /// Days linked with the centre and not shown.
    let hiddenDays: Int
    /// The notes linked with each one that has a name on the map; empty unless two steps are shown.
    let further: [String: [LinkedNote]]
    /// The names relations go by in the vault, most used first.
    let relations: [(name: String, count: Int)]
    private let around: Surroundings

    /// The notes there are, on one step.
    var count: Int { Set(groups.flatMap(\.members).compactMap(\.linked?.id)).count }
    /// A note with nothing to draw a line to.
    var isAlone: Bool { groups.isEmpty }

    /// Nil when the vault has no such note.
    init?(of path: String, in vault: Vault, options: Options, style: NearMap.Style) {
        guard let around = vault.surroundings(of: path) else { return nil }
        let all = around.groups
        let days = all.first { $0.kind == .daily }?.members.count ?? 0
        self.around = around
        center = around.center
        groups = options.daily ? all : all.filter { $0.kind != .daily }
        hiddenDays = options.daily ? 0 : days
        let named = options.twoSteps ? NearMap.shown(groups, style).flatMap(\.members).compactMap(\.linked?.id) : []
        further = vault.linkedNotes(with: named).mapValues { options.daily ? $0 : $0.filter { !$0.isDaily } }
        relations = vault.relationCounts()
    }

    func member(_ id: String) -> RelationGroup.Member? { groups.lazy.flatMap(\.members).first { $0.id == id } }

    /// Notes to tie to the centre that one of the two names in its text.
    /// Reads files, so off the main thread.
    func namedSuggestions(in vault: Vault) -> [RelationSuggestion] { vault.namedSuggestions(around: around) }

    /// `named` and then those `similar` in meaning, by path. Reads files too.
    func suggestions(in vault: Vault, similar: [String], after named: [RelationSuggestion]) -> [RelationSuggestion] {
        vault.similarSuggestions(around: around, similar: similar, after: named)
    }

    /// The notes `relation` ties to the centre already, not to be offered again.
    func holds(_ relation: RelationGroup.Written) -> Set<String> {
        Set(groups.flatMap(\.members).filter { member in
            member.written.map { $0.side == relation.side && Relation.key($0.relation) == Relation.key(relation.relation) } == true
        }.map(\.id))
    }
}
