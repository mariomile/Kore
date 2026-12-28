import XCTest
@testable import Kore_Native

/// The whole vault's map on its page: going into a part of it and back, and what stays when it changes.
@MainActor final class GraphBoardTests: XCTestCase {
    private let frame = GraphBoard.Frame(size: CGSize(width: 1000, height: 700), whole: CGSize(width: 1000, height: 648), open: CGSize(width: 608, height: 648))

    /// Two groups of 40 notes tied by one link, and a note with none.
    private func map(extra: [VaultLinks.Link] = []) -> VaultMap {
        let notes = (0..<81).map { VaultLinks.Note(path: "\($0).md", title: "Note \($0)") }
        let stars = [0, 40].flatMap { first in (1..<40).map { VaultLinks.Link(first, first + $0) } }
        let across = (0..<81).map { (note: Int) -> Double in Double(note % 40 % 7 * 40 + (note >= 40 ? 600 : 0)) }
        let down = (0..<81).map { (note: Int) -> Double in Double(note % 40 / 7 * 40) }
        return VaultMap(links: VaultLinks(notes: notes, links: stars + [VaultLinks.Link(3, 43)] + extra),
                        arrangement: VaultArrangement(groups: (0..<81).map { $0 < 40 ? 0 : 1 }, x: across, y: down))
    }

    private func board(_ map: VaultMap) -> GraphBoard {
        let board = GraphBoard { text, _ in Double(text.count) * 7 }
        board.isStill = true
        board.resize(frame)
        board.take(map, palette: MapPalette(map, by: .type, noteTags: [:]))
        return board
    }

    func testOpeningAGroupBringsItCloserAndTheWholeVaultComesBack() {
        let map = map(), board = board(map), whole = board.camera
        board.show(board.part(for: .group(1)))
        XCTAssertEqual(board.scope, .group(1))
        XCTAssertGreaterThan(board.camera.scale, whole.scale)
        XCTAssertLessThan(board.camera.screen(map.geometry.boxes[1]).maxX, frame.open.width, "clear of the panel")
        board.show(nil)
        XCTAssertEqual(board.camera, whole)
    }

    func testANewMapLeavesTheCameraWhereItWasPut() {
        let board = board(map()), whole = board.camera
        board.zoom(by: 2)
        let closer = board.camera
        XCTAssertNotEqual(closer, whole)
        let next = map(extra: [VaultLinks.Link(5, 6)])
        board.take(next, palette: MapPalette(next, by: .type, noteTags: [:]))
        XCTAssertEqual(board.camera, closer)
        XCTAssertTrue(board.refit())
        XCTAssertEqual(board.camera, whole)
        XCTAssertFalse(board.refit(), "the button then goes back to the whole vault")
    }

    func testUnlinkedNotesStayLitWhileTheyAreOpen() {
        let board = board(map())
        board.show(.unlinked)
        XCTAssertEqual(board.lit, [80])
        board.toggle(.tag(nil))
        XCTAssertEqual(board.lit?.count, 81)
        board.clearLens()
        XCTAssertEqual(board.lit, [80])
        board.show(nil)
        XCTAssertNil(board.lit)
    }

    func testAPointedNoteLightsWhatItIsLinkedWithOverALens() {
        let board = board(map())
        board.light(words: "note 4")
        XCTAssertEqual(board.lit?.count, 11)
        board.light(.note(3))
        XCTAssertEqual(board.lit, [0, 3, 43])
        XCTAssertEqual(board.spoken, "Note 3, 2 links")
        board.light(nil)
        XCTAssertEqual(board.lit?.count, 11)
    }

    func testUnlinkedNotesAreLitWhenTheyOpenBeforeTheMap() {
        let map = map(), board = GraphBoard { text, _ in Double(text.count) * 7 }
        board.show(.unlinked)
        board.resize(frame)
        board.take(map, palette: MapPalette(map, by: .type, noteTags: [:]))
        XCTAssertEqual(board.lens, .unlinked)
        XCTAssertEqual(board.lit, [80])
    }

    func testAPickedFolderStaysUntilTheColoursStandForSomethingElse() {
        let map = map(), board = board(map), folder = MapLens.folder("")
        board.toggle(folder)
        let next = self.map(extra: [VaultLinks.Link(5, 6)])
        board.take(next, palette: MapPalette(next, by: .type, noteTags: [:]))
        XCTAssertEqual(board.lens, folder)
        board.tint(MapPalette(next, by: .folder, noteTags: [:]))
        XCTAssertNil(board.lens)
        XCTAssertNil(board.lit)
    }

    func testGoingBackFindsTheMapAsItWasLeft() {
        let board = board(map()), whole = board.camera
        board.zoom(by: 2)
        let closer = board.camera, group = board.part(for: .group(1))
        board.show(group)
        board.show(nil)
        XCTAssertEqual(board.camera, closer)
        board.show(group)
        board.forgetView(of: nil)
        board.show(nil)
        XCTAssertEqual(board.camera, whole)
    }

    func testTwoOpenGroupsCarryWhatTiesThem() {
        let board = board(map())
        board.show(board.part(for: .bond(0, 1)))
        XCTAssertEqual(board.crossing?.notes, [3, 43])
        XCTAssertEqual(board.crossing?.first.map(\.note), [3])
        board.show(nil)
        XCTAssertNil(board.crossing)
    }
}
