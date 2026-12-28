import XCTest
@testable import Kore_Native

/// core canvas/library.test.ts, as far as the iPhone uses it.
final class CanvasLibraryTests: XCTestCase {
    private func file(_ path: String, _ seconds: TimeInterval) -> VaultFile {
        VaultFile(path: path, modified: Date(timeIntervalSince1970: seconds), bytes: 10)
    }

    func testArchivedPathsAreFoldersNamedArchive() {
        XCTAssertTrue(CanvasLibrary.isArchived("Archive/Old.canvas"))
        XCTAssertTrue(CanvasLibrary.isArchived("Projects/archived/Old.canvas"))
        XCTAssertTrue(CanvasLibrary.isArchived("Projects/ ARCHIVE /Old.canvas"))
        XCTAssertFalse(CanvasLibrary.isArchived("Archive.canvas"), "the file's own name does not count")
        XCTAssertFalse(CanvasLibrary.isArchived("Archives/Old.canvas"))
        XCTAssertFalse(CanvasLibrary.isArchived("Board.canvas"))
    }

    func testEntriesAreCanvasesNewestFirst() {
        let entries = CanvasLibrary.entries([
            file("Maps/Old.canvas", 10),
            file("cover.png", 99),
            file("Archive/Gone.canvas", 50),
            file("Board.canvas", 30),
            file("A.canvas", 30),
            file("Projects.base", 80),
        ])
        XCTAssertEqual(entries.map(\.path), ["Archive/Gone.canvas", "A.canvas", "Board.canvas", "Maps/Old.canvas"])
        XCTAssertEqual(entries.map(\.archived), [true, false, false, false])
    }

    func testANewCanvasTakesAFreeName() {
        let there = ["Maps/board.canvas", "Maps/Board 2.canvas", "Board.canvas"]
        XCTAssertEqual(CanvasLibrary.newPath(" Board.canvas ", in: "Maps", existing: there), "Maps/Board 3.canvas")
        XCTAssertEqual(CanvasLibrary.newPath("Plan", in: "", existing: there), "Plan.canvas")
        XCTAssertNil(CanvasLibrary.problem("Plan"))
        XCTAssertEqual(CanvasLibrary.problem(" .canvas"), "Enter a canvas name.")
        XCTAssertEqual(CanvasLibrary.problem(".plan"), "Canvas names cannot start with a dot.")
        XCTAssertEqual(CanvasLibrary.problem("a/b"), "Canvas names cannot contain /, \\, or :.")
    }

    func testFolderNames() {
        XCTAssertEqual(CanvasLibrary.folder("Board.canvas"), "")
        XCTAssertEqual(CanvasLibrary.folderName("Board.canvas"), "Vault")
        XCTAssertEqual(CanvasLibrary.folder("Active/Maps/Board.canvas"), "Active/Maps")
        XCTAssertEqual(CanvasLibrary.folderName("Active/Maps/Board.canvas"), "Maps")
    }

    func testThumbnailOrdersGroupsFirstAndLabelsCards() throws {
        let canvas = try CanvasDocument.parse("""
        {"nodes":[
        {"id":"t1","type":"text","x":0,"y":0,"width":200,"height":100,"text":"\\n## **Launch** [[Plans/Atlas|the plan]]"},
        {"id":"g1","type":"group","x":-50,"y":-50,"width":700,"height":300,"label":"Q1"},
        {"id":"f1","type":"file","x":300,"y":0,"width":200,"height":100,"file":"Projects/Atlas.md"},
        {"id":"l1","type":"link","x":0,"y":150,"width":200,"height":60,"url":"https://www.jsoncanvas.org/spec"}
        ],"edges":[{"id":"e1","fromNode":"t1","toNode":"f1"}]}
        """)
        let thumbnail = try XCTUnwrap(CanvasLibrary.thumbnail(canvas))
        XCTAssertEqual(thumbnail.nodes.map(\.id), ["g1", "t1", "f1", "l1"])
        XCTAssertEqual(thumbnail.nodes.map(\.label), ["Q1", "Launch the plan", "Atlas", "jsoncanvas.org"])
        XCTAssertEqual(thumbnail.edges.count, 1)
        // 700 wide bounds padded by 4% on every side.
        XCTAssertEqual(thumbnail.viewBox.minX, -50 - 28, accuracy: 0.001)
        XCTAssertEqual(thumbnail.viewBox.width, 700 + 56, accuracy: 0.001)
    }

    func testEmptyBoardHasNoThumbnail() throws {
        XCTAssertNil(CanvasLibrary.thumbnail(try CanvasDocument.parse("{\"nodes\":[],\"edges\":[]}")))
    }

    func testLongFirstLineIsCut() {
        let line = CanvasLibrary.firstLine(String(repeating: "a", count: 60))
        XCTAssertEqual(line?.count, 48)
        XCTAssertEqual(line?.last, "…")
        XCTAssertEqual(CanvasLibrary.firstLine("- [x] Done thing"), "Done thing")
        XCTAssertEqual(CanvasLibrary.firstLine("- ## Winches"), "Winches")
        XCTAssertNil(CanvasLibrary.firstLine("  \n\n"))
    }
}
