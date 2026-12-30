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

    func testDeleteOverAThingSelectsIt() {
        check([
            ("a divider", "one‸\n\n---\n\ntwo", [.forwardDelete], "one\n\n⟦---⟧\n\ntwo"),
            ("a picture", "one‸\n\n![[a.png]]\n\ntwo", [.forwardDelete], "one\n\n⟦![[a.png]]⟧\n\ntwo"),
            ("words join as ever", "one‸\n\ntwo", [.forwardDelete], "one‸two"),
        ])
    }

    func testLettersGoUnderTheThing() {
        check([
            ("a divider", "one\n\n---‸\n\ntwo", [.type("x"), .type("y")], "one\n\n---\n\nxy‸\n\ntwo"),
            ("a picture", "one\n\n![[a.png]]‸\n\ntwo", [.type("x"), .type("y")], "one\n\n![[a.png]]\n\nxy‸\n\ntwo"),
            ("the end of a code block", "```\na\n```‸\n\ntwo", [.type("x"), .type("y")], "```\na\n```\n\nxy‸\n\ntwo"),
            ("more of a divider's own mark", "---‸", [.type("-")], "----‸"),
            ("the language of a new block", "```‸", [.type("s")], "```s‸"),
            ("an address goes on", "https://example.com/a_‸", [.type("b")], "https://example.com/a_b‸"),
            ("bold goes on", "**one**‸", [.type("x")], "**one**x‸"),
        ])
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
        XCTAssertNil(from(3, to: 5, in: table), "in the header")
        XCTAssertNil(from(3, to: under + 3, in: table), "in the row under it")
        XCTAssertNil(from(0, to: 20, in: "```\n" + table + "\n```"), "in code")
    }
}
