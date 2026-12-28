import XCTest
@testable import Kore_Native

/// What the colours of the whole vault's map stand for, and the notes each keeps in full.
final class MapPaletteTests: XCTestCase {
    private func map(_ notes: [(path: String, title: String)], links: [(Int, Int)] = []) -> VaultMap {
        let links = VaultLinks(notes: notes.map { VaultLinks.Note(path: $0.path, title: $0.title) }, links: links.map { VaultLinks.Link($0, $1) })
        let places = notes.indices.map(Double.init)
        return VaultMap(links: links, arrangement: VaultArrangement(groups: notes.map { _ in 0 }, x: places, y: places))
    }

    func testTagsMostUsedHaveAColourAndTheRestIsGrey() {
        let map = map([("a.md", "A"), ("b.md", "B"), ("c.md", "C")])
        let palette = MapPalette(map, by: .type, noteTags: ["a.md": ["harbour"], "b.md": ["harbour", "boat"]])
        XCTAssertEqual(palette.entries.map(\.lens), [.tag("harbour"), .tag(nil)])
        XCTAssertEqual(map.notes.indices.map(palette.color), [.red, .red, nil])
        XCTAssertEqual(palette.lit(by: .tag("harbour"), on: map), [0, 1])
        XCTAssertEqual(palette.lit(by: .tag(nil), on: map), [2])
        XCTAssertEqual(palette.types(of: [1, 2, 0]).map(\.count), [2, 1])
    }

    func testTheFiveLargestFoldersHaveAColour() {
        let folders = ["Ada", "Bo", "Cy", "Di", "Ed", "Flo"]
        let notes = folders.enumerated().flatMap { place, folder in (0..<(8 - place)).map { ("\(folder)/\($0).md", "\(folder) \($0)") } } + [("loose.md", "Loose")]
        let map = map(notes), palette = MapPalette(map, by: .folder, noteTags: [:])
        XCTAssertEqual(palette.entries.map(\.lens), folders.prefix(5).map { .folder($0) } + [.folder(nil)])
        XCTAssertEqual(palette.color(of: 0), .blue)
        XCTAssertNil(palette.color(of: notes.count - 1), "a note in no folder is grey")
        XCTAssertEqual(palette.lit(by: .folder("Flo"), on: map).count, 3, "a folder the legend leaves out can be lit too")
        XCTAssertEqual(palette.lit(by: .folder(nil), on: map).count, 4)
    }

    func testWordsAndUnlinkedNotesLight() {
        let map = map([("a.md", "Café list"), ("b.md", "Boat"), ("c.md", "Cafes")], links: [(0, 1)])
        let palette = MapPalette(map, by: .type, noteTags: [:])
        XCTAssertEqual(palette.lit(by: .words("cafe"), on: map), [0, 2])
        XCTAssertEqual(palette.lit(by: .unlinked, on: map), [2])
    }
}
