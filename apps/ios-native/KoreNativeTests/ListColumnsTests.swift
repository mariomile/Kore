import XCTest
@testable import Kore_Native

/// Where the lines of a list start (EditorCore/ListColumns), one rule for both
/// apps. Each line of a note is written with where it starts and where its
/// words do; `·` is a line that starts where it is typed.
final class ListColumnsTests: XCTestCase {
    /// A step of 10; a number takes 4 a digit and 4 more: 100 is the first to need more.
    private let sizes = ListColumns.Sizes(step: 10, digit: 4, tail: 0)

    private func columns(_ text: String, sizes: ListColumns.Sizes? = nil) -> ListColumns {
        ListColumns(text as NSString, skipping: BlockModel.protectedRanges(text as NSString), sizes: sizes ?? self.sizes)
    }

    private func check(_ note: String, file: StaticString = #filePath, at: UInt = #line) {
        let rows = note.components(separatedBy: "\n").map { $0.components(separatedBy: "|") }
        let text = rows.map { $0[1] }.joined(separator: "\n") as NSString
        let columns = columns(text as String)
        var location = 0
        let found = rows.map { row -> String in
            defer { location += (row[1] as NSString).length + 1 }
            let line = columns.line(at: location)
            let place = line.map { $0.start == $0.words ? "\(Int($0.start))" : "\(Int($0.start)) \(Int($0.words))" } ?? "·"
            return "\(place)|\(row[1])"
        }
        XCTAssertEqual(found.joined(separator: "\n"), note, file: file, line: at)
    }

    func testAMarkStartsUnderTheWordsOfTheItemItIsIn() {
        check("""
        0 10|- a
        10 20|  1. b
        20 30|     - [ ] c
        10 20|  2. d
        0 10|- e
        ·|words
        """)
    }

    /// Two spaces, four or a tab are one level alike.
    func testHowFarInTheFileSetsAnItemOnlySaysWhichHoldsIt() {
        check("0 10|- a\n10 20|    - b\n20 30|        - c\n10 20|    - d")
        check("0 10|- a\n10 20|\t- b\n20 30|\t\t- c")
        check("0 10|1. a\n10 20|   - b\n0 10|2. c")
    }

    /// On the Mac a page's card has a sheet beside its words: what is in the
    /// page starts under the words, the items around it where they did.
    func testWhatIsInAPageStartsUnderItsWords() {
        let text = "- a\n- Trip ^page-ab12cd\n  - Hotel\n  words\n- b\n  - c"
        let page = columns(text, sizes: .init(step: 10, digit: 4, tail: 0, page: 3))
        XCTAssertEqual(page.lines.map(\.start), [0, 0, 13, 13, 0, 10])
        XCTAssertEqual(page.lines.map(\.words), [10, 13, 23, 13, 10, 20])
        XCTAssertEqual(columns(text).lines.map(\.start), [0, 0, 10, 10, 0, 10], "on the iPhone as in any item")
    }

    func testAnItemsOwnTextStartsWhereItsWordsDo() {
        check("0 10|- a\n·|\n10|  words\n10|  more\n10 20|  - b\n20|    of b\n10|  of a")
        check("0 10|1. a\n·|\n10|   words\n0 10|2. b")
    }

    func testWordsAtTheMarginEndTheList() {
        check("0 10|- a\n·|words\n10 20|  - b\n·|\n·|  set in on their own")
    }

    /// A heading keeps less room over it when it opens its item.
    func testTheFirstThingInAnItemIsKnown() {
        func first(_ text: String) -> [String] {
            columns(text).lines.filter(\.isFirst).map { (text as NSString).substring(with: $0.range).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        XCTAssertEqual(first("- a\n  ## b\n  words\n  - c\n    d\n  e"), ["## b", "d"])
        XCTAssertEqual(first("- a\n\n  - b\n  - c\n- d\n  \n  e\nwords"), ["- b", "e"])
    }

    /// The caret waits on an empty line under the item: at its words already.
    func testAnEmptyLineSetInIsTheItems() {
        check("0 10|- a\n10|  \n0 10|- b")
    }

    func testTheLongestNumberPlacesTheWordsOfItsWholeList() {
        check("0 12|99. a\n12|    words\n12 22|    - b\n0 12|100. c\n·|\n·|words\n·|\n0 10|1. d")
        check("0 10|- a\n10 22|  100. b\n0 10|- c")
        check("0 12|100. a\n0 10|- b")
    }

    func testCodeInAnItemIsOneLineOfIt() {
        let text = "- a\n  ```\n- no item\n  ```\n  words\n- b" as NSString
        let lines = columns(text as String).lines
        XCTAssertEqual(lines.map { text.substring(with: $0.range) }, ["- a\n", "  ```\n- no item\n  ```\n", "  words\n", "- b"])
        XCTAssertEqual(lines.map(\.start), [0, 10, 10, 0])
        check("·|---\n·|tags:\n·|  - x\n·|---\n0 10|- a\n·|- - -\n·|  b")
    }

    /// A mark just typed, or left empty, holds the place its item will have.
    func testAMarkOnItsOwnIsAnItem() {
        check("0 10|- a\n10 20|  -\n20|    words\n10|  1.")
    }

    /// The spaces that only say which item a line is in; `›` ends them.
    func testTheCaretStartsAfterWhatOnlyNestsALine() {
        for note in ["- a\n  ›- b\n\n    ›words\n  ›more\n  ›\n- c", "1. a\n\t›1. b\n\t\t›words", "- a\n\n  ›b\n    ›c\n\nwords\n  d",
                     "- a\n  ›```\n  ›  code\n  ›- code\n\n  ›```"] {
            let text = note.replacingOccurrences(of: "›", with: "") as NSString
            let columns = columns(text as String)
            var found = "", at = 0
            while at < text.length {
                let line = text.lineRange(for: NSRange(location: at, length: 0)), lead = columns.lead(of: line, in: text)
                let raw = text.substring(with: line)
                found += lead > 0 ? raw.prefix(lead) + "›" + raw.dropFirst(lead) : raw[...]
                at = NSMaxRange(line)
            }
            XCTAssertEqual(found, note)
        }
    }

    // MARK: After an edit

    /// The lines an edit moved on the page, read off what was drawn before it.
    private func moved(_ before: String, _ old: String, _ new: String) -> String? {
        let text = before as NSString, range = text.range(of: old)
        let after = text.replacingCharacters(in: range, with: new) as NSString
        var drawn = columns(before)
        drawn.move(NSRange(location: range.location, length: (new as NSString).length), replaced: range.length)
        return columns(after as String).moved(since: drawn).map(after.substring(with:))
    }

    /// Every short edit at every place: where the lists are not read again, a
    /// new reading finds each line where it was, and no key holds the page.
    func testListsNotReadAgainAreAsTheyWere() {
        let note = "# Plan\nwords\n- a one\n  1. two\n\n     its text\n  2. three\n- [ ] four\n\n> - five\n\n9) six\nit\n-\n- end" as NSString
        var kept = 0
        for at in 0...note.length {
            for (took, wrote) in [(0, "x"), (0, " "), (0, "1"), (0, "-"), (0, "."), (0, "\n"), (0, "- y"), (1, ""), (2, ""), (6, ""), (1, "z"), (3, "\n- ")] where at + took <= note.length {
                let range = NSRange(location: at, length: took), edited = NSRange(location: at, length: (wrote as NSString).length)
                let after = note.replacingCharacters(in: range, with: wrote) as NSString
                var drawn = columns(note as String)
                drawn.move(edited, replaced: took)
                let place = "\(at): \(took) for “\(wrote)”"
                let read = columns(after as String)
                let moves = read.moved(since: drawn) != nil
                if drawn.stand(after: edited, replaced: took, in: after) {
                    kept += 1
                    XCTAssertFalse(moves, place)
                }
                if NoteLine.isOnlyWords(range, wrote, in: note) { XCTAssertFalse(moves, place) }
            }
        }
        XCTAssertGreaterThan(kept, 150)
    }

    func testAKeyInWordsReadsNoListAgain() {
        func stand(_ old: String, _ new: String) -> Bool {
            let note = "words\n- an item\n- next" as NSString, range = note.range(of: old)
            let edited = NSRange(location: range.location, length: (new as NSString).length)
            var drawn = columns(note as String)
            drawn.move(edited, replaced: range.length)
            return drawn.stand(after: edited, replaced: range.length, in: note.replacingCharacters(in: range, with: new) as NSString)
        }
        XCTAssertTrue(stand("tem", "tems"))
        XCTAssertTrue(stand("tem", ""))
        XCTAssertFalse(stand("an item", "- an item"))
        XCTAssertFalse(stand("m\n- ne", ""), "two items became one")
        XCTAssertFalse(stand("ds", ""), "a line of no list may have ended there")
    }

    func testWordsMoveNothing() {
        XCTAssertNil(moved("- a\n  1. b\n\n     words\n- c", "words", "other words"))
        XCTAssertNil(moved("- a\n  1. b\n- c", "a", "a longer item"))
        XCTAssertNil(moved("words\n\n- a\n- b", "words", ""))
    }

    func testANumberWithOneMoreDigitMovesItsWholeList() {
        XCTAssertEqual(moved("- z\n\nwords\n\n98. a\n    words\n99. b\n\nafter\n\n- c", "99. b", "99. b\n100. d"),
                       "98. a\n    words\n99. b\n100. d\n")
        XCTAssertEqual(moved("99. a\n100. b\n\nafter", "100. b", "b"), "99. a\nb\n")
    }

    func testAnItemTakesWhatItHoldsAlong() {
        XCTAssertEqual(moved("- a\n- b\n    1. c\n\n       words\n- d", "- b", "  - b"), "  - b\n    1. c\n\n       words\n")
    }

    func testWhatNoItemHoldsAnyMoreMovesToo() {
        XCTAssertEqual(moved("- a\n\n  b\n\n  c\n\nd", "- a", "a"), "a\n\n  b\n\n  c\n")
        XCTAssertEqual(moved("1. a\n\n   b\n\n   c", "1. a\n", ""), "\n   b\n\n   c")
    }
}
