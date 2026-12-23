import XCTest
@testable import Kore_Native

/// Find in a note: which words it finds, and where an arrow goes from the caret.
final class NoteMatchesTests: XCTestCase {
    private let note = "Apple pie\n\n- Found page ^page-f0und1\n  - Hidden apple\n\nAn APPLE a day.\n" as NSString

    private func words(_ matches: NoteMatches) -> [String] { matches.ranges.map(note.substring(with:)) }

    func testFindsWordsWhateverTheirCase() {
        XCTAssertEqual(words(NoteMatches(of: "apple", in: note)), ["Apple", "apple", "APPLE"])
        XCTAssertEqual(NoteMatches(of: "", in: note).ranges, [])
        XCTAssertEqual(NoteMatches(of: "pear", in: note).ranges, [])
    }

    func testWhatMakesALineAPageIsNotAWord() {
        XCTAssertEqual(words(NoteMatches(of: "page", in: note)), ["page"], "only the title's own word")
        XCTAssertEqual(NoteMatches(of: "f0und", in: note).ranges, [])
    }

    func testLeavesOutWhatTheEditorHides() {
        let first = NSRange(location: 0, length: 5)
        XCTAssertEqual(words(NoteMatches(of: "apple", in: note) { $0 == first }), ["apple", "APPLE"])
    }

    func testStepsFromTheCaretAndWrapsAtBothEnds() {
        let matches = NoteMatches(of: "apple", in: note)
        let caret = { (at: Int) in NSRange(location: at, length: 0) }
        XCTAssertEqual(matches.step(from: caret(0), forward: true), 0, "a match at the caret is the next one")
        XCTAssertEqual(matches.step(from: matches.ranges[0], forward: true), 1)
        XCTAssertEqual(matches.step(from: matches.ranges[2], forward: true), 0, "past the last, the first")
        XCTAssertEqual(matches.step(from: matches.ranges[1], forward: false), 0)
        XCTAssertEqual(matches.step(from: matches.ranges[0], forward: false), 2, "before the first, the last")
        XCTAssertNil(NoteMatches().step(from: caret(0), forward: true))
    }
}
