import XCTest
@testable import Kore_Native

/// The caret after another device or an agent wrote in the open note.
final class TextChangeTests: XCTestCase {
    private func caret(_ marked: String, now next: String) -> String {
        let at = (marked as NSString).range(of: "|").location
        let moved = TextChange(from: marked.replacingOccurrences(of: "|", with: ""), to: next).caret(at)
        return (next as NSString).replacingCharacters(in: NSRange(location: moved, length: 0), with: "|")
    }

    func testTheCaretStaysByItsWords() {
        XCTAssertEqual(caret("one\ntwo|\nthree", now: "one\nnew\ntwo\nthree"), "one\nnew\ntwo|\nthree", "a line added above")
        XCTAssertEqual(caret("one\ntwo|", now: "one\ntwo\nnew"), "one\ntwo|\nnew", "a line added at the end")
        XCTAssertEqual(caret("one\nold\ntwo|", now: "one\ntwo"), "one\ntwo|", "a line above taken away")
        XCTAssertEqual(caret("- [ ] one\ntwo| words\nthree", now: "- [x] one\ntwo words\nthree\nnew"), "- [x] one\ntwo| words\nthree\nnew", "changed above and below")
        XCTAssertEqual(caret("a\nb|\nc", now: "a\nB\nc"), "a\nB|\nc", "its own line changed")
        XCTAssertEqual(caret("one\ntwo|", now: "one"), "one|", "its own line taken away")
        XCTAssertEqual(caret("one|", now: ""), "|")
    }

    /// Lines alike, empty ones above all, are told apart by those around them.
    func testTheCaretStaysOnItsOwnEmptyLine() {
        XCTAssertEqual(caret("One\n\nTwo\n|\nThree", now: "a: 1\n\nOne\n\nTwo\n\nThree\nend"), "a: 1\n\nOne\n\nTwo\n|\nThree\nend")
        XCTAssertEqual(caret("One\n|\nTwo\n\nThree", now: "a: 1\nb: 2\n\nOne\n\nTwo\n\nThree\nend"), "a: 1\nb: 2\n\nOne\n|\nTwo\n\nThree\nend")
        XCTAssertEqual(caret("- a\n- [ ] \n- b\n- [ ] |\nend", now: "new\n- a\n- [ ] \n- b\n- [ ] \nthe end"), "new\n- a\n- [ ] \n- b\n- [ ] |\nthe end")
    }

    func testASelectionKeepsItsWords() {
        let old = "One\n\nTwo tides turn\n\nThree", new = "a: 1\n\nOne\n\nTwo tides turn\n\nThree\nend"
        let kept = TextChange(from: old, to: new).selection((old as NSString).range(of: "tides turn"))
        XCTAssertEqual((new as NSString).substring(with: kept), "tides turn")
        XCTAssertEqual(TextChange(from: old, to: "").selection(NSRange(location: 4, length: 9)), NSRange(location: 0, length: 0))
    }

    /// A block carried away while another writer changes its note.
    func testABlockIsFoundWhileItsOwnLinesStand() {
        func block(_ old: String, now next: String) -> String? {
            let range = (old as NSString).range(of: "- two\n")
            return TextChange(from: old, to: next).moved(range).map { (next as NSString).substring(with: $0) + "@\($0.location)" }
        }
        let old = "- one\n- two\n- three\n"
        XCTAssertEqual(block(old, now: old), "- two\n@6")
        XCTAssertEqual(block(old, now: "new\n" + old), "- two\n@10", "a line added above")
        XCTAssertEqual(block(old, now: "- one\nnew\n- two\n- three\n"), "- two\n@10", "right over it")
        XCTAssertEqual(block(old, now: "- one\n- two\nnew\n- three\n"), "- two\n@6", "right under it")
        XCTAssertEqual(block(old, now: "- two\n- three\n"), "- two\n@0")
        XCTAssertNil(block(old, now: "- one\n- Two\n- three\n"), "changed itself")
        XCTAssertNil(block(old, now: "- one\n- three\n"), "taken away")
        XCTAssertNil(block(old, now: ""))
        let open = "- one\n- two\n\t- under", all = NSRange(location: 6, length: 14)
        XCTAssertEqual(TextChange(from: open, to: open).moved(all), all, "nothing changed, and no newline at the end")
    }

    /// The same lines, each set in: a place's line is found by its count.
    func testALineIsFoundOnceEveryLineSteps() {
        let old = "- a\n- bcd\nend" as NSString, new = "  - a\n  - bcd\nend" as NSString
        for (offset, start) in [(0, 0), (3, 0), (4, 6), (8, 6), (10, 14), (13, 14)] {
            XCTAssertEqual(new.lineStart(old.lineIndex(at: offset)), start, "\(offset)")
        }
        XCTAssertEqual(("  a\n" as NSString).lineStart(("a\n" as NSString).lineIndex(at: 2)), 4, "past the last newline")
    }

    /// The line at the page's top, once another writer changed the note.
    func testALineIsFoundInTheNewText() {
        func line(_ marked: String, now new: String) -> String {
            let old = marked.replacingOccurrences(of: "|", with: ""), at = (marked as NSString).range(of: "|").location
            return (new as NSString).replacingCharacters(in: NSRange(location: TextChange(from: old, to: new).line(at), length: 0), with: "|")
        }
        XCTAssertEqual(line("one\n|two", now: "one\nnew\ntwo"), "one\nnew\n|two", "written right over it")
        XCTAssertEqual(line("a: 1\n\none\n\n|\ntwo", now: "a: 1\nb: 2\n\none\n\n\ntwo\nend"), "a: 1\nb: 2\n\none\n\n|\ntwo\nend", "an empty line, written over and under")
        XCTAssertEqual(line("one\n|\ntwo", now: "one\n\nnew\n\ntwo"), "one\n\nnew\n|\ntwo", "an empty line goes with the words under it")
        XCTAssertEqual(line("one\n|two\nend", now: "new\none\ntwo words\nend\nlast"), "new\none\n|two words\nend\nlast", "its own words changed")
        XCTAssertEqual(line("one\n|two\nend", now: "one\nend"), "one\n|end", "taken away")
        XCTAssertEqual(line("one\ntwo\n|end", now: "one"), "one|", "taken away with all from there on")
        XCTAssertEqual(line("|one", now: ""), "|")
    }

    func testALineTakenOutIsNotThere() {
        func line(_ marked: String, now new: String) -> String? {
            let old = marked.replacingOccurrences(of: "|", with: ""), at = (marked as NSString).range(of: "|").location
            return TextChange(from: old, to: new).lineThere(at).map { (new as NSString).replacingCharacters(in: NSRange(location: $0, length: 0), with: "|") }
        }
        XCTAssertEqual(line("- Call\n\t- one\n|- Call\n\t- two\nend", now: "new\n- Call\n\t- one\n- Call\n\t- two\nthe end"), "new\n- Call\n\t- one\n|- Call\n\t- two\nthe end", "the second of two alike")
        XCTAssertEqual(line("- Call\n|- Call\nend", now: "- Call\n- Call them\nend"), "- Call\n|- Call them\nend", "its own words changed")
        XCTAssertNil(line("one\n|two\nend", now: "one\nend"))
        XCTAssertNil(line("one\n|two", now: "one"))
    }

    private func write(_ pieces: [TextChange.Stretch], in text: String) -> String {
        pieces.reduce(text) { ($0 as NSString).replacingCharacters(in: $1.range, with: $1.string) }
    }

    /// An agent changes a property and adds a line at the end: the note between
    /// them is not written again.
    func testLinesFarFromEachOtherAreWrittenApart() {
        let between = (1...40).map { "Line \($0) of the log\n" }.joined()
        let old = "status: on\n" + between + "the end", new = "status: off\n" + between + "the end\nand more"
        let change = TextChange(from: old, to: new), pieces = change.stretches(apart: 100), end = (old as NSString).range(of: "the end")
        XCTAssertEqual(pieces, [.init(range: end, string: "the end\nand more"), .init(range: NSRange(location: 0, length: 11), string: "status: off\n")])
        XCTAssertEqual(write(pieces, in: old), new)
        XCTAssertEqual(change.stretches(apart: 2_000), [change.whole], "near each other")
        XCTAssertEqual(TextChange(from: "", to: new).stretches(apart: 100).count, 1, "a note opened")
    }

    /// More lines taken out and put in than are worth telling apart: one piece,
    /// and a line that stood among them keeps its turn.
    func testANoteWrittenAnewIsOnePiece() {
        func note(_ word: String, _ count: Int) -> String { (1...count).map { "\(word) \($0)\n" }.joined() }
        let kept = note("kept", 200), old = note("old", 700) + kept + note("old", 700), new = note("new", 700) + kept + note("new", 700)
        let change = TextChange(from: old, to: new)
        XCTAssertEqual(change.stretches(apart: 100), [change.whole])
        XCTAssertEqual(change.line((old as NSString).range(of: "kept 7\n").location), (new as NSString).range(of: "kept 7\n").location)
    }

    /// Every short text made every other one, whole and in pieces, and back.
    func testEveryChangeMakesTheNewText() {
        let lines = ["", "a", "b", "a b"]
        var texts = [""]
        for _ in 0..<4 { texts = Array(Set(texts + texts.flatMap { text in lines.map { text + "\n" + $0 } })).sorted() }
        // Each against a fixed few, or there are a hundred thousand pairs.
        for old in texts {
            for new in stride(from: 0, to: texts.count, by: 7).map({ texts[$0] }) {
                let change = TextChange(from: old, to: new)
                for pieces in [[change.whole], change.stretches(apart: 0), change.stretches(apart: 2)] where write(pieces, in: old) != new {
                    return XCTFail("\(old.debugDescription) to \(new.debugDescription): \(pieces)")
                }
            }
        }
    }

    /// Every place of every short text, changed into every other: always
    /// where a caret can stand.
    func testTheCaretNeverLandsInsideACharacter() {
        let texts = ["", "ab", "\u{1F600}", "a\u{1F600}b", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "e\u{301}\n\u{1F603}", "\u{1F603}\u{1F600}\nabcdef"]
        for old in texts {
            for next in texts {
                for offset in 0...old.utf16.count {
                    let at = TextChange(from: old, to: next).caret(offset)
                    XCTAssertTrue(String.Index(utf16Offset: at, in: next).samePosition(in: next) != nil, "\(offset) of \(old.debugDescription) is \(at) of \(next.debugDescription)")
                }
            }
        }
    }
}
