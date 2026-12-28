import Foundation

/// How relations compare, whatever the way they are written.
enum Relation {
    /// The key relations compare by: capitals, spaces and dashes don't tell
    /// two apart (core's `relationKey`).
    static func key(_ relation: String) -> String {
        relation.lowercased().split { $0.isWhitespace || $0 == "-" }.joined(separator: "_")
    }

    /// Whether a relation says that its note took the place of the one it names.
    static func replaces(_ relation: String) -> Bool { ["supersedes", "replaces"].contains(key(relation)) }
    /// Whether a relation names the note that took this one's place.
    static func isReplacedBy(_ relation: String) -> Bool { ["superseded_by", "replaced_by"].contains(key(relation)) }
    /// `up:` organizes nothing in Kore, so no list shows it.
    static func isHidden(_ relation: String) -> Bool { key(relation) == "up" }
}

/// A link between two notes, as written: `from` links to `to`.
struct NoteEdge: Hashable, Sendable {
    let from: String
    let to: String
    /// The property the link is the value of; nil for a link in the text.
    let relation: String?
}

/// The notes worth reading after one note, and why: the Swift side of
/// `packages/core/src/graph/follow-notes.ts`, which holds the reasons behind
/// the order. `fixtures/follow-parity.json` keeps the two the same.
enum FollowNotes {
    /// How many notes to follow come with a note an agent reads.
    static let limit = 5
    /// Notes under one relation, so one long list never fills the answer.
    private static let perRelation = 2

    /// A note around the one being read.
    struct Note {
        let path: String
        /// The note's type (`type/meeting` is `meeting`).
        let type: String?
        /// When it last changed; only the order matters.
        let updated: Int64
        let isDaily: Bool
        /// Another note took its place.
        let isReplaced: Bool

        var isOffered: Bool { !isDaily && !isReplaced }
    }

    /// A note worth reading next, and why.
    struct Pick: Equatable, Sendable {
        let path: String
        let why: String
    }

    /// One named link seen from the centre.
    private struct Named {
        let note: Note
        let relation: String
        let isOut: Bool
    }

    /// The notes to follow from `center`, best first. `notes` holds the notes
    /// that may be offered: a caller leaves out private ones, and an edge to a
    /// note that is not there counts for nothing.
    static func around(_ center: String, notes: [Note], edges: [NoteEdge]) -> [Pick] {
        let byPath = Dictionary(notes.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let ends = edges
            .filter { $0.relation.map(Relation.isHidden) != true }
            .compactMap { edge -> (note: Note, relation: String?, isOut: Bool)? in
                let isOut = edge.from == center
                guard isOut || edge.to == center, let note = byPath[isOut ? edge.to : edge.from], note.path != center else { return nil }
                return (note, edge.relation, isOut)
            }
            .sorted { $0.note.updated == $1.note.updated ? $0.note.path < $1.note.path : $0.note.updated > $1.note.updated }

        var picks: [Pick] = []
        var picked = Set<String>()
        func add(_ note: Note, _ why: String) {
            if picked.insert(note.path).inserted { picks.append(Pick(path: note.path, why: why)) }
        }

        let named = ends.compactMap { end in end.relation.map { Named(note: end.note, relation: $0, isOut: end.isOut) } }
        for end in named where !end.note.isDaily && (end.isOut ? Relation.isReplacedBy(end.relation) : Relation.replaces(end.relation)) {
            add(end.note, "newer version of this note")
        }

        let relations = named.filter { $0.note.isOffered && !Relation.replaces($0.relation) && !Relation.isReplacedBy($0.relation) }
        // The note's own relations, in the order its properties are written.
        let written = Dictionary(edges.enumerated().compactMap { offset, edge in
            edge.from == center ? edge.relation.map { ($0, offset) } : nil
        }, uniquingKeysWith: { first, _ in first })
        let outgoing = relations.filter(\.isOut).enumerated()
            .sorted { (written[$0.element.relation] ?? 0, $0.offset) < (written[$1.element.relation] ?? 0, $1.offset) }
            .map(\.element)
        for group in outgoing.grouped(by: { Relation.key($0.relation) }) {
            for end in group.prefix(perRelation) { add(end.note, end.relation) }
        }

        for group in relations.filter({ !$0.isOut }).grouped(by: { Relation.key($0.relation) + "/" + ($0.note.type ?? "") }) {
            let latest = group[0]
            let type = latest.note.type ?? "note"
            let count = Set(group.map(\.note.path)).count
            add(latest.note, count > 1 ? "latest \(type) of \(count)" : "\(type), with this as \(latest.relation)")
        }

        for end in ends where end.relation == nil && end.note.isOffered { add(end.note, "linked in the text") }
        return Array(picks.prefix(limit))
    }
}

extension Array {
    /// The items in groups by key, in the order the keys first appear.
    func grouped<Key: Hashable>(by key: (Element) -> Key) -> [[Element]] {
        var places: [Key: Int] = [:]
        var groups: [[Element]] = []
        for item in self {
            let key = key(item)
            if let place = places[key] { groups[place].append(item) } else {
                places[key] = groups.count
                groups.append([item])
            }
        }
        return groups
    }
}
