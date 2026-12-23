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
        XCTAssertEqual(ConflictMarkers.name(of: .init(label: "Studio Mac", text: ""), first: true), "Studio Mac")
        XCTAssertEqual(ConflictMarkers.name(of: .init(label: "this device", text: ""), first: true), "First version")
        XCTAssertEqual(ConflictMarkers.name(of: .init(label: "other device", text: ""), first: false), "Second version")
    }

    func testUndoKeepsWhatWasWrittenSince() {
        let fixed = ConflictMarkers.resolve(marked, keep: .theirs)
        XCTAssertEqual(ConflictMarkers.putBack(marked, over: fixed, now: fixed), marked)
        let since = ConflictMarkers.putBack(marked, over: fixed, now: fixed + "One more line.\n")
        XCTAssertTrue(since.hasPrefix(marked), since)
        XCTAssertTrue(since.hasSuffix("One more line.\n"), since)
    }
}
