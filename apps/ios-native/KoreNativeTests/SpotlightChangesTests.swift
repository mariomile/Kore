import XCTest
@testable import Kore_Native

final class SpotlightChangesTests: XCTestCase {
    private func note(_ path: String, _ title: String = "A", at seconds: Double = 1) -> NoteSummary {
        NoteSummary(path: path, title: title, preview: "", modified: Date(timeIntervalSince1970: seconds), folder: "")
    }

    func testOnlyChangedNotesAreSentAndGoneOnesDropped() {
        let before = [note("a.md"), note("b.md"), note("c.md")]
        let sent = Dictionary(uniqueKeysWithValues: before.map { ($0.path, NoteSearchIndex.stamp($0)) })
        XCTAssertTrue(NoteSearchIndex.changes(sent: sent, notes: before).send.isEmpty)
        let (send, drop) = NoteSearchIndex.changes(sent: sent, notes: [note("a.md"), note("b.md", "B"), note("d.md")])
        XCTAssertEqual(send.map(\.path), ["b.md", "d.md"])
        XCTAssertEqual(drop, ["c.md"])
    }

    func testFirstTimeSendsEverything() {
        XCTAssertEqual(NoteSearchIndex.changes(sent: [:], notes: [note("a.md"), note("b.md")]).send.count, 2)
    }
}
