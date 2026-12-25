import Foundation

/// One way to tie the centre to a note, as the picker lists it.
struct RelationChoice: Identifiable, Equatable {
    let section: String
    let title: String
    /// How many links go by it already; nil for a new name.
    let count: Int?
    let written: RelationGroup.Written
    var id: String { "\(written.side):\(written.relation)" }

    /// The relations of the vault that `query` finds, from both sides, then
    /// the typed name as a new one. Nothing when the name can't be one.
    static func matching(_ query: String, used: [(name: String, count: Int)], center: String) -> [RelationChoice] {
        let typed = query.trimmingCharacters(in: .whitespaces)
        guard refusal(of: typed, used: used) == nil else { return [] }
        let short = center.count > 22 ? center.prefix(21).trimmingCharacters(in: .whitespaces) + "\u{2026}" : center
        func choice(_ name: String, _ side: RelationSide, _ section: String, new: Bool = false, count: Int? = nil) -> RelationChoice {
            let label = Relation.label(name, side)
            return RelationChoice(section: section, title: new ? "New: \(label)" : label, count: count, written: .init(relation: name, side: side))
        }
        let known = used.map { choice($0.name, .out, "Saved in \u{201C}\(short)\u{201D}", count: $0.count) }
            // It says the same from both sides, so once is enough.
            + used.filter { Relation.key($0.name) != Relation.related }.map { choice($0.name, .in, "Saved in the note you pick") }
        let found = typed.isEmpty ? known : known.filter { $0.title.localizedStandardContains(typed) }
        guard !typed.isEmpty, !isUsed(typed, used) else { return found }
        return found + [choice(typed, .out, "New name", new: true), choice(typed, .in, "New name", new: true)]
    }

    /// Why the typed name can't be a relation's.
    static func refusal(of query: String, used: [(name: String, count: Int)]) -> String? {
        let typed = query.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, !isUsed(typed, used) else { return nil }
        return RelationEdit.refusal(of: typed)?.localizedDescription
    }

    private static func isUsed(_ typed: String, _ used: [(name: String, count: Int)]) -> Bool {
        used.contains { Relation.key($0.name) == Relation.key(typed) }
    }
}
