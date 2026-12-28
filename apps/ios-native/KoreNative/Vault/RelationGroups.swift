import Foundation

/// Which note a relation is written in, seen from the note at the centre.
enum RelationSide: Hashable, Sendable {
    /// In the note at the centre, naming the other one.
    case out
    /// In the other note, naming the one at the centre.
    case `in`
}

extension Relation {
    /// The words for a relation above its notes: what is written in the note
    /// at the centre reads as it is ("Owner"), what is written in the others
    /// is turned around ("Owner of", "In this project").
    static func label(_ relation: String, _ side: RelationSide) -> String {
        let key = key(relation)
        let words = relation.replacing(/[-_\s]+/, with: " ").trimmingCharacters(in: .whitespaces)
        let name = words.prefix(1).uppercased() + words.dropFirst()
        if key == related { return name }
        switch side {
        case .out: return key == "supersedes" ? "Replaces" : name
        case .in:
            if key == "project" { return "In this project" }
            if replaces(relation) { return "Replaced by" }
            return owned.contains(key) ? "\(name) of" : "Linked as \(words)"
        }
    }

    /// The relation that says the same from both sides.
    static let related = "related"
    private static let owned: Set<String> = ["owner", "client", "contact", "author", "source", "attendee", "sponsor", "company"]
}

/// Notes tied to the one at the centre in one way.
struct RelationGroup: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// Under a property, by the key it compares by.
        case relation(key: String, side: RelationSide)
        /// Linked from a note's text.
        case link
        /// Days that link the note, or that it links.
        case daily
    }

    /// The note at the other end, or the name of one not made yet.
    enum End: Hashable, Sendable {
        case note(LinkedNote)
        case missing(String)
    }

    struct Member: Identifiable, Hashable, Sendable {
        let end: End
        /// Where the relation is written, as it is spelled there; nil for a link in the text.
        let written: Written?

        /// Vault paths end in `.md`, so a missing note's name never meets one.
        var id: String {
            switch end {
            case .note(let linked): linked.id
            case .missing(let target): "missing:" + target
            }
        }
        var linked: LinkedNote? { if case .note(let linked) = end { linked } else { nil } }
        var title: String {
            switch end {
            case .note(let linked): linked.note.displayTitle
            case .missing(let target): (target as NSString).lastPathComponent
            }
        }
    }

    struct Written: Hashable, Sendable {
        let relation: String
        let side: RelationSide
    }

    let kind: Kind
    let title: String
    let members: [Member]
    var id: Kind { kind }

    /// What adding another note to this group writes; nil when it is not a relation.
    var adds: Written? {
        guard case .relation(_, let side) = kind, let written = members.first?.written else { return nil }
        return Written(relation: written.relation, side: side)
    }
}

extension Surroundings {
    /// The notes around this one by how they are tied: its own relations as
    /// its properties are written, those other notes have with it (the largest
    /// first), the other links, and the days. A note under a relation is not
    /// repeated among the links. Newest first in each, the missing ones last.
    var groups: [RelationGroup] {
        typealias Entry = (key: RelationGroup.Kind, member: RelationGroup.Member)
        let own = missing.map { NoteLinkEnd(end: .missing($0.target), relation: $0.relation, side: .out) }
        let ends = edges.compactMap { edge -> NoteLinkEnd? in
            let side: RelationSide = edge.from == center.id ? .out : .in
            return notes[side == .out ? edge.to : edge.from].map { NoteLinkEnd(end: .note($0), relation: edge.relation, side: side) }
        } + own

        let named = ends.compactMap { end -> Entry? in
            guard let relation = end.relation, !Relation.isHidden(relation) else { return nil }
            let key = Relation.key(relation)
            return (.relation(key: key, side: key == Relation.related ? .out : end.side),
                    .init(end: end.end, written: .init(relation: relation, side: end.side)))
        }
        let related = Set(named.map(\.member.id))
        let plain = ends.compactMap { end -> Entry? in
            guard end.relation == nil else { return nil }
            let member = RelationGroup.Member(end: end.end, written: nil)
            return related.contains(member.id) ? nil : (member.linked?.isDaily == true ? .daily : .link, member)
        }

        func collected(_ entries: [Entry]) -> [RelationGroup] {
            entries.grouped { $0.key }.map { group in
                let title: String = switch group[0].key {
                case .relation(_, let side): Relation.label(group[0].member.written?.relation ?? "", side)
                case .link: "Other links"
                case .daily: "Daily notes"
                }
                return RelationGroup(kind: group[0].key, title: title, members: group.map(\.member).onePerNote().newestFirst())
            }
        }
        let relations = collected(named)
        func side(_ side: RelationSide) -> [RelationGroup] {
            relations.filter { if case .relation(_, side) = $0.kind { true } else { false } }
        }
        let links = collected(plain)
        return side(.out) + side(.in).sorted { $0.members.count == $1.members.count ? $0.title < $1.title : $0.members.count > $1.members.count }
            + links.filter { $0.kind == .link } + links.filter { $0.kind == .daily }
    }
}

/// One link seen from the note at the centre.
private struct NoteLinkEnd {
    let end: RelationGroup.End
    let relation: String?
    let side: RelationSide
}

private extension [RelationGroup.Member] {
    func onePerNote() -> [RelationGroup.Member] {
        var seen = Set<String>()
        return filter { seen.insert($0.id).inserted }
    }

    func newestFirst() -> [RelationGroup.Member] {
        sorted { first, second in
            guard let one = first.linked?.note, let other = second.linked?.note else { return first.linked != nil && second.linked == nil }
            return one.modified == other.modified ? one.path < other.path : one.modified > other.modified
        }
    }
}
