import XCTest
@testable import Kore_Native

/// The keys beside what is drawn as one thing: a divider, a picture, a link's
/// card and the end of a code block are never half gone, and no words join
/// them. `‸` is the caret, `⟦ ⟧` a selection.
final class DrawnLineTests: XCTestCase {
    private func check(_ cases: [(id: String, start: String, keys: [NoteKeyCase.Key], expect: String)], line: UInt = #line) {
        for one in cases {
            var note = KeyedNote(one.start)
            note.keepsThingsWhole = true
            for key in one.keys { note.press(key) }
            XCTAssertEqual(note.marked, one.expect, "\(one.id): \(one.start.debugDescription) gave \(note.marked.debugDescription)", line: line)
        }
    }

    func testBackspaceSelectsTheThingThenTakesIt() {
        check([
            ("a divider, at its end", "one\n\n---‸\n\ntwo", [.backspace], "one\n\n⟦---⟧\n\ntwo"),
            ("a divider, from the words under it", "one\n\n---\n\n‸two", [.backspace], "one\n\n⟦---⟧\n\ntwo"),
            ("the second one takes it", "one\n\n---\n\n‸two", [.backspace, .backspace], "one\n\n‸\ntwo"),
            ("a picture, at its end", "one\n\n![[a.png]]‸\n\ntwo", [.backspace], "one\n\n⟦![[a.png]]⟧\n\ntwo"),
            ("a picture, from the words under it", "one\n\n![[a.png]]\n\n‸two", [.backspace], "one\n\n⟦![[a.png]]⟧\n\ntwo"),
            ("the last of two pictures", "![[a.png]] ![](b.png)\n\n‸two", [.backspace], "![[a.png]] ⟦![](b.png)⟧\n\ntwo"),
            ("a picture among words", "one ![[a.png]]‸ two", [.backspace], "one ⟦![[a.png]]⟧ two"),
            ("a link's card, from the words under it", "one\n\nhttps://example.com/a\n\n‸two", [.backspace], "one\n\n⟦https://example.com/a⟧\n\ntwo"),
        ])
    }

    func testBackspaceAsEver() {
        check([
            ("an address under its caret", "https://example.com/ab‸", [.backspace], "https://example.com/a‸"),
            ("dashes in code", "```\n---‸\n```", [.backspace], "```\n--‸\n```"),
            ("a note, no picture", "![[Other]]‸", [.backspace], "![[Other]‸"),
        ])
    }

    /// An arrow selects it too: a letter never writes over it.
    func testLettersOnASelectedThingGoUnderIt() {
        check([
            ("a divider", "one\n\n⟦---⟧\n\ntwo", [.type("x")], "one\n\n---\n\nx‸\n\ntwo"),
            ("a picture", "one\n\n⟦![[a.png]]⟧\n\ntwo", [.type("x")], "one\n\n![[a.png]]\n\nx‸\n\ntwo"),
            ("the first of two", "⟦![[a.png]]⟧ ![](b.png)", [.type("x")], "![[a.png]] ![](b.png)\nx‸"),
            ("a card", "⟦https://example.com/a⟧\n\ntwo", [.type("x")], "https://example.com/a\n\nx‸\n\ntwo"),
            ("Return", "one\n\n⟦---⟧\n\ntwo", [.enter], "one\n\n---\n\n‸\ntwo"),
            ("a picture among words is written over", "one ⟦![[a.png]]⟧ two", [.type("x")], "one x‸ two"),
        ])
    }

    func testDeleteOverAThingSelectsIt() {
        check([
            ("a divider", "one‸\n\n---\n\ntwo", [.forwardDelete], "one\n\n⟦---⟧\n\ntwo"),
            ("a picture", "one‸\n\n![[a.png]]\n\ntwo", [.forwardDelete], "one\n\n⟦![[a.png]]⟧\n\ntwo"),
            ("words as ever, the break first", "one‸\n\ntwo", [.forwardDelete], "one‸\ntwo"),
        ])
    }

    func testLettersGoUnderTheThing() {
        check([
            ("a divider", "one\n\n---‸\n\ntwo", [.type("x"), .type("y")], "one\n\n---\n\nxy‸\n\ntwo"),
            ("a picture", "one\n\n![[a.png]]‸\n\ntwo", [.type("x"), .type("y")], "one\n\n![[a.png]]\n\nxy‸\n\ntwo"),
            ("the end of a code block", "```\na\n```‸\n\ntwo", [.type("x"), .type("y")], "```\na\n```\n\nxy‸\n\ntwo"),
            ("more of a divider's own mark", "---‸", [.type("-")], "----‸"),
            ("words in bold italic", "***‸", [.type("b")], "***b‸"),
            ("a divider with spaces", "* * *‸", [.type("b")], "* * *\n\nb‸"),
            ("the language of a new block", "```‸", [.type("s")], "```s‸"),
            ("an address goes on", "https://example.com/a_‸", [.type("b")], "https://example.com/a_b‸"),
            ("bold goes on", "**one**‸", [.type("x")], "**one**x‸"),
        ])
    }

    /// A file written on Windows has two characters for a newline.
    func testBackspaceUnderAThingInAWindowsFile() {
        let text = "one\r\n---\r\ntwo" as NSString, at = text.range(of: "two").location
        let page = NoteKeys.Page(text: text, selection: NSRange(location: at, length: 0), keepsThingsWhole: true)
        let done = NoteKeys.press(.delete(NSRange(location: at - 2, length: 2)), on: page, open: .init())
        XCTAssertEqual(done?.edits.count, 0)
        XCTAssertEqual(done?.selection, text.range(of: "---"))
    }

    /// What a zoom does not show is not selected from inside it.
    func testBackspaceInAZoomLeavesTheDividerOverIt() {
        for zoomed in ["- two", "## two", "two"] {
            let text = "one\n\n---\n\n\(zoomed)" as NSString, zoom = text.range(of: zoomed), words = text.range(of: "two").location
            for at in Set([zoom.location, words]) {
                let page = NoteKeys.Page(text: text, selection: NSRange(location: at, length: 0), keepsThingsWhole: true)
                let done = NoteKeys.press(.delete(NSRange(location: at - 1, length: 1)), on: page, open: .init(zoom: zoom))
                XCTAssertEqual(done.map { $0.selection.location >= zoom.location } ?? true, true, "\(zoomed) at \(at)")
            }
        }
    }

    /// No mark of bold takes a thing apart.
    func testNoFormatOverAThing() {
        for thing in ["---", "![[a.png]]", "![](a.png)"] {
            let text = "one\n\n\(thing)\n\ntwo" as NSString
            XCTAssertNil(InlineFormat.bold.toggle(in: text, selection: text.range(of: thing)), thing)
        }
    }

    /// The row of dashes under a header is out of sight: the arrows pass it.
    func testTheCaretPassesTheRowOfDashes() {
        let head = "| ab | cd |\n", dashes = "| -- | -- |\n", row = "| e | fgh |"
        func from(_ start: Int, to at: Int, in text: String) -> Int? { TableKeys.pastDashes(at, from: start, in: text as NSString) }
        let table = head + dashes + row, under = (head + dashes as NSString).length, middle = (head as NSString).length + 4
        XCTAssertEqual(from(3, to: middle, in: table), under + 3, "down, in the first column")
        XCTAssertEqual(from(8, to: middle, in: table), under + 7, "down, in the second")
        XCTAssertEqual(from(under + 7, to: middle, in: table), 8, "up, in the second")
        XCTAssertEqual(from(under + 9, to: middle, in: table), 9, "up, past the header's shorter words")
        XCTAssertEqual(from(3, to: middle, in: head + dashes + "\ntwo"), under, "down, with no row under it")
        XCTAssertEqual(from(3, to: middle, in: String((head + dashes).dropLast())), 3, "down, at the note's end")
        XCTAssertEqual(from(middle - 5, to: middle - 4, in: table), under + 2, "right, off the header's last pipe")
        XCTAssertEqual(from(under, to: middle, in: table), 9, "left, off the first pipe of the row under it")
        XCTAssertEqual(from(3, to: middle, in: head + dashes + "| 😀x | f |"), under + 2, "never inside an emoji")
        XCTAssertNil(from(middle - 1, to: middle, in: table), "in the dashes, being written")
        XCTAssertNil(from(3, to: 5, in: table), "in the header")
        XCTAssertNil(from(3, to: under + 3, in: table), "in the row under it")
        XCTAssertNil(from(0, to: 20, in: "```\n" + table + "\n```"), "in code")
    }
}
