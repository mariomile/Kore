import Foundation

/// What the panel beside the map tells of a part of it.
extension VaultMap {
    /// A note and how many links it has to what the list is about.
    struct Linked: Identifiable, Sendable {
        let note: Int
        let links: Int
        var id: Int { note }
    }

    /// The notes of a group linked inside it, most linked first.
    func mostLinked(in group: Int) -> [Linked] {
        groups[group].members.filter { insideDegrees[$0] > 0 }.map { Linked(note: $0, links: insideDegrees[$0]) }.sorted(by: Self.isBefore)
    }

    /// The notes that tie two groups, on each side.
    func ties(_ first: Int, _ second: Int) -> (first: [Linked], second: [Linked]) {
        var counts = [[Int: Int]](repeating: [:], count: 2)
        for link in crossings(first, second) {
            for note in [link.first, link.second] { counts[group(of: note) == first ? 0 : 1][note, default: 0] += 1 }
        }
        let sides = counts.map { $0.map { Linked(note: $0, links: $1) }.sorted(by: Self.isBefore) }
        return (sides[0], sides[1])
    }

    /// The links from one group to another.
    func crossings(_ first: Int, _ second: Int) -> [VaultLinks.Link] {
        links.links.filter { link in
            let groups = (group(of: link.first), group(of: link.second))
            return groups == (first, second) || groups == (second, first)
        }
    }

    func tied(_ first: Int, _ second: Int) -> Set<Int> { Set(crossings(first, second).flatMap { [$0.first, $0.second] }) }

    func hub(of group: Int) -> String { notes[groups[group].hub].path }

    /// A group's name and the way to it.
    func named(_ group: Int) -> (name: String, part: GraphPart) { (groups[group].name, .group(hub(of: group))) }

    /// The folders with the most notes: those the legend can give a colour.
    func largestFolders(_ limit: Int) -> [String] {
        Array(Self.tally(Array(notes.indices)) { notes[$0].folder }.lazy.map(\.key).filter { !$0.isEmpty }.prefix(limit))
    }

    /// Notes whose title has `words`, those that start with them first, then the most linked.
    func notes(named words: String) -> [Int] {
        let words = Self.fold(words.trimmingCharacters(in: .whitespaces))
        guard !words.isEmpty else { return [] }
        let found = byDegree.filter { folded[$0].contains(words) }
        return found.filter { folded[$0].hasPrefix(words) } + found.filter { !folded[$0].hasPrefix(words) }
    }

    func groups(named words: String) -> [Int] {
        let words = Self.fold(words.trimmingCharacters(in: .whitespaces))
        guard isGrouped, !words.isEmpty else { return [] }
        return groups.indices.filter { Self.fold(groups[$0].name).contains(words) }
    }

    private static func isBefore(_ one: Linked, _ other: Linked) -> Bool { (other.links, one.note) < (one.links, other.note) }
}
