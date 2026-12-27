import Foundation

/// Which group each note of the vault is in and where it stands. Links pull
/// notes together; a folder and a type pull less, most on the notes with few
/// links. Once arranged, a note stays where it is until its own links, folder
/// or type change, so the map a person learned is the one they find again.
struct VaultArrangement: Equatable, Sendable {
    /// The group of each note, the largest first.
    let groups: [Int]
    let x: [Double], y: [Double]
    /// Notes that came, left or moved since all were arranged together.
    var drift = 0

    /// The share of the vault that may drift before all of it is arranged again.
    private static let stale = 0.15

    /// Arranges the whole vault, or, with one made `before`, only what
    /// changed since. Nil when the task is cancelled.
    static func make(for links: VaultLinks, after before: SavedArrangement? = nil) -> VaultArrangement? {
        let pull = Pull(links)
        if let before, let settled = settling(links, pull: pull, after: before) { return settled }
        guard !Task.isCancelled else { return nil }
        let groups = Grouping(links, pull: pull).groups
        guard !Task.isCancelled else { return nil }
        return MapLayout(links, groups: groups, pull: pull, before: before?.places(in: links)).arranged()
    }

    /// Everything that is tied as before stays; each other note goes to the
    /// group it is tied with most, and moves only when that is another one.
    /// Nil when too much changed for the rest to still make sense.
    private static func settling(_ links: VaultLinks, pull: Pull, after before: SavedArrangement) -> VaultArrangement? {
        let count = links.notes.count
        guard (before.count < VaultMap.ungrouped) == (count < VaultMap.ungrouped) else { return nil }
        let former = before.places(in: links), known = former.count { $0 != nil }
        guard known > 0 else { return nil }
        let grouping = Grouping(links, pull: pull, keeping: before.kept(in: links).map { $0?.group }, former: former.map { $0?.group })
        let places = zip(former, grouping.groups).map { place, group in place?.group == group ? place : nil }
        let drift = before.drift + (before.count - known) + places.count { $0 == nil }
        guard Double(drift) <= max(12, stale * Double(count)) else { return nil }
        return MapLayout(links, groups: grouping.bySize, pull: pull, before: places).settled(drift: drift)
    }
}

/// How strongly each link, folder and type pulls, set once for every vault:
/// links decide, folders and types gather what links leave alone.
struct Pull: Sendable {
    static let folder = 0.35, type = 0.2
    /// A day links to whatever happened in it, so it follows the other notes instead of pulling them together.
    private static let day = 0.12

    let degrees: [Int]
    let links: [Double]

    init(_ links: VaultLinks) {
        var degrees = [Int](repeating: 0, count: links.notes.count)
        for link in links.links { degrees[link.first] += 1; degrees[link.second] += 1 }
        self.degrees = degrees
        self.links = links.links.map { link in
            // A note everything links to says little about each.
            2 / log2(2 + Double(max(degrees[link.first], degrees[link.second])))
                * (links.notes[link.first].isDay || links.notes[link.second].isDay ? Self.day : 1)
        }
    }

    /// How much a folder or a type counts for a note: less, the more links it has.
    func share(of note: Int) -> Double { 0.15 + 0.85 / Double(1 + degrees[note]) }
}

/// The notes in groups.
struct Grouping {
    private(set) var groups: [Int]

    /// Groups the vault afresh.
    init(_ links: VaultLinks, pull: Pull) {
        let count = links.notes.count
        guard count >= VaultMap.ungrouped else { groups = Array(repeating: 0, count: count); return }
        var ties = zip(links.links, pull.links).map { Communities.Tie(first: $0.first, second: $0.second, weight: $1) }
        // A folder or a type is one more thing, tied to each of its notes.
        var magnets: [String: Int] = [:]
        func tie(_ note: Int, to name: String, _ weight: Double) {
            let magnet = magnets[name] ?? count + magnets.count
            magnets[name] = magnet
            ties.append(.init(first: note, second: magnet, weight: weight))
        }
        for (place, note) in links.notes.enumerated() {
            tie(place, to: "folder/" + note.folder, Pull.folder * pull.share(of: place))
            if let tag = note.tag { tie(place, to: "type/" + tag, Pull.type * 0.8 * pull.share(of: place)) }
        }
        groups = Array(Communities.find(among: count + magnets.count, ties: ties).prefix(count))
        gatherSmallOnes(links)
        groups = bySize
    }

    /// Keeps each note where `known` has it and finds a group for the others.
    /// One that was in a group, its `former`, leaves it only for one it is tied with far more.
    init(_ links: VaultLinks, pull: Pull, keeping known: [Int?], former: [Int?]) {
        let size = (former.compactMap { $0 }.max() ?? 0) + 1
        groups = known.map { $0 ?? -1 }
        guard groups.contains(-1) else { return }
        var folders: [String: [Double]] = [:], types: [String: [Double]] = [:]
        for (note, group) in zip(links.notes, groups) where group >= 0 {
            folders[note.folder, default: Array(repeating: 0, count: size)][group] += 1
            if let tag = note.tag { types[tag, default: Array(repeating: 0, count: size)][group] += 1 }
        }
        var tied: [Int: [(note: Int, weight: Double)]] = [:]
        for (link, weight) in zip(links.links, pull.links) {
            if known[link.first] == nil { tied[link.first, default: []].append((link.second, weight)) }
            if known[link.second] == nil { tied[link.second, default: []].append((link.first, weight)) }
        }
        var open = groups.indices.filter { groups[$0] < 0 }
        // A new note linked only with another new one waits for it.
        while !open.isEmpty {
            let ready = open.filter { note in tied[note]?.contains { groups[$0.note] >= 0 } == true }
            for note in ready.isEmpty ? open : ready {
                var score = [Double](repeating: 0, count: size)
                for (other, weight) in tied[note] ?? [] where groups[other] >= 0 { score[groups[other]] += weight }
                func add(_ counts: [Double]?, _ strength: Double) {
                    guard let counts, case let total = counts.reduce(0, +), total > 0 else { return }
                    for group in 0..<size { score[group] += strength * pull.share(of: note) * counts[group] / total }
                }
                add(folders[links.notes[note].folder], Pull.folder)
                add(links.notes[note].tag.flatMap { types[$0] }, Pull.type * 0.8)
                let best = score.indices.max { (score[$0], $1) < (score[$1], $0) } ?? 0
                groups[note] = former[note].flatMap { score[$0] * 2 >= score[best] ? $0 : nil } ?? best
            }
            open.removeAll { groups[$0] >= 0 }
        }
    }

    /// A group too small to find on the map joins the one its folder mostly lives in.
    private mutating func gatherSmallOnes(_ links: VaultLinks) {
        let least = max(8, Double(groups.count) * 0.0035)
        var sizes: [Int: Int] = [:]
        for group in groups { sizes[group, default: 0] += 1 }
        let large = groups.map { Double(sizes[$0] ?? 0) >= least }
        guard large.contains(true) else { groups = groups.map { _ in 0 }; return }
        var folders: [String: [Int]] = [:]
        for note in groups.indices where large[note] { folders[links.notes[note].folder, default: []].append(groups[note]) }
        let homes = folders.mapValues { VaultMap.tally($0) { $0 }[0].key }
        for note in groups.indices where !large[note] { groups[note] = homes[links.notes[note].folder] ?? -1 }
        for link in links.links {
            if groups[link.first] < 0 { groups[link.first] = groups[link.second] } else if groups[link.second] < 0 { groups[link.second] = groups[link.first] }
        }
        // What nothing ties to the rest stands together.
        let rest = (groups.max() ?? 0) + 1
        groups = groups.map { $0 < 0 ? rest : $0 }
    }

    /// The groups numbered by size, the largest first.
    var bySize: [Int] {
        let numbers = Dictionary(VaultMap.tally(groups) { $0 }.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
        return groups.map { numbers[$0] ?? 0 }
    }
}
