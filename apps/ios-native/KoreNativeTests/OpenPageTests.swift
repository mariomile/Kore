import XCTest
@testable import Kore_Native

/// Keys inside an open page: the rules are the note's own (`NoteKeyCase`), and
/// what they write stays under the page's line in the file.
final class OpenPageTests: XCTestCase {
    /// What `keys` leave in `note`, `‸` the caret, with the page of its first line open.
    private func press(_ keys: [NoteKeyCase.Key], in note: String, page line: String = "- Trip") -> String {
        var (text, selection) = NoteKeyCase.parse(note)
        guard var zoom = BlockModel.zoomRange(in: text as NSString, at: (text as NSString).range(of: line).location) else { return "no page" }
        for key in keys {
            // The page grows with what is written in it.
            let length = (text as NSString).length
            defer { zoom.length += (text as NSString).length - length }
            guard let page = OpenPage(zoom, in: text as NSString) else { return "no page" }
            var range = selection.length > 0 ? selection : NSRange(location: selection.location - (key == .backspace ? 1 : 0), length: 1)
            if case .pick = key { range = NoteKeyCase.slash(in: text as NSString, at: selection) }
            let pressed = key.pressed(deleting: range)
            guard let outcome = page.press(pressed, on: .init(text: text as NSString, selection: selection)) else {
                // As a plain text view.
                var typed = ""
                if case .type(let words) = key { typed = words }
                let over = pressed == .delete(range) ? range : selection
                text = (text as NSString).replacingCharacters(in: over, with: typed)
                selection = NSRange(location: over.location + (typed as NSString).length, length: 0)
                continue
            }
            for edit in outcome.edits { text = (text as NSString).replacingCharacters(in: edit.range, with: edit.text) }
            selection = outcome.selection
        }
        return NoteKeyCase.mark(text, selection)
    }

    func testEveryKeyInAPageLeavesWhatTheTableSays() {
        for (page, row) in NoteKeyCase.inPage {
            let left = press(row.keys, in: row.start, page: page)
            XCTAssertEqual(left, row.expect, "\(row.id): \(row.start.debugDescription) gave \(left.debugDescription)")
        }
    }

    /// A page that is one block of the note: its title keeps what makes it a
    /// page, and Return goes in it when it is open there, under it when closed.
    func testKeysInTheTitleOfAPageInTheNote() {
        let page = "- Trip‸ ^page-ab12cd\n  - Hotel\n- Next", outer = "- Italy ^page-zz99zz\n  - Trip‸ ^page-ab12cd\n    - Hotel\n  - Next"
        let rows: [(note: String, key: NoteKeyCase.Key, open: Bool, left: String)] = [
            (page, .enter, true, "- Trip ^page-ab12cd\n  - ‸\n  - Hotel\n- Next"),
            (page, .enter, false, "- Trip ^page-ab12cd\n  - Hotel\n- ‸\n- Next"),
            (outer, .enter, true, "- Italy ^page-zz99zz\n  - Trip ^page-ab12cd\n    - ‸\n    - Hotel\n  - Next"),
            (outer, .enter, false, "- Italy ^page-zz99zz\n  - Trip ^page-ab12cd\n    - Hotel\n  - ‸\n  - Next"),
            ("- ‸Trip ^page-ab12cd\n  - Hotel", .enter, true, "- \n- ‸Trip ^page-ab12cd\n  - Hotel"),
            ("- ‸Trip ^page-ab12cd\n  - Hotel", .enter, false, "- \n- ‸Trip ^page-ab12cd\n  - Hotel"),
            ("- Tr‸ip ^page-ab12cd\n  - Hotel", .enter, true, "- Tr ^page-ab12cd\n  - ‸ip\n  - Hotel"),
            ("- ‸Trip ^page-ab12cd\n  - Hotel", .backspace, true, "- ‸Trip ^page-ab12cd\n  - Hotel"),
            ("- ‸Trip ^page-ab12cd\n  - Hotel", .backspace, false, "- ‸Trip ^page-ab12cd\n  - Hotel"),
            (page, .forwardDelete, true, page),
            (page, .forwardDelete, false, page),
            (page, .backspace, false, "- Tri‸ ^page-ab12cd\n  - Hotel\n- Next"),
            ("- Trip ^page-ab12cd\n  ‸plan\n- Next", .backspace, true, "- Trip ^page-ab12cd\n  ‸plan\n- Next"),
            ("- a\n- Trip‸ ^page-ab12cd\n  - Hotel", .tab, true, "- a\n  - Trip‸ ^page-ab12cd\n    - Hotel"),
        ]
        for zoomed in [false, true] {
            for (note, key, isOpen, left) in rows where !zoomed || note == outer { check(key, in: note, open: isOpen, zoomed: zoomed, leaves: left) }
        }
    }

    /// `key` in a note with the page `ab12cd` open where it is, or closed.
    private func check(_ key: NoteKeyCase.Key, in note: String, open isOpen: Bool, zoomed: Bool = false, leaves left: String, line: UInt = #line) {
        var (text, selection) = NoteKeyCase.parse(note)
        let all = NSRange(location: 0, length: (text as NSString).length)
        let range = selection.length > 0 ? selection : NSRange(location: selection.location - (key == .backspace ? 1 : 0), length: 1)
        let pressed = key.pressed(deleting: range), open = PageBlocks.Open(zoom: zoomed ? all : nil, inPlace: isOpen ? ["page-ab12cd"] : [])
        if let done = NoteKeys.press(pressed, on: .init(text: text as NSString, selection: selection), open: open) {
            for edit in done.edits { text = (text as NSString).replacingCharacters(in: edit.range, with: edit.text) }
            selection = done.selection
        } else {
            // As a plain text view.
            var typed = ""
            if case .type(let words) = key { typed = words }
            let over = pressed == .delete(range) ? range : selection
            text = (text as NSString).replacingCharacters(in: over, with: typed)
            selection = NSRange(location: over.location + (typed as NSString).length, length: 0)
        }
        XCTAssertEqual(NoteKeyCase.mark(text, selection).debugDescription, left.debugDescription, "\(key), open \(isOpen), zoomed \(zoomed): \(note.debugDescription)", line: line)
    }

    /// No line joins a page's title or the lines it hides.
    func testNoDeleteAtTheCaretTakesAPageApart() {
        let trip = "- Trip ^page-ab12cd\n  - Hotel"
        for isOpen in [false, true] {
            check(.forwardDelete, in: "Before‸\n\(trip)", open: isOpen, leaves: "Before‸\n\(trip)")
            check(.forwardDelete, in: "- One‸\n\(trip)", open: isOpen, leaves: "- One‸\n\(trip)")
            // A line with nothing on it goes, next to a page too.
            check(.backspace, in: "Before\n\n‸\n\(trip)", open: isOpen, leaves: "Before‸\n\n\(trip)")
        }
        check(.backspace, in: "\(trip)\n‸Next", open: false, leaves: "\(trip)\n‸Next")
        check(.backspace, in: "\(trip)\n- ‸Next", open: false, leaves: "\(trip)\n‸Next")
        check(.backspace, in: "\(trip)\n‸", open: false, leaves: "- Trip‸ ^page-ab12cd\n  - Hotel")
        check(.backspace, in: "\(trip)\n‸Next", open: true, leaves: "\(trip)‸Next")
        check(.backspace, in: "- Trip ^page-ab12cd\n  ‸\n  - Hotel", open: true, leaves: "- Trip‸ ^page-ab12cd\n  - Hotel")
        // A page inside an open one is a page of its own.
        let inner = "- Trip ^page-ab12cd\n  - Hotel ^page-zz99zz\n    - Room"
        check(.forwardDelete, in: inner.replacingOccurrences(of: "Trip", with: "Trip‸"), open: true, leaves: inner.replacingOccurrences(of: "Trip", with: "Trip‸"))
        // The numbers after it count on across an open page.
        check(.backspace, in: "1. a\n2. ‸b\n   \(trip.replacingOccurrences(of: "\n", with: "\n   "))\n3. c", open: true,
              leaves: "1. a\n‸b\n   \(trip.replacingOccurrences(of: "\n", with: "\n   "))\n3. c")
    }

    /// Over a part of a page a key takes the words picked, and leaves what
    /// makes it a page and what it hides; over all of it, all of it.
    func testAKeyOverAPartOfAPageSparesTheRest() {
        let tail = " ^page-ab12cd\n  - Hotel"
        check(.backspace, in: "Be⟦fore\n- Tr⟧ip\(tail)", open: false, leaves: "Be‸\n- ip\(tail)")
        check(.backspace, in: "Be⟦fore\n- Tr⟧ip\(tail)", open: true, leaves: "Be‸\n- ip\(tail)")
        check(.type("x"), in: "Be⟦fore\n- Tr⟧ip\(tail)", open: false, leaves: "Bex‸\n- ip\(tail)")
        check(.enter, in: "Be⟦fore\n- Tr⟧ip\(tail)", open: false, leaves: "Be\n\n‸\n- ip\(tail)")
        check(.backspace, in: "Be⟦fore\n⟧- Trip\(tail)", open: false, leaves: "Be‸\n- Trip\(tail)")
        check(.backspace, in: "⟦Before\n⟧- Trip\(tail)", open: false, leaves: "‸- Trip\(tail)")
        check(.backspace, in: "- Tr⟦ip\(tail)\nNe⟧xt", open: false, leaves: "- Tr‸\(tail)\nxt")
        check(.type("x"), in: "- Tr⟦ip\(tail)\n- Ne⟧xt", open: false, leaves: "- Trx‸\(tail)\n- xt")
        check(.backspace, in: "- Tr⟦ip ^page-ab12cd\n  - Ho⟧tel", open: true, leaves: "- Tr‸ ^page-ab12cd\n  - tel")
        check(.backspace, in: "- ⟦Trip⟧\(tail)", open: false, leaves: "- ‸\(tail)")
        check(.backspace, in: "Be⟦fore\n- Trip\(tail)⟧\nNext", open: false, leaves: "Be‸\nNext")
        check(.backspace, in: "Be⟦fore\n- Trip\(tail)\nNe⟧xt", open: false, leaves: "Be‸xt")
        // Two pages, each with a part picked.
        check(.backspace, in: "- Tr⟦ip\(tail)\n- It⟧aly ^page-zz99zz\n  - Rome", open: false, leaves: "- Tr‸\(tail)\n- aly ^page-zz99zz\n  - Rome")
    }

    /// A view does all of its work after each edit: a long list that counts on is one.
    func testALongListCountsOnInOneEdit() throws {
        let items = { (numbers: ClosedRange<Int>) in numbers.map { "  \($0). a" }.joined(separator: "\n") }
        let note = "- Trip\n\(items(1...200))" as NSString, caret = NSRange(location: note.range(of: "1. a").location + 4, length: 0)
        let done = try XCTUnwrap(OpenPage(NSRange(location: 0, length: note.length), in: note)?.press(.enter, on: .init(text: note, selection: caret)))
        XCTAssertEqual(done.edits.count, 2)
        let left = done.edits.reduce(note) { $0.replacingCharacters(in: $1.range, with: $1.text) as NSString }
        XCTAssertEqual(NoteKeyCase.mark(left as String, done.selection), "- Trip\n  1. a\n  2. ‸\n\(items(3...201))")
    }

    /// Every pair of blocks in a page, every caret and key: what is written is
    /// the page's, and leaves on it what the same key leaves in a note.
    func testAPageTakesEveryKeyAsANoteDoes() {
        for inside in KeyedNote.pairs {
            for (hang, after) in [("  ", "\nAfter"), ("\t", "")] {
                let nested = inside.components(separatedBy: "\n").map { $0.isEmpty ? "" : hang + $0 }.joined(separator: "\n")
                let note = "- Trip ^page-ab12cd\n\(nested)\(after)" as NSString
                let first = ("- Trip ^page-ab12cd\n" as NSString).length
                let zoom = NSRange(location: 0, length: note.length - (after.isEmpty ? 0 : 5))
                guard let page = OpenPage(zoom, in: note) else { return XCTFail("no page") }
                for caret in 0...(inside as NSString).length {
                    let lines = (inside as NSString).substring(to: caret).components(separatedBy: "\n")
                    let all = inside.components(separatedBy: "\n")
                    let passed = all.prefix(lines.count).filter { !$0.isEmpty }.count
                    let at = NSRange(location: first + caret + passed * (hang as NSString).length, length: 0)
                    for key in [NoteKeys.Key.enter, .lineBreak, .tab, .backtab, .numbered, .type(" "), .type("x")] {
                        guard let done = page.press(key, on: .init(text: note, selection: at)) else { continue }
                        var left = note
                        for edit in done.edits { left = left.replacingCharacters(in: edit.range, with: edit.text) as NSString }
                        let story = "\(key) in \(NoteKeyCase.mark(note as String, at).debugDescription) gave \(NoteKeyCase.mark(left as String, done.selection).debugDescription)"
                        XCTAssertTrue(left.hasPrefix("- Trip ^page-ab12cd\n") && (left as String).hasSuffix(after), story)
                        let rows = left.substring(with: NSRange(location: first, length: left.length - first - (after as NSString).length)).components(separatedBy: "\n")
                        XCTAssertTrue(rows.allSatisfy { $0.isEmpty || $0.hasPrefix(hang) }, "\(story): a line left the page")
                    }
                }
            }
        }
    }
}

extension NoteKeyCase {
    /// The same keys with a page open, or a section zoomed: the line that
    /// heads it, then what each key leaves in the whole note.
    static let inPage: [(page: String, row: NoteKeyCase)] = [
        ("- Trip", NoteKeyCase("Return in the title 1", "- Trip‸ ^page-ab12cd\n- Next\n", .enter, gives: "- Trip ^page-ab12cd\n  - ‸\n- Next\n")),
        ("- Trip", NoteKeyCase("Return in the title 2", "- Trip ‸plan ^page-ab12cd\n\t- Old\n", .enter, gives: "- Trip  ^page-ab12cd\n\t- ‸plan\n\t- Old\n")),
        ("- Trip", NoteKeyCase("Return under the title 1", "- Trip\n  - One‸\n- Next", .enter, gives: "- Trip\n  - One\n  - ‸\n- Next")),
        ("- Trip", NoteKeyCase("Return under the title 2", "- Trip\n  - ‸\n- Next", .enter, gives: "- Trip\n\n  ‸\n- Next")),
        ("- Trip", NoteKeyCase("Return under the title 3", "- Trip\n  1. One‸\n  2. Two\n", .enter, gives: "- Trip\n  1. One\n  2. ‸\n  3. Two\n")),
        ("- Trip", NoteKeyCase("Return under the title 4", "- Trip\n  words‸\n- Next", .enter, .type("x"), gives: "- Trip\n  words\n  x‸\n- Next")),
        ("- Trip", NoteKeyCase("Return under the title 5", "- Trip\n  wo‸rds\n", .enter, gives: "- Trip\n  wo\n  ‸rds\n")),
        ("- Trip", NoteKeyCase("Return under the title 6", "- Trip\n  ## Head‸\n", .enter, gives: "- Trip\n  ## Head\n  - ‸\n")),
        ("- Trip", NoteKeyCase("Return under the title 7", "- Trip\n\t- One\n\t\t- ‸", .enter, gives: "- Trip\n\t- One\n\t- ‸")),
        ("- Trip", NoteKeyCase("Return under the title 8", "- Trip\n  > a‸", .enter, gives: "- Trip\n  > a\n  > ‸")),
        ("- Trip", NoteKeyCase("code 1", "- Trip\n  ```\n  let a‸\n  ```\n", .enter, .type("b"), gives: "- Trip\n  ```\n  let a\n  b‸\n  ```\n")),
        ("- Trip", NoteKeyCase("code 2", "- Trip\n  ```\n  a:\n  ‸- b\n  ```\n", .backspace, gives: "- Trip\n  ```\n  a:‸- b\n  ```\n")),
        ("- Trip", NoteKeyCase("code 3", "- Trip\n  ~~~\n  a‸\n  ~~~\n", .enter, .type("b"), gives: "- Trip\n  ~~~\n  a\n  b‸\n  ~~~\n")),
        ("- Trip", NoteKeyCase("code 4", "- Trip\n  ~~~\n  a:\n  ‸- b\n  ~~~\n", .backspace, gives: "- Trip\n  ~~~\n  a:‸- b\n  ~~~\n")),
        ("- Trip", NoteKeyCase("a table 1", "- Trip\n  | a |\n  |---|\n  | 1‸ |\n- Next", .enter, .backspace, .type("x"), gives: "- Trip\n  | a |\n  |---|\n  | 1x‸ |\n- Next")),
        ("- Trip", NoteKeyCase("a table 2", "- Trip\n  | a |\n  |---|\n  | 1 |\n\n  ‸x\n- Next", .backspace, gives: "- Trip\n  | a |\n  |---|\n  | 1‸ |\n\n  x\n- Next")),
        ("- Trip", NoteKeyCase("the whole page 1", "⟦- Trip ^page-ab12cd\n  - One⟧\n\nAfter", .backspace, gives: "- ‸^page-ab12cd\n\nAfter")),
        ("- Trip", NoteKeyCase("the whole page 2", "⟦- Trip ^page-ab12cd\n  - One⟧\n\nAfter", .enter, gives: "- ^page-ab12cd\n  - ‸\n\nAfter")),
        ("- Trip", NoteKeyCase("the whole page 3", "⟦- Trip ^page-ab12cd\n  - One⟧\n\nAfter", .type("x"), gives: "- x‸ ^page-ab12cd\n\nAfter")),
        ("- Trip", NoteKeyCase("a block in it 1", "- Trip\n⟦  - One\n⟧  - Two\n- Next", .type("x"), .type("y"), gives: "- Trip\n  - xy‸\n  - Two\n- Next")),
        ("- Trip", NoteKeyCase("a block in it 2", "- Trip\n  - One\n⟦  - Two\n⟧- Next", .type("x"), gives: "- Trip\n  - One\n  - x‸\n- Next")),
        ("- Trip", NoteKeyCase("a block in it 3", "- Trip\n⟦\twords\n⟧\t- Two\n", .type("x"), gives: "- Trip\n\tx‸\n\t- Two\n")),
        ("- Trip", NoteKeyCase("an empty line 1", "- Trip\n  - One\n  - ‸", .enter, .enter, .type("x"), gives: "- Trip\n  - One\n\n\n  x‸")),
        ("- Trip", NoteKeyCase("Tab 1", "- Trip\n  - One\n  - Two‸\n    - Three\n", .tab, gives: "- Trip\n  - One\n    - Two‸\n      - Three\n")),
        ("- Trip", NoteKeyCase("Tab 2", "- Trip\n\t- One\n\t- Two‸", .tab, gives: "- Trip\n\t- One\n\t\t- Two‸")),
        ("- Trip", NoteKeyCase("Tab 3", "- Trip\n  - One‸\n", .backtab, gives: "- Trip\n  - One‸\n")),
        ("- Trip", NoteKeyCase("Tab 4", "- Trip\n  - One‸\n", .tab, gives: "- Trip\n  - One‸\n")),
        ("- Trip", NoteKeyCase("Tab 5", "- Trip‸\n  - One\n", .tab, gives: "- Trip‸\n  - One\n")),
        ("- Trip", NoteKeyCase("Tab 6", "- Trip\n  - One\n    - Two‸\n", .backtab, gives: "- Trip\n  - One\n  - Two‸\n")),
        ("- Trip", NoteKeyCase("Backspace 1", "- ‸Trip\n  - One\n", .backspace, gives: "- ‸Trip\n  - One\n")),
        ("- Trip", NoteKeyCase("Backspace 2", "- Trip\n  - ‸One\n", .backspace, gives: "- Trip\n  ‸One\n")),
        ("- Trip", NoteKeyCase("Backspace 3", "- Trip\n  one\n  ‸two\n", .backspace, gives: "- Trip\n  one‸two\n")),
        ("- Trip", NoteKeyCase("Backspace 4", "- Trip ^page-ab12cd\n  ‸plan ^x1y2z3\n", .backspace, gives: "- Trip‸plan ^page-ab12cd\n")),
        ("- ^page", NoteKeyCase("Backspace 5", "- ^page-ab12cd\n  ‸Trip\n", .backspace, gives: "- ‸Trip ^page-ab12cd\n")),
        ("- Trip", NoteKeyCase("Backspace 6", "- Trip\n  one\n\n  ‸two\n", .backspace, gives: "- Trip\n  one‸two\n")),
        ("- Trip", NoteKeyCase("Backspace 7", "- Trip ^page-ab12cd\n\n  ‸plan\n", .backspace, gives: "- Trip‸plan ^page-ab12cd\n")),
        ("- Trip", NoteKeyCase("Delete 1", "- Trip‸ ^page-ab12cd\n  - One\n", .forwardDelete, gives: "- Trip‸One ^page-ab12cd\n")),
        ("- Trip", NoteKeyCase("Delete 2", "- Trip\n  - One‸\n  - [ ] Two\n", .forwardDelete, gives: "- Trip\n  - One‸Two\n")),
        ("- Trip", NoteKeyCase("Delete 3", "- Trip\n  one‸\n  two\n", .forwardDelete, gives: "- Trip\n  one‸two\n")),
        ("- Trip", NoteKeyCase("Delete 4", "- Trip\n  one‸\n- Next\n", .forwardDelete, gives: "- Trip\n  one‸\n- Next\n")),
        ("- Trip", NoteKeyCase("a pick 1", "- Trip /todo‸ ^page-ab12cd\n  - One\n", .pick(.todo), gives: "- Trip ‸ ^page-ab12cd\n  - One\n")),
        ("- Trip", NoteKeyCase("a pick 2", "- Trip /table‸ ^page-ab12cd\n- Next\n", .pick(.table), gives: "- Trip  ^page-ab12cd\n\n  | ⟦Column 1⟧ | Column 2 |\n  | --- | --- |\n  |  |  |\n  |  |  |\n  |  |  |\n- Next\n")),
        ("- Trip", NoteKeyCase("a pick 3", "- Trip\n  - One\n  - /todo‸\n", .pick(.todo), gives: "- Trip\n  - One\n  - [ ] ‸\n")),
        ("- Trip", NoteKeyCase("a pick 4", "- Trip\n  - One\n  /code‸\n- Next", .pick(.code), gives: "- Trip\n  - One\n  ```\n  ‸\n  ```\n- Next")),
        ("- Trip", NoteKeyCase("a pick 5", "- Trip\n  a /link‸\n", .pick(.link), gives: "- Trip\n  a [[‸]]\n")),
        ("- Trip", NoteKeyCase("numbers 1", "- Trip‸ ^page-ab12cd\n  - One\n", .numbers, gives: "- Trip‸ ^page-ab12cd\n  - One\n")),
        ("- Trip", NoteKeyCase("numbers 2", "- Trip\n  **1. One**\n\n  text\n\n  **2. Two‸**\n- Next\n", .numbers, gives: "- Trip\n  1. **One**\n\n     text\n\n  2. **Two‸**\n- Next\n")),
        ("- Trip", NoteKeyCase("numbers 3", "- Tr⟦ip ^page-ab12cd\n  - One\n  - Two⟧\n- Next\n", .numbers, gives: "- Trip ^page-ab12cd\n  ⟦1. One\n  2. Two⟧\n- Next\n")),
        ("## Plan", NoteKeyCase("a section 1", "a\n\n## Plan\n- b‸\n\n## Next\n", .enter, gives: "a\n\n## Plan\n- b\n- ‸\n\n## Next\n")),
        ("## Plan", NoteKeyCase("a section 2", "a\n\n## ‸Plan\n- b\n", .enter, gives: "a\n\n## ‸Plan\n- b\n")),
    ]
}
