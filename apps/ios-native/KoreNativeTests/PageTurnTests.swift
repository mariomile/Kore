import XCTest
@testable import Kore_Native

/// Turn into: Page and back, the one rule iPhone and Mac share: one block or
/// several become a page, and a page becomes a block again.
final class PageTurnTests: XCTestCase {
    /// The note with each page id as `^page-ID`.
    private func masked(_ text: String) -> String {
        text.replacingOccurrences(of: #"\^page-[a-z0-9]{6}"#, with: "^page-ID", options: .regularExpression)
    }

    private func turned(_ line: String, into prefix: String, keepIndent: Bool = true, in text: String) -> String {
        let source = text as NSString
        let edit = BlockOps.turned(source.lineRange(for: source.range(of: line)), into: prefix, keepIndent: keepIndent, in: source)
        return source.replacingCharacters(in: edit.range, with: edit.replacement)
    }

    // MARK: A page back to a block

    func testAPageTurnedIntoAnotherKindLeavesNoMark() {
        let page = "- Trip ^page-ab12cd\n"
        XCTAssertEqual(turned("- Trip", into: "", in: page), "Trip\n")
        XCTAssertEqual(turned("- Trip", into: "## ", keepIndent: false, in: page), "## Trip\n")
        XCTAssertEqual(turned("- Trip", into: "> ", keepIndent: false, in: page), "> Trip\n")
        XCTAssertEqual(turned("- Trip", into: "- ", in: page), "- Trip\n")
        XCTAssertEqual(turned("- Trip", into: "- [ ] ", in: page), "- [ ] Trip\n")
    }

    func testWhatAPageHeldComesOutWithIt() {
        XCTAssertEqual(turned("- Trip", into: "", in: "- Trip ^page-ab12cd\n  - Hotel\n    - Seat\n"), "Trip\n- Hotel\n  - Seat\n")
        XCTAssertEqual(turned("- Trip", into: "", in: "- Trip ^page-ab12cd\n\n  Some words\n\n  ### Food\n\nAfter"), "Trip\n\nSome words\n\n### Food\n\nAfter")
        XCTAssertEqual(turned("- Trip", into: "# ", keepIndent: false, in: "- Trip ^page-ab12cd\n\tWords\n"), "# Trip\nWords\n")
    }

    func testWordsThatComeOutStayBlocksOfTheirOwn() {
        XCTAssertEqual(turned("- Trip", into: "", in: "Before\n- Trip ^page-ab12cd\n  Words\nAfter\n"), "Before\n\nTrip\n\nWords\n\nAfter\n")
        XCTAssertEqual(turned("- Trip", into: "> ", keepIndent: false, in: "- Trip ^page-ab12cd\n  > Said\n"), "> Trip\n\n> Said\n")
    }

    func testAnItemKeepsWhatThePageHeldUnderIt() {
        XCTAssertEqual(turned("- Trip", into: "- [ ] ", in: "- Trip ^page-ab12cd\n  - Hotel\n"), "- [ ] Trip\n  - Hotel\n")
    }

    func testANestedPageComesBackAtItsLevel() {
        XCTAssertEqual(turned("  - Trip", into: "", in: "- All\n  - Trip ^page-ab12cd\n    - Hotel\n  - Next\n"), "- All\n\n  Trip\n  - Hotel\n  - Next\n")
    }

    func testALineLeftWithAPagesMarkLosesIt() {
        XCTAssertEqual(turned("Trip", into: "", in: "Trip ^page-ab12cd\n  - Hotel\n"), "Trip\n- Hotel\n")
        XCTAssertEqual(toggled("Trip", in: "Trip ^page-ab12cd\n  - Hotel\n"), "- Trip ^page-ab12cd\n  - Hotel\n")
    }

    func testAPageNumberedIsAPageNoMore() {
        let text = "1. Trip ^page-ab12cd\n   - Hotel\n" as NSString
        let edits = BlockOps.numbered([NSRange(location: 0, length: text.length)], in: text)
        XCTAssertEqual(BlockOps.merged(edits, in: text).map { text.replacingCharacters(in: $0.range, with: $0.replacement) }, "1. Trip\n   - Hotel\n")
    }

    func testCodeThatSaysItIsAPageStaysAsItIs() {
        let code = "```\n- Trip ^page-ab12cd\n```\n" as NSString
        XCTAssertNil(PageBlocks.unpaged(code.lineRange(for: code.range(of: "- Trip")), into: "", in: code))
    }

    // MARK: The page key, there and back

    private func toggled(_ line: String, in text: String) -> String {
        let source = text as NSString
        guard case .edit(let range, let replacement) = PageBlocks.toggled(at: source.range(of: line).location, in: source) else { return "refused" }
        return masked(source.replacingCharacters(in: range, with: replacement).replacingOccurrences(of: "^page-ab12cd", with: "^page-AB12CD")).replacingOccurrences(of: "AB12CD", with: "ab12cd")
    }

    func testAPageGoesBackToWordsOrToItsList() {
        XCTAssertEqual(toggled("- Trip", in: "- Trip ^page-ab12cd\n\n  Words\n"), "Trip\n\nWords\n")
        XCTAssertEqual(toggled("- Trip", in: "- Bag\n- Trip ^page-ab12cd\n  - Hotel\n"), "- Bag\n- Trip\n  - Hotel\n")
        XCTAssertEqual(toggled("- Trip", in: "- Trip ^page-ab12cd\n  - Hotel\n- Bag\n"), "- Trip\n  - Hotel\n- Bag\n")
        XCTAssertEqual(toggled("- Trip", in: "- Home ^page-ffffff\n- Trip ^page-ab12cd\n"), "- Home ^page-ID\n\nTrip\n")
        XCTAssertEqual(toggled("- ## Trip", in: "- ## Trip\n"), "- Trip ^page-ID\n")
    }

    // MARK: Several blocks, one page

    /// The note once the blocks holding `needles` are one page.
    private func gathered(_ needles: String..., in text: String) -> String {
        let source = text as NSString
        let blocks = needles.map { needle -> NSRange in
            BlockModel.block(at: source.lineRange(for: NSRange(location: source.range(of: needle).location, length: 0)), in: source)
        }
        guard let edit = PageBlocks.gathered(blocks, in: source) else { return "nothing" }
        return masked(source.replacingCharacters(in: edit.range, with: edit.replacement))
    }

    func testAPageTakesTheNameOfTheFirstHeadingAndHoldsTheRest() {
        let note = "Before\n\n# Prompts\n\nSome words\n\n## 1. History\n\n> Say it again\n\n## 2. Compute\n- one\n- two\n\nAfter\n"
        XCTAssertEqual(gathered("# Prompts", "Some words", "## 1.", "> Say", "## 2.", "- one", "- two", in: note),
                       "Before\n\n- Prompts ^page-ID\n\n  Some words\n\n  ## 1. History\n\n  > Say it again\n\n  ## 2. Compute\n  - one\n  - two\n\nAfter\n")
    }

    func testBlocksOverTheHeadingGoInFirst() {
        XCTAssertEqual(gathered("Intro", "### Plan", "Then", in: "Intro\n\n### Plan\nThen"), "- Plan ^page-ID\n\n  Intro\n\n  Then")
        XCTAssertEqual(gathered("- bag", "## Plan", "- map", in: "- bag\n\n## Plan\n- map\n"), "- Plan ^page-ID\n  - bag\n\n  - map\n")
        XCTAssertEqual(gathered("Rome first", "## Trip", "- Hotel", in: "Rome first\n\n## Trip\n\n- Hotel\n  - Two nights\n\nAfter\n"),
                       "- Trip ^page-ID\n\n  Rome first\n\n  - Hotel\n    - Two nights\n\nAfter\n", "the blank line round the heading stays")
    }

    func testWithNoHeadingTheFirstWordsNameThePage() {
        XCTAssertEqual(gathered("Trip", "Rome", in: "Trip\n\nRome\n"), "- Trip ^page-ID\n\n  Rome\n")
        XCTAssertEqual(gathered("- [ ] Trip", "- Bag", in: "- [ ] Trip\n  - Hotel\n- Bag\n"), "- Trip ^page-ID\n  - Hotel\n  - Bag\n")
        XCTAssertEqual(gathered("```", "Trip", in: "```\ncode\n```\n\nTrip\n"), "- Trip ^page-ID\n  ```\n  code\n  ```\n")
        XCTAssertEqual(gathered("```", "| A", in: "```\ncode\n```\n\n| A | B |\n| - | - |\n| x | y |\n"), "- ^page-ID\n  ```\n  code\n  ```\n\n  | A | B |\n  | - | - |\n  | x | y |\n")
    }

    func testAHeadingInAListNamesThePageToo() {
        XCTAssertEqual(gathered("- Bag", "- ## Trip", in: "- Bag\n- ## Trip\n  - Hotel\n"), "- Trip ^page-ID\n  - Bag\n\n  - Hotel\n")
    }

    func testBlocksSelectedApartMeetInThePage() {
        XCTAssertEqual(gathered("# Trip", "- a", "- c", in: "# Trip\n\nStays\n\n- a\n- b\n- c\n"), "- Trip ^page-ID\n  - a\n  - c\n\nStays\n\n- b\n")
        XCTAssertEqual(gathered("One", "Three", in: "One\n\nTwo\n\nThree"), "- One ^page-ID\n\n  Three\n\nTwo")
    }

    func testAPageInTheSelectionStaysThatPage() {
        XCTAssertEqual(gathered("- Trip", "Rome", in: "- Trip ^page-ab12cd\n  - Hotel\n\nRome\n").replacingOccurrences(of: "page-ID", with: "page"), "- Trip ^page\n  - Hotel\n\n  Rome\n")
        XCTAssertEqual(gathered("# All", "- Trip", in: "# All\n- Trip ^page-ab12cd\n  - Hotel\n"), "- All ^page-ID\n  - Trip ^page-ID\n    - Hotel\n")
    }

    func testALineOthersLinkToKeepsItsId() {
        XCTAssertEqual(gathered("## Trip", "Rome", in: "## Trip ^abc123\n\nRome\n"), "- Trip ^page-ID\n  ## Trip ^abc123\n\n  Rome\n")
    }

    func testThePageStandsAtTheDepthOfItsFirstBlock() {
        XCTAssertEqual(gathered("  - b", "  - c", in: "- a\n\t- x\n  - b\n  - c\n"), "- a\n\t- x\n  - b ^page-ID\n    - c\n")
        XCTAssertEqual(gathered("- b", "Words", in: "- a\n  - b\n\nWords\nMore\n"), "- a\n  - b ^page-ID\n\n    Words\n\nMore\n")
    }

    func testAnItemSelectedWithItsParentGoesAlongInIt() {
        XCTAssertEqual(gathered("- a", "  - b", "- c", in: "- a\n  - b\n- c\n"), "- a ^page-ID\n  - b\n  - c\n")
        XCTAssertEqual(gathered("- a", "  - b", in: "- a\n  - b\n"), "- a ^page-ID\n  - b\n")
    }

    // MARK: One heading, one page

    /// The note once Page is pressed on the block at `needle`. `hidden`: what
    /// a fold keeps out of sight; `title`: the note's own.
    private func paged(_ needles: String..., in text: String, hidden: String? = nil, title: String? = nil) -> String {
        let source = text as NSString, line = { (needle: String) in source.lineRange(for: source.range(of: needle)) }
        let turned = PageBlocks.turned(needles.map { BlockModel.block(at: line($0), in: source) }, at: source.range(of: needles[0]).location,
                                       hidden: hidden.map { [source.range(of: $0)] } ?? [], title: title.map(line), in: source)
        switch turned {
        case .refused(let why): return why
        case .edit(let range, let replacement): return masked(source.replacingCharacters(in: range, with: replacement))
        }
    }

    func testAHeadingTakesItsSection() {
        XCTAssertEqual(paged("## Trip", in: "Before\n## Trip\n\nRome\n\n### Food\n- a\n\n## Next\nWords\n"),
                       "Before\n- Trip ^page-ID\n\n  Rome\n\n  ### Food\n  - a\n\n## Next\nWords\n")
        XCTAssertEqual(paged("## Trip", in: "## Trip"), "- Trip ^page-ID")
        XCTAssertEqual(paged("## Trip", in: "- a\n\n  ## Trip\n\n  Rome\n- b\n"), "- a\n\n  - Trip ^page-ID\n\n    Rome\n- b\n", "one set in under an item too")
        XCTAssertEqual(paged("- ## Trip", in: "- ## Trip\n  - Rome\n- b\n"), "- Trip ^page-ID\n  - Rome\n- b\n", "an item has what is under it")
    }

    func testAFoldedHeadingTakesWhatItHides() {
        let note = "Intro\n\n## Trip\nRome\n\n## Next\nWords\n"
        XCTAssertEqual(paged("Intro", "## Trip", in: note, hidden: "Rome\n\n"), "- Trip ^page-ID\n\n  Intro\n\n  Rome\n\n## Next\nWords\n")
        XCTAssertEqual(paged("Intro", "## Trip", in: note), "- Trip ^page-ID\n\n  Intro\n\nRome\n\n## Next\nWords\n", "an open one goes alone")
        XCTAssertEqual(paged("## Trip", "## Next", in: note, hidden: "Rome\n\n"), "Intro\n\n- Trip ^page-ID\n\n  Rome\n\n  ## Next\nWords\n")
    }

    func testAHeadingOthersLinkToStaysInItsPage() {
        XCTAssertEqual(paged("## Trip", in: "## Trip ^abc123\n\nRome\n"), "- Trip ^page-ID\n  ## Trip ^abc123\n\n  Rome\n")
        XCTAssertEqual(paged("- ## Trip", in: "- ## Trip ^abc123\n  - Rome\n"), "- Trip ^page-ID\n  - ## Trip ^abc123\n    - Rome\n")
        XCTAssertEqual(paged("- Trip", in: "- Trip ^abc123\n  - Rome\n"), PageBlocks.linkedLine)
    }

    func testTheNoteKeepsItsTitle() {
        let note = "# Rome\n\nOne\n\nTwo\n"
        XCTAssertEqual(paged("# Rome", in: note, title: "# Rome"), PageBlocks.notAPage)
        XCTAssertEqual(paged("# Rome", "One", "Two", in: note, title: "# Rome"), "# Rome\n\n- One ^page-ID\n\n  Two\n")
        XCTAssertEqual(paged("# Rome", "One", in: note, title: "# Rome"), "# Rome\n\n- One ^page-ID\n\nTwo\n")
    }

    func testAHashInCodeOrPropertiesIsNoHeading() {
        XCTAssertEqual(paged("# one", in: "```\n# one\ntwo\n```\n"), PageBlocks.notAPage)
        XCTAssertEqual(paged("# one", in: "---\n# one\na: b\n---\n\nWords\n"), PageBlocks.notAPage)
    }

    // MARK: No word is ever lost

    /// A note of random blocks, every one with a word of its own (`w12`).
    private func randomNote(_ dice: inout SeededKeys) -> String {
        var word = 0, note = "", deepest = 0
        for _ in 0..<Int.random(in: 2...12, using: &dice) {
            let says = { () -> String in word += 1; return "w\(word)" }
            // Set in only under an item: what is set in under a heading is under
            // whatever takes its place.
            let level = Int.random(in: 0...deepest, using: &dice), depth = String(repeating: "  ", count: level)
            let block = switch Int.random(in: 0..<14, using: &dice) {
            case 0: "## \(says())\n"
            case 1: "\(depth)- ### \(says())\n"
            case 2: "\(depth)- [ ] \(says())\n"
            case 3: "\(depth)1. \(says())\n"
            case 4: "> \(says())\n> \(says())\n"
            case 5: "> [!NOTE] \(says())\n> \(says())\n"
            case 6: "```\n\(says())\n\n  \(says())\n```\n"
            case 7: "| \(says()) | b |\n| - | - |\n| \(says()) | d |\n"
            case 8: "\(depth)- \(says()) ^page-\(Int.random(in: 100_000...999_999, using: &dice))\n"
            case 9: "\(says()) ^link\(word)\n"
            case 10: "---\n\n"
            case 11: "\(depth)\(says())\n"
            default: "\(depth)- \(says())\n"
            }
            deepest = BlockModel.isItem(block) ? level + 1 : BlockModel.width(of: block) / 2
            note += block + (Bool.random(using: &dice) ? "\n" : "")
        }
        return Bool.random(using: &dice) ? String(note.drop { $0 == "\n" }.dropLast()) : String(note.drop { $0 == "\n" })
    }

    private func words(_ text: String) -> [String] {
        // (A page's id can look like one of them.)
        masked(text).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.range(of: #"^w\d+$"#, options: .regularExpression) != nil }
    }

    func testAPageMadeOfAnyBlocksHoldsThemAllAndNothingElse() {
        for seed in 1...1_500 {
            var dice = SeededKeys(seed: UInt64(seed))
            let note = randomNote(&dice), text = note as NSString, fences = BlockModel.fences(in: text)
            guard BlockModel.frontmatter(text) == nil else { continue }
            let blocks = BlockModel.blocks(in: NSRange(location: 0, length: text.length), of: text) { line in
                BlockGaps.isBlank(text, line) ? nil : BlockModel.block(at: line, in: text, fences: fences)
            }
            let picked = blocks.filter { _ in Int.random(in: 0..<3, using: &dice) > 0 }
            guard picked.count > 1, let edit = PageBlocks.gathered(picked, in: text) else { continue }
            let after = text.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
            let page = PageBlocks.all(in: after).first { $0.line.location == picked[0].location }
            let within = words(page.map { after.substring(with: $0.block) } ?? "")
            let chosen = words(picked.map { text.substring(with: $0) }.joined())
            // The title first, then the rest as it stood; a title others link
            // to is there twice, as the name and as its line.
            let name = within.first
            XCTAssertEqual(within.filter { $0 != name }, chosen.filter { $0 != name }, "seed \(seed):\n\(note)\n->\n\(after)")
            XCTAssertTrue(chosen.contains(name ?? ""), "seed \(seed):\n\(note)\n->\n\(after)")
            XCTAssertEqual(words(after as String).filter { !within.contains($0) }, words(note).filter { !chosen.contains($0) }, "seed \(seed):\n\(note)\n->\n\(after)")
        }
    }

    /// Page on each heading alone: the words stay in order.
    func testAHeadingOfAnyNoteBecomesAPageWithNoWordLost() {
        for seed in 1...1_500 {
            var dice = SeededKeys(seed: UInt64(seed))
            let note = randomNote(&dice), text = note as NSString
            for head in NoteHeading.lines(in: text, skipping: BlockModel.protectedRanges(text)) {
                guard case .edit(let range, let replacement) = PageBlocks.turned([], at: head.range.location, hidden: [], title: nil, in: text) else {
                    XCTFail("refused, seed \(seed):\n\(note)")
                    continue
                }
                let after = text.replacingCharacters(in: range, with: replacement)
                XCTAssertEqual(words(after), words(note), "seed \(seed):\n\(note)\n->\n\(after)")
            }
        }
    }

    // MARK: The mark and the caret

    /// A page made at the note's end has a line under its card to write on;
    /// one inside, or the one being read, needs none.
    func testAPageThatEndsTheNoteHasALineUnderIt() {
        let read = NSRange(location: 0, length: 4)
        for (note, zoom, expect) in [
            ("Trip", nil, "- Trip ^page-ID\n"),
            ("Trip\nAfter", nil, "- Trip ^page-ID\nAfter"),
            ("Trip\n", nil, "- Trip ^page-ID\n"),
            ("Trip", read, "- Trip ^page-ID"),
            ("- Trip\n  - Hotel\n    - Seat", nil, "- Trip ^page-ID\n  - Hotel\n    - Seat\n"),
            ("- Trip\n  - Hotel\n", nil, "- Trip ^page-ID\n  - Hotel\n"),
            ("- Trip\n  - Hotel\n- After", nil, "- Trip ^page-ID\n  - Hotel\n- After"),
        ] as [(NSString, NSRange?, String)] {
            guard case .edit(let range, let replacement) = PageBlocks.turned([], at: 0, hidden: [], title: nil, in: note) else { return XCTFail("refused") }
            let (edit, caret) = PageBlocks.landing((range, replacement), open: .init(zoom: zoom), in: note)
            XCTAssertEqual(masked(note.replacingCharacters(in: edit.range, with: edit.replacement)), expect, "\(note)")
            XCTAssertEqual(caret, 6, "after the title's words: \(note)")
        }
    }

    /// The numbers in the page count from 1, in the same step. (A page is a
    /// bullet, which ends a numbered list: the one after it keeps its number.)
    func testNumbersCountAgainInAPage() throws {
        let note = "1. a\n2. b\n3. c\n4. d\n" as NSString, picked = ["2. b", "3. c"].map { note.lineRange(for: note.range(of: $0)) }
        let (edit, caret) = PageBlocks.landing(try XCTUnwrap(PageBlocks.gathered(picked, in: note)), open: .init(), in: note)
        let after = note.replacingCharacters(in: edit.range, with: edit.replacement)
        XCTAssertEqual(masked(after), "1. a\n- b ^page-ID\n  1. c\n4. d\n")
        XCTAssertEqual(caret, 8, "after the title's words")
    }

    /// A code block left open ends with the page, or it took in what follows.
    func testACodeBlockLeftOpenEndsInThePage() {
        XCTAssertEqual(gathered("# T", "```", in: "# T\n\nStays\n\n```\ncode"), "- T ^page-ID\n  ```\n  code\n  ```\n\nStays")
    }

    /// The open page closes for a change to its own line, not for one in it.
    func testOnlyAChangeToItsOwnLineClosesTheOpenPage() {
        let note = "- Trip ^page-ab12cd\n  - Hotel\n- Next" as NSString, page = NSRange(location: 0, length: 30)
        let edit = { (words: String) -> [BlockOps.Edit] in [(note.range(of: words), "x")] }
        XCTAssertTrue(PageBlocks.touchesOpen(page, edit("Trip"), in: note))
        XCTAssertFalse(PageBlocks.touchesOpen(page, edit("  - Hotel"), in: note))
        XCTAssertFalse(PageBlocks.touchesOpen(nil, edit("Trip"), in: note))
        XCTAssertFalse(PageBlocks.touchesOpen(NSRange(location: 30, length: 6), edit("- Next"), in: note), "zoomed into an item that is no page")
    }

    /// The mark is out of sight after words, on any kind of line, and stays
    /// all there is to see on a page with no name yet.
    func testTheMarkHidesAfterTheWordsOnly() {
        let hides: [(line: String, range: NSRange?)] = [
            ("- Trip ^page-ab12cd", NSRange(location: 6, length: 13)), ("  - [ ] Trip ^page-ab12cd", NSRange(location: 12, length: 13)),
            ("Trip ^page-ab12cd", NSRange(location: 4, length: 13)), ("- ^page-ab12cd", nil), ("- Trip ^ab12cd", nil), ("- Trip", nil),
        ]
        for (line, range) in hides { XCTAssertEqual(PageBlocks.hiddenMark(in: line), range, line) }
    }

    /// A page with no name gives none: the next block's words do.
    func testAPageWithNoNameTakesTheOthersWords() {
        XCTAssertEqual(gathered("- ^page", "Trip", in: "- ^page-ab12cd\n  - Hotel\n\nTrip\n"), "- Trip ^page-ID\n  - ^page-ID\n    - Hotel\n")
    }

    /// A page in a list keeps its place in it, whatever it becomes: at the
    /// margin its lines took in the item after it.
    func testANestedPageStaysAtItsDepth() {
        let note = "- All\n  - Trip ^page-ab12cd\n    - Hotel\n  - Next\n"
        for (prefix, words) in [("", "\n  Trip\n"), ("## ", "  ## Trip\n"), ("> ", "  > Trip\n")] {
            for keepIndent in [true, false] {
                XCTAssertEqual(turned("  - Trip", into: prefix, keepIndent: keepIndent, in: note), "- All\n\(words)  - Hotel\n  - Next\n", prefix)
            }
        }
    }

    /// The caret has no place in a hidden mark: the end of the words, or the
    /// line below for a step right from there.
    func testTheCaretStepsOverAMark() {
        let note = "- Trip ^page-ab12cd\nNext" as NSString, tail = NSRange(location: 6, length: 13), all = NSRange(location: 0, length: 24)
        let step = { (old: Int?, new: Int, shown: NSRange) in BlockIds.step(over: tail, from: old.map { NSRange(location: $0, length: 0) }, to: new, within: shown, in: note) }
        XCTAssertEqual([step(6, 7, all), step(nil, 7, all), step(20, 19, all), step(3, 6, all), step(6, 20, all)], [20, 6, 6, 6, 20])
        XCTAssertEqual(step(6, 7, NSRange(location: 0, length: 20)), 6, "the open page alone is shown")
    }

    func testTheCaretGoesToTheEndOfTheTitlesWords() {
        for (written, words) in [("- Trip ^page-ab12cd\n  - Hotel", "- Trip"), ("\n- Trip ^page-ab12cd\n", "\n- Trip"), ("Trip\n- Hotel", "Trip"), ("- ^page-ab12cd\n  Hotel", "- ")] {
            XCTAssertEqual(PageBlocks.caret(after: (NSRange(location: 10, length: 3), written)), 10 + (words as NSString).length, written)
        }
    }

    /// Another kind picked with `/` or on the format bar leaves a page one.
    func testAMarkerPickedOnAPagesLineLeavesItAPage() {
        let note = "- Trip ^page-ab12cd\n- Hotel" as NSString
        XCTAssertNil(NotePick.marker("## ").edit(at: 6, in: note))
        XCTAssertNotNil(NotePick.marker("## ").edit(at: note.length, in: note))
        let left = "Trip ^page-ab12cd\nNext" as NSString
        XCTAssertEqual(NotePick.marker("- ").edit(at: 4, in: left).map { left.replacingCharacters(in: $0.range, with: $0.text) }, "- Trip\nNext", "a mark left on words goes")
    }

    func testAnyPageTurnedBackKeepsEveryWordInOrder() {
        for seed in 1...1_500 {
            var dice = SeededKeys(seed: UInt64(seed))
            let note = randomNote(&dice), text = note as NSString
            for page in PageBlocks.all(in: text) {
                for prefix in ["", "## ", "> ", "- ", "- [ ] "] {
                    let edit = BlockOps.turned(page.line, into: prefix, keepIndent: prefix.isEmpty || prefix.hasPrefix("-"), in: text)
                    let after = text.replacingCharacters(in: edit.range, with: edit.replacement)
                    XCTAssertEqual(words(after), words(note), "seed \(seed), \(prefix):\n\(note)\n->\n\(after)")
                    XCTAssertEqual(PageBlocks.all(in: after as NSString).count, PageBlocks.all(in: text).count - 1, "seed \(seed)")
                }
            }
        }
    }
}
