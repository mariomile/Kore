import XCTest
import UIKit
@testable import Kore_Native

/// The format bar, the edit menu and ⌘B/⌘I write Markdown through one
/// function: these pin how it wraps, unwraps and leaves the rest alone.
final class InlineFormatTests: XCTestCase {
    /// Applies `kind` to the `[selected]` words of `marked` and returns the
    /// text with the new selection marked the same way.
    private func run(_ kind: InlineFormat, _ marked: String) -> String {
        let open = (marked as NSString).range(of: "[")
        let close = (marked as NSString).range(of: "]")
        let text = marked.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "") as NSString
        let selection = NSRange(location: open.location, length: close.location - open.location - 1)
        guard let edit = kind.toggle(in: text, selection: selection) else { return marked }
        let out = text.replacingCharacters(in: edit.range, with: edit.text) as NSString
        let end = NSMaxRange(edit.selection)
        return out.substring(to: edit.selection.location) + "[" + out.substring(with: edit.selection) + "]" + out.substring(from: end)
    }

    func testWrapsTheSelection() {
        XCTAssertEqual(run(.bold, "a [word] here"), "a **[word]** here")
        XCTAssertEqual(run(.italic, "a [word] here"), "a *[word]* here")
        XCTAssertEqual(run(.strike, "a [word] here"), "a ~~[word]~~ here")
        XCTAssertEqual(run(.code, "a [word] here"), "a `[word]` here")
        XCTAssertEqual(run(.highlight, "a [word] here"), "a ==[word]== here")
    }

    func testUnwrapsWhenTheMarksAreAlreadyThere() {
        XCTAssertEqual(run(.bold, "a **[word]** here"), "a [word] here")
        XCTAssertEqual(run(.bold, "a [**word**] here"), "a [word] here")
        XCTAssertEqual(run(.strike, "a ~~[word]~~ here"), "a [word] here")
    }

    func testBoldAndItalicReadTheRunOfStars() {
        // Italic inside bold adds a star; bold around italic adds two.
        XCTAssertEqual(run(.italic, "a **[word]** here"), "a ***[word]*** here")
        XCTAssertEqual(run(.bold, "a *[word]* here"), "a ***[word]*** here")
        XCTAssertEqual(run(.italic, "a ***[word]*** here"), "a **[word]** here")
        XCTAssertEqual(run(.bold, "a ***[word]*** here"), "a *[word]* here")
    }

    func testSpacesStayOutsideTheMarks() {
        XCTAssertEqual(run(.bold, "a[ word ]here"), "a **[word]** here")
    }

    func testAnEmptySelectionTakesTheWordOrOpensAPair() {
        XCTAssertEqual(run(.bold, "a wo[]rd here"), "a **[word]** here")
        XCTAssertEqual(run(.code, "a []"), "a `[]`")
    }

    func testLinkWrapsTheWords() {
        let text = "read the docs now" as NSString
        let made = InlineFormat.link(in: text, selection: text.range(of: "the docs"), address: "https://kore.app")
        XCTAssertEqual(text.replacingCharacters(in: made.range, with: made.text), "read [the docs](https://kore.app) now")
        let empty = InlineFormat.link(in: text, selection: text.range(of: "docs"), address: nil)
        XCTAssertEqual(empty.text, "[docs]()")
        XCTAssertEqual(empty.selection.location, text.range(of: "docs").location + 7)
    }

    func testWritingToolsLeaveTheMarkdownAlone() {
        let note = """
        ---
        tags: [work]
        ---
        Plain words and a [[Link]] with #tag and `code`.
        See [the docs](https://kore.app) and https://example.com today. ^abc123
        ```swift
        let x = 1
        ```
        """ as NSString
        let ignored = WritingToolsGuard.ignored(in: note, within: NSRange(location: 0, length: note.length)).map { note.substring(with: $0) }
        XCTAssertTrue(ignored[0].hasPrefix("---\ntags"))
        for kept in ["[[Link]]", "#tag", "`code`", "](https://kore.app)", "https://example.com", " ^abc123"] {
            XCTAssertTrue(ignored.contains { $0.contains(kept) }, "\(kept) is protected")
        }
        XCTAssertTrue(ignored.contains { $0.hasPrefix("```swift") })
        XCTAssertFalse(ignored.contains { $0.contains("Plain words") })
        XCTAssertFalse(ignored.contains { $0.contains("the docs") })
    }

    /// Each hardware shortcut reaches the editor as its command (the
    /// simulator in CI has no hardware keyboard, so the key commands are
    /// fired directly).
    func testHardwareShortcutsReachTheEditor() {
        let view = NoteTextView(usingTextLayoutManager: true)
        var got: [NoteTextView.Command] = []
        view.onCommand = { got.append($0) }
        let expected: [(String, UIKeyModifierFlags, NoteTextView.Command)] = [
            ("b", .command, .format(.bold)), ("i", .command, .format(.italic)),
            ("x", [.command, .shift], .format(.strike)), ("e", .command, .format(.code)),
            ("h", [.command, .shift], .format(.highlight)), ("k", .command, .link),
            // Tauri's keys (KB, Meowdown): Cmd-1..6 headings, Cmd-0 text,
            // Shift-Cmd-7/8/9 lists, Option-Shift-Up/Down move, Tab indents.
            ("2", .command, .heading(2)), ("0", .command, .heading(0)),
            ("7", [.command, .shift], .numbers), ("8", [.command, .shift], .bullets),
            ("9", [.command, .shift], .checklist), ("\r", .command, .toggleDone),
            ("\r", [.command, .shift], .circleTask), ("k", [.command, .shift], .wikiLink),
            ("]", .command, .indent), ("[", .command, .outdent),
            ("\t", [], .key(.tab)), ("\t", .shift, .key(.backtab)), ("\r", .shift, .key(.lineBreak)),
            (UIKeyCommand.inputUpArrow, [.alternate, .shift], .moveUp), (UIKeyCommand.inputDownArrow, [.alternate, .shift], .moveDown),
        ]
        let commands = view.keyCommands ?? []
        for (input, flags, command) in expected {
            guard let key = commands.first(where: { $0.input == input && $0.modifierFlags == flags }), let action = key.action else {
                XCTFail("no key command for \(input) \(flags.rawValue)"); continue
            }
            XCTAssertFalse(key.title.isEmpty, "\(input) is titled for the ⌘ overlay")
            view.perform(action, with: key)
            XCTAssertEqual(got.last, command)
        }
    }
}
