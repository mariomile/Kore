import Foundation

/// The whole vault as the Graph draws it: every note in a group and at a
/// place, and what the groups are made of. Built off the main thread.
struct VaultMap: Sendable {
    typealias Note = VaultLinks.Note

    struct Group: Sendable {
        let name: String
        /// The note most linked inside: the group is known by it.
        let hub: Int
        let members: [Int]
        /// How many notes a link inside the group holds.
        let held: Int
        /// The links between two of its notes.
        let links: Int
        /// The folder most of its notes are in, and how many are.
        let folder: String, inFolder: Int
    }

    /// Two groups and the links between their notes.
    struct Bond: Hashable, Sendable {
        let first: Int, second: Int
        let links: Int

        func other(than group: Int) -> Int? { group == first ? second : group == second ? first : nil }
    }

    /// Under this many notes the vault is one group: every name fits.
    static let ungrouped = 60

    /// The same for as long as nothing in it changed.
    let id = UUID()
    let links: VaultLinks
    let arrangement: VaultArrangement
    let groups: [Group]
    /// Most links first.
    let bonds: [Bond]
    /// The links of each note, all of them and those inside its group.
    let degrees: [Int], insideDegrees: [Int]
    let radii: [Double]
    /// Most linked first: the order names are given in.
    let byDegree: [Int]
    let geometry: MapGeometry
    /// Each title without capitals and accents, as search compares them.
    let folded: [String]
    private let neighbours: Neighbours
    private let places: [String: Int]
    private let folderTitles: [String: String]

    var notes: [Note] { links.notes }
    var isGrouped: Bool { groups.count > 1 }

    init(links: VaultLinks, arrangement: VaultArrangement) {
        let count = links.notes.count, group = arrangement.groups
        let neighbours = Neighbours(count: count, links: links.links)
        let degrees = (0..<count).map { neighbours[$0].count }
        var inside = [Int](repeating: 0, count: count), between: [VaultLinks.Link: Int] = [:]
        for link in links.links {
            if group[link.first] == group[link.second] {
                inside[link.first] += 1
                inside[link.second] += 1
            } else {
                between[VaultLinks.Link(group[link.first], group[link.second]), default: 0] += 1
            }
        }
        var members = [[Int]](repeating: [], count: (group.max() ?? -1) + 1)
        for note in 0..<count { members[group[note]].append(note) }
        self.links = links
        self.arrangement = arrangement
        self.neighbours = neighbours
        self.degrees = degrees
        insideDegrees = inside
        radii = degrees.map(Self.radius)
        byDegree = (0..<count).sorted { (degrees[$1], $0) < (degrees[$0], $1) }
        bonds = between.map { Bond(first: $0.first, second: $0.second, links: $1) }.sorted { ($1.links, $0.first, $0.second) < ($0.links, $1.first, $1.second) }
        groups = Self.named(members, notes: links.notes, inside: inside)
        geometry = MapGeometry(notes: count, links: links.links, groups: members, arrangement: arrangement, radii: radii, degrees: degrees, bonds: bonds)
        folderTitles = Self.titles(of: Set(links.notes.map(\.folder)))
        folded = links.notes.map { Self.fold($0.title) }
        places = Dictionary(links.notes.indices.map { (links.notes[$0].path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// A note's dot, in the map's own units.
    static func radius(_ degree: Int) -> Double { 2.6 + min(13, 1.55 * Double(degree).squareRoot()) }

    func point(of note: Int) -> CGPoint { CGPoint(x: arrangement.x[note], y: arrangement.y[note]) }
    func place(of path: String) -> Int? { places[path] }
    func group(of note: Int) -> Int { arrangement.groups[note] }
    func group(at path: String) -> Int? { places[path].map(group) }
    func linked(with note: Int) -> ArraySlice<Int> { neighbours[note] }
    func bonds(of group: Int) -> [Bond] { bonds.filter { $0.other(than: group) != nil } }
    var unlinked: [Int] { degrees.indices.filter { degrees[$0] == 0 } }

    // MARK: Names

    /// A group goes by its most linked note, or by its folder when the folder
    /// is what holds it. No two share a name, unless two notes do.
    private static func named(_ members: [[Int]], notes: [Note], inside: [Int]) -> [Group] {
        var used = Set<String>()
        return members.map { members in
            let held = members.count(where: { inside[$0] > 0 })
            let hub = members.max { (rank($0, notes, inside), $1) < (rank($1, notes, inside), $0) } ?? 0
            let (folder, inFolder) = tally(members) { notes[$0].folder }.first ?? ("", 0)
            var name = notes[hub].title
            let place = members.count(where: { notes[$0].isDay }) * 2 > members.count ? "Daily notes" : folderName(folder)
            if held * 2 < members.count || inFolder * 10 > members.count * 9, !place.isEmpty, !used.contains(place) { name = place }
            used.insert(name)
            return Group(name: name, hub: hub, members: members, held: held, links: members.reduce(0) { $0 + inside[$1] } / 2, folder: folder, inFolder: inFolder)
        }
    }

    /// Notes that every folder has say nothing about a group.
    private static let nameless: Set<String> = ["readme", "log", "index"]

    private static func rank(_ note: Int, _ notes: [Note], _ inside: [Int]) -> Int {
        notes[note].isDay || nameless.contains(notes[note].title.lowercased()) ? -1 : inside[note]
    }

    static func fold(_ words: String) -> String {
        words.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// The name of a folder in a list: with the folder it is in when another has the same.
    func folderTitle(_ folder: String) -> String { folderTitles[folder] ?? Self.folderName(folder) }

    private static func titles(of folders: Set<String>) -> [String: String] {
        let named = Dictionary(grouping: folders) { folderName($0) }
        return Dictionary(folders.map { folder in
            let name = folderName(folder)
            return (folder, named[name]?.count == 1 ? name : folder.split(separator: "/").suffix(2).joined(separator: "/"))
        }, uniquingKeysWith: { first, _ in first })
    }

    static func folderName(_ folder: String) -> String { folder.split(separator: "/").last.map(String.init) ?? "" }

    /// What `members` have the most of, first.
    static func tally<Key: Comparable & Hashable>(_ members: [Int], by key: (Int) -> Key) -> [(key: Key, count: Int)] {
        var counts: [Key: Int] = [:]
        for member in members { counts[key(member), default: 0] += 1 }
        return counts.map { (key: $0.key, count: $0.value) }.sorted { ($1.count, $0.key) < ($0.count, $1.key) }
    }
}

extension VaultMap.Group {
    /// Why these notes are together, in a sentence.
    var reason: String {
        let place = VaultMap.folderName(folder), others = members.count - held
        if held == 0 { return place.isEmpty ? "No links between them." : "Same folder, \(place), and no links between them." }
        if others * 4 > members.count {
            return "Their links hold \(held.formatted()) of them. The other \(others.formatted()) are here for their folder or type\(place.isEmpty ? "" : ", most in \(place)")."
        }
        return inFolder * 10 > members.count * 7 && !place.isEmpty ? "Their links hold them together, and most are in \(place)." : "Their links hold them together, across folders."
    }
}

/// The notes each one is linked with, side by side in one array: read for
/// every note on every frame.
private struct Neighbours: Sendable {
    private var starts: [Int], ends: [Int]

    init(count: Int, links: [VaultLinks.Link]) {
        starts = [Int](repeating: 0, count: count + 1)
        for link in links { starts[link.first + 1] += 1; starts[link.second + 1] += 1 }
        for note in 0..<count { starts[note + 1] += starts[note] }
        ends = [Int](repeating: 0, count: starts[count])
        var filled = starts
        for link in links {
            for (from, to) in [(link.first, link.second), (link.second, link.first)] {
                ends[filled[from]] = to
                filled[from] += 1
            }
        }
    }

    subscript(_ note: Int) -> ArraySlice<Int> { ends[starts[note]..<starts[note + 1]] }
}
