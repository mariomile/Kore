import XCTest
@testable import Kore_Native

/// Quick Open's empty query (Astra report 04): the newest 30 by open or edit,
/// in one pass, exactly as sorting the whole vault would list them, ties
/// included.
final class RecentNotesTests: XCTestCase {
    private func note(_ i: Int, modified: Date) -> NoteSummary {
        NoteSummary(path: "n\(i).md", title: "n\(i)", preview: "", modified: modified, folder: "")
    }

    func testMatchesAStableSortOfTheWholeVault() {
        var generator = SystemRandomNumberGenerator()
        for round in 0..<20 {
            let base = Date(timeIntervalSince1970: 1_700_000_000)
            // Few distinct times, so many ties.
            let notes = (0..<(round * 37 + 5)).map { note($0, modified: base.addingTimeInterval(Double(Int.random(in: 0..<12, using: &generator)) * 60)) }
            var opens: [String: Date] = [:]
            for item in notes where Bool.random(using: &generator) { opens[item.path] = base.addingTimeInterval(Double(Int.random(in: 0..<12, using: &generator)) * 60) }
            let date = { (n: NoteSummary) in opens[n.path] ?? n.modified }
            let expected = notes.enumerated().sorted { a, b in
                date(a.element) != date(b.element) ? date(a.element) > date(b.element) : a.offset < b.offset
            }.prefix(30).map(\.element.path)
            XCTAssertEqual(RecentNotes.top(notes, opens: opens, limit: 30).map(\.path), Array(expected), "round \(round)")
        }
    }

    func testFewerNotesThanTheLimit() {
        let base = Date(timeIntervalSince1970: 0)
        let notes = [note(0, modified: base), note(1, modified: base.addingTimeInterval(5))]
        XCTAssertEqual(RecentNotes.top(notes, opens: [:], limit: 30).map(\.path), ["n1.md", "n0.md"])
        XCTAssertTrue(RecentNotes.top([], opens: [:], limit: 30).isEmpty)
    }
}
