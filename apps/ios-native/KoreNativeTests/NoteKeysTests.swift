import XCTest
@testable import Kore_Native

/// The rules of the keys, without a screen (`NoteKeyCase` holds what each must leave).
final class NoteKeysTests: XCTestCase {
    func testEveryKeyLeavesWhatTheTableSays() {
        for row in NoteKeyCase.all {
            var note = KeyedNote(row.start)
            for key in row.keys { note.press(key) }
            XCTAssertEqual(note.marked, row.expect, "\(row.id): \(row.start.debugDescription) gave \(note.marked.debugDescription)")
        }
    }

    /// Settings > Writing: two dashes stay as typed unless asked for.
    func testTwoDashesMakeALongOneOnlyWhenAsked() {
        for (isAsked, spaced, returned) in [(false, "a -- ", "a --\n"), (true, "a — ", "a —\n")] {
            for (key, expect) in [(NoteKeys.Key.type(" "), spaced), (.enter, returned)] {
                let start = "a --" as NSString
                var page = NoteKeys.Page(text: start, selection: NSRange(location: start.length, length: 0))
                page.joinsDashes = isAsked
                let edits = NoteKeys.press(key, on: page)?.edits ?? [.init(range: page.selection, text: " ", caret: start.length + 1)]
                XCTAssertEqual(edits.reduce(start) { $0.replacingCharacters(in: $1.range, with: $1.text) as NSString } as String, expect)
            }
        }
    }

    func testNumbersWrittenInAPasteAreCounted() {
        for row in NoteKeyCase.pastes {
            let (before, selection) = NoteKeyCase.parse(row.start), (text, caret) = NoteKeyCase.parse(row.lands)
            let note = text as NSString, start = BlockOps.pasteStart(selection, in: before as NSString)
            let left = BlockOps.pastedNumbers(from: start, to: caret.location, in: note).map { counted in
                NoteKeyCase.mark(note.replacingCharacters(in: counted.edit.range, with: counted.edit.replacement), NSRange(location: counted.caret, length: 0))
            }
            XCTAssertEqual(left, row.gives, row.id)
        }
    }

    /// A pipe typed over words that reach over cells is a letter of the first, never a new cell.
    func testAPipeTypedOverSeveralCellsStaysALetter() throws {
        let (text, selection) = NoteKeyCase.parse("| ⟦a | b⟧ | c |\n|---|---|---|\n| 1 | 2 | 3 |")
        let note = text as NSString
        let edit = try XCTUnwrap(TableKeys.clearing(selection, typing: "|", in: note))
        XCTAssertTrue(edit.text.contains("\\|"), edit.text)
        let written = note.replacingCharacters(in: edit.range, with: edit.text) as NSString
        let row = written.substring(with: written.lineRange(for: NSRange(location: 0, length: 0)))
        XCTAssertEqual(EditorSyntax.tableCells(row.trimmingCharacters(in: .newlines)).cells.count, 3, row)
    }

    /// The backslash before the words makes the pipe a letter already.
    func testAPipeTypedOverCellsAfterABackslashIsNotEscapedTwice() throws {
        let (text, selection) = NoteKeyCase.parse("| a\\⟦b | c⟧ | d |\n|---|---|---|\n| 1 | 2 | 3 |")
        let note = text as NSString
        let edit = try XCTUnwrap(TableKeys.clearing(selection, typing: "|", in: note))
        let written = note.replacingCharacters(in: edit.range, with: edit.text) as NSString
        let row = written.substring(with: written.lineRange(for: NSRange(location: 0, length: 0))).trimmingCharacters(in: .newlines)
        XCTAssertTrue(row.hasPrefix("| a\\| |"), row)
        XCTAssertEqual(EditorSyntax.tableCells(row).cells.count, 3, row)
    }

    /// The words say which way a line runs, never its marker.
    func testALineRunsTheWayItsWordsDo() {
        for (line, isRightToLeft) in [("عربى", true), ("עברית 12", true), ("- [x] عربى", true), ("### 12 عربى", true), ("> - عربى a", true), ("😀 עברית", true),
                                      ("Kore عربى", false), ("- é עברית", false), ("中文 عربى", false), ("- [x] ", false), ("12 ٣", false), ("", false)] {
            XCTAssertEqual(NoteLine(at: 0, in: line as NSString).isRightToLeft, isRightToLeft, line)
        }
    }

    /// Past what the page draws as a dot, a box or a title, in each kind of line.
    func testWhereALinesWordsStart() {
        for marked in ["‸Tide", "- ‸Tide", "\t- ‸Tide", "- [ ] ‸Tide", "12. ‸Tide", "## ‸Tide", "- ## ‸Tide", "- [ ] # ‸Tide", "- a\n  ## ‸Tide", "a\n‸  ## Tide", "> ‸Tide", "> - ‸Tide", "- ‸", "‸***", "‸",
                       "> [!note] ‸Tide", "> [!note]- ‸Tide", "> [!tip]‸", "> [!note] Tide\n> ‸Leo", "> Tide\n> ‸[!note] Leo"] {
            let (text, caret) = NoteKeyCase.parse(marked)
            XCTAssertEqual(NoteLine(at: caret.location, in: text as NSString).words, caret.location, marked.debugDescription)
        }
    }

    /// One reader for both pages. Where the two apps drew a line each in its
    /// own way, the page has what Markdown and Tauri make of it: `1)` is a
    /// number, and a box makes a task of a bullet only. The keys go on acting
    /// on the marks they write.
    func testThePageReadsEveryMarkAndTheKeysTheirOwn() {
        typealias Read = (kind: NoteLine.Item.Kind?, marker: Int)
        let cases: [(line: String, page: Read, keys: Read)] = [
            ("- a", (.bullet, 2), (.bullet, 2)), ("\t- [x] a", (.task, 7), (.task, 7)), ("  12. a", (.number, 6), (.number, 6)),
            ("1) a", (.number, 3), (nil, 0)), ("1. [ ] a", (.number, 3), (.number, 3)), ("1) [x] a", (.number, 3), (nil, 0)),
            ("-   a", (.bullet, 4), (.bullet, 2)), ("-\ta", (.bullet, 2), (nil, 0)), ("-  [ ]  a", (.task, 8), (.bullet, 2)),
            ("- [!] a", (.bullet, 2), (.bullet, 2)), ("-", (.bullet, 1), (nil, 0)), ("1.", (nil, 0), (nil, 0)),
            ("1234567890. a", (nil, 0), (.number, 12)), ("1.a", (nil, 0), (nil, 0)), ("* * *", (nil, 0), (nil, 0)),
            ("> > - a", (.quote, 2), (.bullet, 6)), (">a", (.quote, 1), (.quote, 1)), ("words", (nil, 0), (nil, 0)),
        ]
        for (line, page, keys) in cases {
            let text = line as NSString
            for (read, expected, by) in [(NoteLine.onPage(line), page, "the page"), (NoteLine(at: 0, in: text), keys, "the keys")] {
                XCTAssertEqual(read.item?.kind, expected.kind, "\(line.debugDescription) for \(by)")
                XCTAssertEqual(read.item?.marker.length ?? 0, expected.marker, "\(line.debugDescription) for \(by)")
            }
        }
        let quoted = NoteLine.onPage("> > - a").quoted?.quoted
        XCTAssertEqual(quoted?.item?.mark, .bullet, "what is in a quote is read as a line of its own")
        XCTAssertEqual(NoteLine.onPage("> ## a").quoted?.level, 2)
        XCTAssertEqual(NoteLine.onPage("1) ## a").level, 2, "a title in an item's words")
    }

    /// A lone `-` is an item left empty, but right under words, which it underlines.
    func testALoneDashIsAnItemButUnderWords() {
        for (note, isItem) in [("- a\n-", true), ("\n-", true), ("a\n-", false), ("a\n\n-", true), ("# a\n-", true), ("1) a\n-", true), ("- a\n  b\n-", true)] {
            let text = note as NSString
            XCTAssertEqual(NoteLine.onPage(NSRange(location: text.length - 1, length: 1), in: text).item?.isBare == true, isItem, note.debugDescription)
        }
    }

    /// Indent and Outdent on the bar are lit exactly when `shifts` has something to move.
    func testCanShiftSaysWhatShiftsWouldDo() {
        let texts = ["Text\n\n# Title\n", "Text\n- a\n", "- a\n  - b\n", "Text\n  words set in\n", "```\n- code\n```\nText\n",
                     "```\n  - code\n```\n1. a\n", "- a\n  ```\n  - code\n  ```\n", "| - a | b |\n|---|---|\n", "a\r\n\t* b\r\n"]
        for text in texts {
            let note = text as NSString, all = NSRange(location: 0, length: note.length), fences = BlockModel.fences(in: note)
            for step in [1, -1] {
                let moves = BlockOps.shifts(of: all, by: step, unit: BlockModel.indentUnit(note), in: note, fences: fences)?.edits.isEmpty == false
                XCTAssertEqual(BlockOps.canShift(all, by: step, in: note, fences: fences), moves, "\(text.debugDescription) by \(step)")
            }
        }
    }

    /// Lines of one code block, its marks left out, step as code does.
    func testCodeOnItsOwnCanShift() {
        for (code, isSetIn) in [("let a = 1\nlet b = 2", false), ("  let a = 1\nlet b = 2", true), ("\tlet a = 1", true)] {
            let note = "```\n\(code)\n```\n" as NSString, fences = BlockModel.fences(in: note)
            let lines = NSRange(location: 4, length: (code as NSString).length + 1)
            XCTAssertTrue(BlockOps.canShift(lines, by: 1, in: note, fences: fences), code)
            XCTAssertEqual(BlockOps.canShift(lines, by: -1, in: note, fences: fences), isSetIn, code)
        }
    }

    /// Selected blocks step together: an item carries what is under it once,
    /// words stay, and code at the margin keeps its own indents.
    func testBlocksStepTogether() {
        let cases: [(blocks: [String], step: Int, text: String, expect: String)] = [
            (["a", "  - b", "c"], 1, "- a\n  - b\n\nc\n", "  - a\n    - b\n\nc\n"),
            (["a", "Words", "last"], -1, "- a\n  - b\n\nWords\n\n  - last\n", "- a\n- b\n\nWords\n\n- last\n"),
            (["set in"], -1, "- a\n  set in\n", "- a\n\nset in\n"),
            (["b", "c"], 1, "- a\n\nb\n\nc\n\nd\n", "- a\n\n  b\n\n  c\n\nd\n"),
            (["b"], 1, "1. a\n\nb\n\n2. c\n", "1. a\n\n   b\n\n2. c\n"),
            (["b"], -1, "1. a\n\n   b\n\n2. c\n", "1. a\n\nb\n\n2. c\n"),
            (["b"], 1, "a\n\nb\n", "a\n\nb\n"),
            (["b", "- c"], 1, "- a\n\nb\n- c\n", "- a\n\n  b\n  - c\n"),
            (["b", "### c", "> d"], 1, "- ## a\nb\n\n### c\n\n> d\n\n### e\n", "- ## a\n  b\n\n  ### c\n\n  > d\n\n### e\n"),
            (["### c", "> d"], -1, "- ## a\n  b\n\n  ### c\n\n  > d\n", "- ## a\n  b\n\n### c\n\n> d\n"),
            (["```", "  - b"], -1, "```\n  code\n```\n- a\n  - b\n", "```\n  code\n```\n- a\n- b\n"),
        ]
        for (blocks, step, text, expect) in cases {
            let note = text as NSString, unit = BlockModel.indentUnit(note), fences = BlockModel.fences(in: note)
            let ranges = blocks.map { BlockModel.block(at: note.lineRange(for: NSRange(location: note.range(of: $0).location, length: 0)), in: note, fences: fences) }
            let edits = BlockOps.steps(of: ranges, by: step, unit: unit, in: note, fences: fences).edits
            let whole = BlockOps.merged(edits, in: note)
            XCTAssertEqual(whole.map { note.replacingCharacters(in: $0.range, with: $0.replacement) } ?? text, expect, "\(blocks) by \(step)")
        }
    }

    /// A step out takes back a step in, over the whole note, as often as it is
    /// pressed: by the bar (`shifts`) and over blocks (`steps`).
    func testOutdentTakesEveryIndentBack() {
        let texts = ["Words\n- a\n- b\n", "- a\n  - b\n- c", "- p\n    - a\n", "- a\n\n    - b\n", "- p\n  - a\n    - b\n", "- a\n\t- b\n",
                     "1. one\n2. two\n\n- - -\n* * *\n", "# T\n\n    let x\n\n- a\n",
                     "- [Ann](https://x.com/ann/status/1)\n  > post words\n  - my note\n- b\n"]
        for text in texts {
            for isBlocks in [false, true] {
                var seen = [text]
                for _ in 1...3 { seen.append(stepped(seen[seen.count - 1], by: 1, isBlocks: isBlocks)) }
                XCTAssertEqual(Set(seen).count, 4, "\(text.debugDescription) moves each time")
                var back = seen[3]
                for expect in seen.dropLast().reversed() {
                    back = stepped(back, by: -1, isBlocks: isBlocks)
                    XCTAssertEqual(back, expect, "\(text.debugDescription), blocks: \(isBlocks)")
                }
            }
        }
    }

    /// Titles, words and items that went in together come out as they were.
    func testABlockAndTheItemsBesideItComeBackOut() {
        for (picked, text, within) in [
            (["## H", "- x", "w"], "1. a\n\n## H\n\n- x\n\n  w\n", "1. a\n\n   ## H\n\n   - x\n\n     w\n"),
            (["## H", "- s1"], "- x\n    - y\n\n- a\n\n## H\n\n- s1\n    - s2\n", "- x\n    - y\n\n- a\n\n  ## H\n\n  - s1\n      - s2\n"),
            (["2. b", "words"], "1. a\n2. b\n\nwords\n", "1. a\n   2. b\n\n   words\n"),
            (["words", "- x"], "- a\n  - b\n\n  words\n\n  - x\n", "- a\n  - b\n\n    words\n\n    - x\n"),
        ] {
            XCTAssertEqual(stepped(text, at: picked, by: 1), within)
            XCTAssertEqual(stepped(within, at: picked, by: -1), text)
        }
    }

    /// A saved post is closed: words go neither into it nor under it.
    func testNothingGoesIntoAPost() {
        let text = "- **Ann** @ann [link](https://x.com/ann/status/1)\n  > post\n\nwords\n"
        XCTAssertEqual(stepped(text, at: ["words"], by: 1), text)
    }

    func testABreakIsWrittenAsTheNoteWritesIts() {
        XCTAssertEqual(stepped("- a\r\n  words\r\n", at: ["  words"], by: -1), "- a\r\n\r\nwords\r\n")
    }

    /// What has no step out is left whole.
    func testOutdentLeavesWhatIsUnderNothing() {
        for text in ["# T\n\n    let x\n\n    let y\n\n- a\n", "- [Ann](https://x.com/ann/status/1)\n  > post words\n  - my note\n- b\n", "- - -\n"] {
            for isBlocks in [false, true] { XCTAssertEqual(stepped(text, by: -1, isBlocks: isBlocks), text, "blocks: \(isBlocks)") }
        }
        XCTAssertEqual(stepped("- a\n\n  words\n    more\n", at: ["  words"], by: -1), "- a\n\nwords\n  more\n", "words under an item come out")
    }

    /// What came out with the lines picked is picked too, so that the step in puts it back.
    func testWhatComesOutStaysPicked() {
        let note = "- a\n\n  ## b\n\n  c\n\n  - d\n    e\n\nf\n" as NSString
        let moved = BlockOps.steps(of: [note.lineRange(for: note.range(of: "## b"))], by: -1, unit: "  ", in: note, fences: [])
        XCTAssertEqual(moved.blocks.map { note.substring(with: $0) }, ["  ## b\n", "  c\n", "  - d\n    e\n"])
        XCTAssertEqual(moved.end, note.range(of: "\nf").location)
    }

    /// A title folded shut moves with all it hides.
    func testAShutTitleTakesItsSectionAlong() {
        func pressed(_ key: NoteKeys.Key, _ marked: String, shut words: String) -> String? {
            let (text, selection) = NoteKeyCase.parse(marked), note = text as NSString, head = note.lineRange(for: note.range(of: words))
            let section = NSRange(location: head.location, length: BlockModel.sectionEnd(of: NoteLine(head, in: note), before: [], in: note, fences: []) - head.location)
            let done = NoteKeys.press(key, on: .init(text: note, selection: selection, shut: [section]))
            return done?.edits.reduce(note) { $0.replacingCharacters(in: $1.range, with: $1.text) as NSString } as String?
        }
        XCTAssertEqual(pressed(.tab, "- a\n\n## b‸\n\nc\n\n- d\n", shut: "## b"), "- a\n\n  ## b\n\n  c\n\n  - d\n")
        XCTAssertEqual(pressed(.tab, "- a\n\n⟦b\n\n## c⟧\n\nd\n", shut: "## c"), "- a\n\n  b\n\n  ## c\n\n  d\n")
        XCTAssertEqual(pressed(.tab, "- a\n\nb‸\n\n## c\n\nd\n", shut: "## c"), "- a\n\n  b\n\n## c\n\nd\n", "not its own")
    }

    /// Thousands of items move, and are counted, in one walk: no line looks at all those above it.
    func testALongListMovesInOneWalk() {
        let text = (1...4000).map { "\($0). item" }.joined(separator: "\n") + "\n"
        let start = Date()
        let moved = stepped(text, by: 1, isBlocks: true)
        XCTAssertTrue(moved.hasSuffix("  4000. item\n"))
        let note = moved as NSString, starts = BlockOps.steps(of: [NSRange(location: 0, length: note.length)], by: 1, unit: "  ", in: note, fences: []).blocks.map(\.location)
        XCTAssertEqual(starts.count, 4000)
        XCTAssertTrue(BlockOps.renumbered(around: starts, in: note).isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    /// Select All asks if a step moves anything: no line looks at all those under it.
    func testALongNoteIsAskedForAStepInOneWalk() {
        for (text, step) in [("- top\n" + String(repeating: "  words\n", count: 300), -1), ("words\n" + String(repeating: "  more\n", count: 300) + "\n- a\n", -1),
                             (String(repeating: "words\n", count: 1000) + "\n- a", 1), (String(repeating: "words\n", count: 5000), 1)] {
            let note = text as NSString, words = NSRange(location: 0, length: note.length - (text.hasSuffix("- a") ? 3 : 0)), start = Date()
            XCTAssertFalse(BlockOps.canShift(words, by: step, in: note, fences: []))
            XCTAssertLessThan(Date().timeIntervalSince(start), 1, text.prefix(12).debugDescription)
        }
    }

    private func stepped(_ text: String, at starts: [String]? = nil, by step: Int, isBlocks: Bool = true) -> String {
        let note = text as NSString, unit = BlockModel.indentUnit(note), fences = BlockModel.fences(in: note), all = NSRange(location: 0, length: note.length), walks = LazyWalks()
        let blocks = starts.map { $0.map { BlockModel.block(at: note.lineRange(for: note.range(of: $0)), in: note, fences: fences) } }
            ?? BlockModel.blocks(in: all, of: note) { line in
                BlockModel.isBlank(note.substring(with: line)) ? nil : BlockModel.block(at: line, in: note, fences: fences, walks: walks)
            }
        let edits = isBlocks ? BlockOps.steps(of: blocks, by: step, unit: unit, in: note, fences: fences).edits
            : BlockOps.shifts(of: all, by: step, unit: unit, in: note, fences: fences)?.edits ?? []
        return BlockOps.merged(edits, in: note).map { note.replacingCharacters(in: $0.range, with: $0.replacement) } ?? text
    }

    /// A delete by word or to the line's edge names more than a letter: in and
    /// beside a table it stops where one cell's words do.
    func testALongDeleteStopsAtTheCell() {
        let table = "| a | b |\n|---|---|\n| 1 | two words |"
        for (start, gone, expect) in [
            ("\(table)\n‸", "words |\n", "| a | b |\n|---|---|\n| 1 | two words‸ |"),
            ("\(table)\n\n\n‸x", "words |\n\n\n", "\(table)\n\n‸x"),
            ("\(table)\n\n‸x", "words |\n\n", "| a | b |\n|---|---|\n| 1 | two words‸ |\n\nx"),
            ("| a | b |\n|---|---|\n| 1 | ‸two words |", "1 | ", "| a | b |\n|---|---|\n| 1‸ | two words |"),
            ("| a | b |\n|---|---|\n| 1 | two ‸words |", "| 1 | two ", "| a | b |\n|---|---|\n| 1 | ‸words |"),
            ("| a | b |\n|---|---|\n| 1 | two words‸ |", "words", "| a | b |\n|---|---|\n| 1 | two ‸ |"),
        ] {
            check(start, deleting: gone, isForward: false, expect)
        }
        for (start, gone, expect) in [
            ("| a‸ | b |\n|---|---|", " | b", "| a‸ | b |\n|---|---|"),
            ("| ‸a c | b |\n|---|---|", "a c | b |", "| ‸ | b |\n|---|---|"),
            ("x‸\n\n\(table)", "\n\n| a", "x‸\n\n\(table)"),
            ("x‸ y \n\n\(table)", " y \n\n| a", "x‸\n\n\(table)"),
            ("x‸\n\n\n\(table)", "\n\n\n| a", "x‸\n\n\(table)"),
            ("x‸ y ^ab12cd\n\n\(table)", " y ^ab12cd\n\n| a", "x‸ ^ab12cd\n\n\(table)"),
            ("|‸x\\\\|b|\n|---|---|", "x\\\\|b", "|‸|b|\n|---|---|"),
        ] {
            check(start, deleting: gone, isForward: true, expect)
        }
        // The system asks to delete nothing at a note's start.
        XCTAssertNil(TableKeys.deleting(NSRange(location: 0, length: 0), from: 0, in: table as NSString))
        // Words dragged away from under a caret that stands elsewhere all go.
        XCTAssertNil(TableKeys.deleting(NSRange(location: 2, length: 1), from: (table as NSString).length, in: table as NSString))
    }

    private func check(_ start: String, deleting gone: String, isForward: Bool, _ expect: String) {
        let (text, selection) = NoteKeyCase.parse(start), length = (gone as NSString).length
        let range = NSRange(location: isForward ? selection.location : selection.location - length, length: length)
        XCTAssertEqual((text as NSString).substring(with: range), gone, "the test's own range")
        let outcome = NoteKeys.press(.delete(range), on: .init(text: text as NSString, selection: selection))
        let left = outcome?.edits.reduce(text as NSString) { $0.replacingCharacters(in: $1.range, with: $1.text) as NSString }
            ?? (text as NSString).replacingCharacters(in: range, with: "") as NSString
        XCTAssertEqual(NoteKeyCase.mark(left as String, outcome?.selection ?? NSRange(location: range.location, length: 0)), expect, start.debugDescription)
    }

    /// Every pair of blocks, the caret everywhere, every key: no word is lost
    /// or split off its table, and Shift-Tab takes a Tab back.
    func testNoKeyLosesAWord() {
        for text in KeyedNote.pairs {
            for caret in 0...(text as NSString).length {
                let start = KeyedNote(text: text, caret: caret)
                for key in [NoteKeyCase.Key.enter, .lineBreak, .backspace, .forwardDelete, .tab, .backtab, .numbers, .type(" ")] {
                    var note = start
                    note.press(key)
                    let story = "\(key) in \(start.marked.debugDescription) gave \(note.marked.debugDescription)"
                    XCTAssertLessThanOrEqual(NSMaxRange(note.selection), (note.text as NSString).length, story)
                    // A to-do that gets a number gives up its box.
                    guard key != .numbers else { XCTAssertEqual(note.unboxed, start.unboxed, story); continue }
                    let gone = start.words.count - note.words.count
                    let mayDelete = key == .backspace || key == .forwardDelete
                    XCTAssertTrue(gone == 0 && note.words == start.words || mayDelete && gone == 1, story)
                    if key == .enter || mayDelete { XCTAssertGreaterThanOrEqual(note.wholeRows, start.wholeRows, story) }
                    // The row Tab makes in the last cell stays.
                    guard key == .tab, note.text != start.text, note.wholeRows == start.wholeRows else { continue }
                    note.press(note.text.contains("\t") && !start.text.contains("\t") ? .backspace : .backtab)
                    // Two lists one under the other are one, and count on. A bullet folded shut has opened.
                    let plain = { (note: String) in note.filter { !$0.isNumber }.replacingOccurrences(of: "+ ", with: "- ") }
                    XCTAssertEqual(plain(note.text), plain(start.text), "\(story), then back")
                }
            }
        }
    }
}

extension NoteKeysTests {
    /// Every pair of blocks, each block and any of them together written over:
    /// one line says what is typed, and the others stay as they were.
    func testWritingOverBlocksLeavesTheOthersWhole() {
        for text in KeyedNote.pairs {
            let note = text as NSString, fences = BlockModel.fences(in: note)
            let blocks = BlockModel.blocks(in: NSRange(location: 0, length: note.length), of: note) { line in
                BlockModel.isBlank(note.substring(with: line)) ? nil : EditorSyntax.quote(note, line) ?? BlockModel.block(at: line, in: note, fences: fences)
            }
            for (index, first) in blocks.enumerated() {
                for last in blocks[index...] {
                    var written = KeyedNote(text: text, caret: 0)
                    written.selection = NSUnionRange(first, last)
                    let start = written, above = note.substring(to: first.location), under = note.substring(from: NSMaxRange(last))
                    written.press(.type("New"))
                    let story = "over \(start.marked.debugDescription) gave \(written.marked.debugDescription)", left = Self.lines(written.text)
                    XCTAssertEqual(left.filter { $0.hasSuffix("New") }.count, 1, story)
                    XCTAssertEqual(left.filter { !$0.hasSuffix("New") }, Self.lines(above) + Self.lines(under), story)
                    XCTAssertGreaterThanOrEqual(written.blocks, KeyedNote(text: above, caret: 0).blocks + KeyedNote(text: under, caret: 0).blocks, story)
                }
            }
        }
    }

    /// The lines with something on them, a list's numbers aside.
    private static func lines(_ text: String) -> [String] {
        text.components(separatedBy: "\n").filter { !BlockModel.isBlank($0) }.map { $0.replacingOccurrences(of: #"\d+\. "#, with: "1. ", options: .regularExpression) }
    }

    /// Every pair of blocks, a pick everywhere the menu opens: no word is lost
    /// and no row or code block cut.
    func testNoPickBreaksABlock() {
        let commands: [SlashCommand] = [.heading2, .todo, .bullet, .numbered, .quote, .code, .table, .callout("note"), .divider, .embedLink, .link]
        for text in KeyedNote.pairs.map({ $0.replacingOccurrences(of: "[x]", with: "[ ]") }) {
            for caret in 0...(text as NSString).length {
                let typed = (text as NSString).replacingCharacters(in: NSRange(location: caret, length: 0), with: "/")
                let start = KeyedNote(text: typed, caret: caret + 1), before = KeyedNote(text: text, caret: caret)
                guard SlashCommand.query(in: typed as NSString, caret: caret + 1) != nil, start.wholeRows == before.wholeRows, start.blocks == before.blocks else { continue }
                for command in SlashCommand.found(commands, by: "", at: caret + 1, in: typed as NSString) {
                    var note = start, alone = KeyedNote("/‸")
                    note.press(.pick(command))
                    alone.press(.pick(command))
                    let story = "\(command) in \(start.marked.debugDescription) gave \(note.marked.debugDescription)"
                    XCTAssertLessThanOrEqual(NSMaxRange(note.selection), (note.text as NSString).length, story)
                    XCTAssertEqual(note.words.count, start.words.count + alone.words.count, story)
                    XCTAssertGreaterThanOrEqual(note.wholeRows, before.wholeRows + alone.wholeRows, story)
                    XCTAssertGreaterThanOrEqual(note.blocks, before.blocks + alone.blocks, story)
                }
            }
        }
    }

    func testTheMenuKeepsOutOfCodeAndOfWhatATableCannotTake() {
        for (marked, opens) in [("/‸", true), ("a /‸", true), ("a/‸", false), ("```\n/‸\n```", false), ("~~~\n/‸", false), ("---\nx: /‸\n---\n", false)] {
            let (text, selection) = NoteKeyCase.parse(marked)
            XCTAssertEqual(SlashCommand.query(in: text as NSString, caret: selection.location) != nil, opens, marked)
        }
        let (row, selection) = NoteKeyCase.parse("| a /‸ | b |\n|---|---|\n| 1 | 2 |")
        XCTAssertEqual(SlashCommand.found([.heading1, .link, .table, .now], by: "", at: selection.location, in: row as NSString), [.link, .now], "in a table")
    }
}

/// A note the keys are pressed in: `NoteKeys` where it has a rule, else what a
/// plain text view does.
struct KeyedNote {
    var text: String
    var selection: NSRange
    var keepsThingsWhole = false
    private var substitution: NoteKeys.Substitution?

    init(_ marked: String) { (text, selection) = NoteKeyCase.parse(marked) }

    init(text: String, caret: Int) {
        self.text = text
        selection = NSRange(location: caret, length: 0)
    }

    /// Every pair of block kinds, none, one or two empty lines between them.
    static let pairs: [String] = {
        let kinds = ["abc", "- abc", "- a\n  - b", "- [x] abc", "1. abc\n2. d", "1. a\n  1. b\n2. c", "## abc", "> abc", "> [!note] T\n> b", "> - a\n> - b",
                     "```\nx\n- y\n```", "| a | b |\n|---|---|\n| 1 | 2 |", "***", "+ a\n  - b", "- a\n\n  bc", "1. a\n\n   b\n\n2. c", "- ", "## ", "> "]
        return kinds.flatMap { above in
            (0...2).map { above + String(repeating: "\n", count: $0) }
                + kinds.flatMap { below in (1...3).map { above + String(repeating: "\n", count: $0) + below } }
        }
    }()

    /// The letters written, all marks and list numbers aside.
    var words: String { text.filter { $0.isLetter } }
    var unboxed: String { text.replacingOccurrences(of: "[x] ", with: "").filter { $0.isLetter } }

    /// The lines that are a table's row, bar to bar.
    var wholeRows: Int { text.components(separatedBy: "\n").filter { $0.hasPrefix("|") && $0.hasSuffix("|") }.count }

    /// The tables, closed code blocks and callouts, each whole.
    var blocks: Int {
        let note = text as NSString
        var found = Set<Int>(), at = 0
        while at < note.length {
            let line = note.lineRange(for: NSRange(location: at, length: 0))
            if let whole = BlockModel.whole(at: line, in: note) { found.insert(whole.location) }
            at = NSMaxRange(line)
        }
        return found.count
    }

    var marked: String { NoteKeyCase.mark(text, selection) }

    mutating func press(_ key: NoteKeyCase.Key) {
        let string = text as NSString
        var plain = (range: selection, text: "")
        if case .type(let typed) = key { plain.text = typed }
        if case .pick = key { plain.range = NoteKeyCase.slash(in: string, at: selection) }
        if key == .backspace || key == .forwardDelete, selection.length == 0 {
            let at = key == .backspace ? selection.location - 1 : selection.location
            guard at >= 0, at < string.length else { return }
            plain.range = string.rangeOfComposedCharacterSequence(at: at)
        }
        let outcome = NoteKeys.press(key.pressed(deleting: plain.range), on: .init(text: string, selection: selection, substitution: substitution, keepsThingsWhole: keepsThingsWhole))
        substitution = outcome?.substitution
        guard let outcome else {
            text = string.replacingCharacters(in: plain.range, with: plain.text)
            selection = NSRange(location: plain.range.location + (plain.text as NSString).length, length: 0)
            return
        }
        text = outcome.edits.reduce(string) { $0.replacingCharacters(in: $1.range, with: $1.text) as NSString } as String
        selection = outcome.selection
    }
}

extension NoteKeyCase {
    /// The `/query` a pick stands on.
    static func slash(in text: NSString, at caret: NSRange) -> NSRange { SlashCommand.query(in: text, caret: caret.location)?.range ?? caret }
}

extension NoteKeyCase.Key {
    /// The key as the rules take it: a delete names what the text view would take.
    func pressed(deleting range: NSRange) -> NoteKeys.Key {
        switch self {
        case .enter: .enter
        case .lineBreak: .lineBreak
        case .tab: .tab
        case .backtab: .backtab
        case .numbers: .numbered
        case .backspace, .forwardDelete: .delete(range)
        case .type(let typed): .type(typed)
        case .pick(let command): .pick(command.pick(today: "2026-12-24", now: "9:41")!, over: range)
        }
    }
}
