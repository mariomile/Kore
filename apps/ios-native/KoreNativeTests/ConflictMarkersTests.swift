import XCTest
@testable import Kore_Native

final class ConflictMarkersTests: XCTestCase {
    private let marked = "# Log\n\nStart.\n\n<<<<<<< Mario's Mac\nA\n=======\nB\n>>>>>>> iPhone\n\nEnd.\n"

    func testPresentNeedsTheWholeBlock() {
        XCTAssertTrue(ConflictMarkers.present(in: marked))
        XCTAssertFalse(ConflictMarkers.present(in: "<<<<<<< a\nx\n"))
        XCTAssertFalse(ConflictMarkers.present(in: "```\n<<<<<<< a\nx\n=======\ny\n>>>>>>> b\n```\n"))
        XCTAssertFalse(ConflictMarkers.present(in: "plain note"))
    }

    func testParseSplitsTextAndBlocks() {
        let parts = ConflictMarkers.parse(marked)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[1], .conflict(ours: .init(label: "Mario's Mac", text: "A"), theirs: .init(label: "iPhone", text: "B")))
        XCTAssertEqual(ConflictMarkers.blockCount(marked), 1)
    }

    func testResolveKeepsTheChosenSide() {
        XCTAssertEqual(ConflictMarkers.resolve(marked, keep: .ours), "# Log\n\nStart.\n\nA\n\nEnd.\n")
        XCTAssertEqual(ConflictMarkers.resolve(marked, keep: .theirs), "# Log\n\nStart.\n\nB\n\nEnd.\n")
        XCTAssertEqual(ConflictMarkers.resolve(marked, keep: .both), "# Log\n\nStart.\n\nA\nB\n\nEnd.\n")
    }

    func testUnterminatedBlockStaysAsText() {
        let cut = "a\n<<<<<<< x\nb\n=======\nc\n"
        XCTAssertEqual(ConflictMarkers.parse(cut), [.text(cut)])
    }

    func testManyBlocksAndEmptySide() {
        let two = "<<<<<<< a\n=======\nB\n>>>>>>> b\nmid\n<<<<<<< a\nC\n=======\n>>>>>>> b\n"
        XCTAssertEqual(ConflictMarkers.blockCount(two), 2)
        XCTAssertEqual(ConflictMarkers.resolve(two, keep: .ours), "mid\nC\n")
        XCTAssertEqual(ConflictMarkers.resolve(two, keep: .theirs), "B\nmid\n")
    }

    func testThePageShowsTheNoteWithoutItsProperties() {
        let page = ConflictMarkers.page("---\ntype: guide\n---\n" + marked)
        XCTAssertEqual(page.title, "Log")
        XCTAssertEqual(page.segments.count, 3)
        XCTAssertEqual(page.segments.first, .text("\nStart.\n"))
    }

    func testAPlaceInThePropertiesIsShown() {
        let source = "---\n<<<<<<< this device\nstatus: open\n=======\nstatus: done\n>>>>>>> other device\n---\n# Log\n"
        let page = ConflictMarkers.page(source)
        XCTAssertNil(page.title)
        XCTAssertTrue(page.segments.contains { if case .conflict = $0 { true } else { false } })
    }

    func testSidesGoByTheirDeviceOrTheirPlace() {
        XCTAssertEqual(ConflictMarkers.name(of: .init(label: "Studio Mac", text: ""), first: true), "First version, Studio Mac")
        XCTAssertEqual(ConflictMarkers.name(of: .init(label: "this device", text: ""), first: true), "First version")
        XCTAssertEqual(ConflictMarkers.name(of: .init(label: "other device", text: ""), first: false), "Second version")
    }

    func testAStrayMarkerStaysAsItIs() {
        let stray = "<<<<<<< a\nA\n=======\nB\n>>>>>>> b\nmid\n<<<<<<< cut\nlast words\n"
        XCTAssertEqual(ConflictMarkers.resolve(stray, keep: .theirs), "B\nmid\n<<<<<<< cut\nlast words\n")
        let before = "<<<<<<< cut\nfirst words\n<<<<<<< a\nA\n=======\nB\n>>>>>>> b\n"
        XCTAssertEqual(ConflictMarkers.resolve(before, keep: .theirs), "<<<<<<< cut\nfirst words\nB\n")
    }

    func testAnExampleInFencedCodeIsNoPlace() {
        let fenced = "```\n<<<<<<< a\nx\n=======\ny\n>>>>>>> b\n```\n"
        let source = marked + fenced
        XCTAssertEqual(ConflictMarkers.blockCount(source), 1)
        XCTAssertEqual(ConflictMarkers.resolve(source, keep: .theirs), "# Log\n\nStart.\n\nB\n\nEnd.\n" + fenced)
    }

    func testBothInThePropertiesNeverBreaksThem() {
        let source = "---\n<<<<<<< a\nstatus: open\n=======\nstatus: done\n>>>>>>> b\n---\n<<<<<<< a\nA\n=======\nB\n>>>>>>> b\n"
        XCTAssertEqual(ConflictMarkers.resolve(source, keep: .both), "---\nstatus: open\n---\nA\nB\n")
        let apart = "---\n<<<<<<< a\nstatus: open\n=======\nowner: Ada\n>>>>>>> b\n---\n"
        XCTAssertEqual(ConflictMarkers.resolve(apart, keep: .both), "---\nstatus: open\nowner: Ada\n---\n")
    }

    func testAWindowsNoteReadsLikeAnyOther() {
        let page = ConflictMarkers.page(("---\ntype: guide\n---\n\n" + marked).replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertEqual(page.title, "Log")
        XCTAssertEqual(page.segments.first, .text("\nStart.\n"))
    }

    func testUndoKeepsWhatWasWrittenSince() {
        let fixed = ConflictMarkers.resolve(marked, keep: .theirs)
        XCTAssertEqual(ConflictMarkers.putBack(marked, over: fixed, now: fixed), marked)
        XCTAssertEqual(ConflictMarkers.putBack(marked, over: fixed, now: fixed + "One more line.\n"), marked + "One more line.\n")
        XCTAssertEqual(ConflictMarkers.putBack(marked, over: fixed, now: fixed.replacingOccurrences(of: "Start.", with: "Started.")),
                       marked.replacingOccurrences(of: "Start.", with: "Started."))
        // Written in the very place: the words stay in the side they were written in.
        XCTAssertEqual(ConflictMarkers.putBack(marked, over: fixed, now: fixed.replacingOccurrences(of: "B\n", with: "B, later\n")),
                       marked.replacingOccurrences(of: "B\n", with: "B, later\n"))
    }

    func testAConflictMarkerIsNoTitle() {
        let sides = "<<<<<<< this device\n=======\nBring the tape.\n>>>>>>> other\n"
        let bare = IndexedNote(path: "Trip plan.md", source: "Start.\n\n" + sides, layout: .standard)
        XCTAssertEqual(bare.title, "Trip plan")
        XCTAssertTrue(bare.hasConflict)
        XCTAssertEqual(bare.headings.count, 0)
        let written = sides.replacingOccurrences(of: "=======", with: "Bring the map.\n=======")
        XCTAssertEqual(IndexedNote(path: "Trip plan.md", source: written, layout: .standard).title, "Trip plan")
        XCTAssertEqual(IndexedNote(path: "Trip plan.md", source: sides + "\n# Winter\n", layout: .standard).title, "Winter")
        XCTAssertEqual(IndexedNote(path: "a.md", source: "Winter\n======\n", layout: .standard).title, "Winter")
    }

    func testAnAnswerAndItsUndoOnTheFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root), windows = marked.replacingOccurrences(of: "\n", with: "\r\n")
        try Data(windows.utf8).write(to: vault.url(for: "Log.md"))
        // Another place arrived since the page was drawn: nothing is written.
        XCTAssertNil(try vault.answer(.ours, in: "Log.md", shown: marked + marked))
        XCTAssertEqual(try vault.read("Log.md"), windows)
        let answer = try XCTUnwrap(try vault.answer(.ours, in: "Log.md", shown: windows))
        XCTAssertEqual(try vault.read("Log.md"), "# Log\r\n\r\nStart.\r\n\r\nA\r\n\r\nEnd.\r\n")
        try vault.rewrite("Log.md") { $0 + "One more line.\n" }
        try vault.undo(answer, in: "Log.md")
        XCTAssertEqual(try vault.read("Log.md"), windows + "One more line.\r\n")
        // The note is gone: Undo says so and brings nothing back.
        try FileManager.default.removeItem(at: vault.url(for: "Log.md"))
        XCTAssertThrowsError(try vault.undo(answer, in: "Log.md"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: "Log.md").path))
    }
}
