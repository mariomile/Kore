import Foundation

/// An arrangement as it is kept between one opening of the Graph and the
/// next, by path, with what each note was tied to: a note whose links, folder
/// and type are the same keeps its place.
struct SavedArrangement: Codable, Sendable {
    struct Place: Codable, Equatable, Sendable {
        let group: Int
        let x: Double, y: Double
        fileprivate let ties: UInt64
    }

    private let places: [String: Place]
    let drift: Int
    var count: Int { places.count }

    init(_ arrangement: VaultArrangement, of links: VaultLinks) {
        let ties = Self.ties(links)
        places = Dictionary(links.notes.indices.map { note in
            (links.notes[note].path, Place(group: arrangement.groups[note], x: arrangement.x[note], y: arrangement.y[note], ties: ties[note]))
        }, uniquingKeysWith: { first, _ in first })
        drift = arrangement.drift
    }

    init(_ map: VaultMap) { self.init(map.arrangement, of: map.links) }

    /// The place each note of `links` keeps; nil for one that is new or tied otherwise.
    func kept(in links: VaultLinks) -> [Place?] {
        zip(links.notes, Self.ties(links)).map { note, ties in places[note.path].flatMap { $0.ties == ties ? $0 : nil } }
    }

    /// Where each note was, whatever changed since.
    func places(in links: VaultLinks) -> [Place?] { links.notes.map { places[$0.path] } }

    /// One number for what ties each note: the same from one launch to the next.
    private static func ties(_ links: VaultLinks) -> [UInt64] {
        let names = links.notes.map { hash($0.path) }
        var ties = links.notes.map { hash($0.folder + "\n" + ($0.tag ?? "")) }
        for link in links.links {
            // Added up, so the order the links come in doesn't matter.
            ties[link.first] &+= names[link.second] &* 0x9e37_79b9_7f4a_7c15
            ties[link.second] &+= names[link.first] &* 0x9e37_79b9_7f4a_7c15
        }
        return ties
    }

    private static func hash(_ text: String) -> UInt64 {
        text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}
