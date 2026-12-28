import Foundation

/// The colour of each note on the vault's map and what the colours stand for:
/// the first tags most used, as on a note's own map, or the largest folders.
struct MapPalette: Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case type, folder
        var id: Self { self }
    }

    struct Entry: Hashable, Identifiable, Sendable {
        let lens: MapLens
        /// Nil is grey: everything the others leave out.
        let color: OptionColor?
        var id: MapLens { lens }
    }

    /// A new one for every change, so what is drawn with it is known by it.
    let id = UUID()
    let kind: Kind
    /// The legend, everything else last.
    let entries: [Entry]
    /// By note, the place of its colour in `entries`.
    let slots: [Int]
    /// By note, the place of its first tag in `tags`.
    private let tagSlots: [Int]
    private let tags: [Entry]
    private let folders: [Entry]

    private static let folderColors: [OptionColor] = [.blue, .green, .red, .pink, .amber]

    /// The tags are today's: the map can be older than them.
    init(_ map: VaultMap, by kind: Kind, noteTags: [String: [String]]) {
        self.kind = kind
        tags = GraphColors(noteTags: noteTags).entries.map { Entry(lens: .tag($0.tag), color: $0.color) } + [Entry(lens: .tag(nil), color: nil)]
        folders = zip(map.largestFolders(Self.folderColors.count), Self.folderColors).map { Entry(lens: .folder($0), color: $1) } + [Entry(lens: .folder(nil), color: nil)]
        tagSlots = Self.places(map.notes.map { noteTags[$0.path]?.first.map { .tag($0) } }, in: tags)
        entries = kind == .type ? tags : folders
        slots = kind == .type ? tagSlots : Self.places(map.notes.map { .folder($0.folder) }, in: folders)
    }

    private static func places(_ lenses: [MapLens?], in entries: [Entry]) -> [Int] {
        let places = Dictionary(entries.enumerated().map { ($1.lens, $0) }, uniquingKeysWith: { first, _ in first })
        return lenses.map { $0.flatMap { places[$0] } ?? entries.count - 1 }
    }

    func color(of note: Int) -> OptionColor? { entries[slots[note]].color }

    /// The types among `members`, most of them first.
    func types(of members: [Int]) -> [(entry: Entry, count: Int)] {
        VaultMap.tally(members) { tagSlots[$0] }.map { (tags[$0.key], $0.count) }
    }

    /// The notes `lens` keeps in full.
    func lit(by lens: MapLens, on map: VaultMap) -> Set<Int> {
        let isLit: (Int) -> Bool = switch lens {
        case .tag: { [tagSlots, slot = tags.firstIndex { $0.lens == lens }] in tagSlots[$0] == slot }
        case .folder(let folder?): { map.notes[$0].folder == folder }
        case .folder(nil): { [others = Set(folders.map(\.lens))] in !others.contains(.folder(map.notes[$0].folder)) }
        case .words(let words): { map.folded[$0].contains(words) }
        case .unlinked: { map.degrees[$0] == 0 }
        }
        return Set(map.notes.indices.filter(isLit))
    }
}
