import XCTest
@testable import Kore_Native

/// `text` once the block that has `word` in it goes past the one beside it;
/// nil when it stays.
func moving(_ word: String, up: Bool, in text: String) -> String? {
    let note = text as NSString, fences = BlockModel.fences(in: note), read = BlockModel.reader(of: note, fences: fences)
    guard let block = read(note.lineRange(for: note.range(of: word))),
          let move = BlockMove([block], up: up, in: note, fences: fences, block: read) else { return nil }
    return note.replacingCharacters(in: move.edit.range, with: move.edit.replacement)
}

/// Blocks set down somewhere else, as a key, a menu or a drag asks.
final class BlockMoveTests: XCTestCase {
    /// `text` once the blocks with `words` in them land at the line of `target` (nil: the end).
    private func dropping(_ words: String..., before target: String?, in text: String) -> String? {
        let note = text as NSString, read = BlockModel.reader(of: note, fences: BlockModel.fences(in: note))
        let blocks = words.compactMap { read(note.lineRange(for: note.range(of: $0))) }
        return BlockMove(blocks, to: target.map { note.lineRange(for: note.range(of: $0)).location } ?? note.length, in: note)
            .map { note.replacingCharacters(in: $0.edit.range, with: $0.edit.replacement) }
    }

    /// Nothing goes over the note's title or its properties, and they go nowhere.
    func testNothingGoesOverTheTitle() {
        for text in ["# T\n\na\n\nb\n", "---\nid: 1\n---\n# T\na\nb\n"] {
            let note = text as NSString, item = note.range(of: "b\n"), title = note.range(of: "# T\n")
            for target in [0, title.location] { XCTAssertNil(BlockMove([item], to: target, in: note), "\(target) of \(text.debugDescription)") }
            XCTAssertNil(BlockMove([title], to: note.length, in: note), "the title of \(text.debugDescription)")
            XCTAssertNotNil(BlockMove([item], to: NSMaxRange(title), in: note), "right under it")
        }
    }

    // MARK: Sections

    private let plan = "# T\n\nIntro\n\n## A\n\na\n\n### Deep\n\nd\n\n## B\n\nb\n"

    /// A title goes with its words, past the whole section beside it.
    func testATitleTakesItsSectionPastTheOneBeside() {
        XCTAssertEqual(moving("## A", up: false, in: plan), "# T\n\nIntro\n\n## B\n\nb\n\n## A\n\na\n\n### Deep\n\nd\n")
        XCTAssertEqual(moving("## B", up: true, in: plan), "# T\n\nIntro\n\n## B\n\nb\n\n## A\n\na\n\n### Deep\n\nd\n")
    }

    /// Over words with no title of their own it would take them in: it stays. Under the last there is nothing.
    func testASectionAtTheEdges() {
        XCTAssertNil(moving("## A", up: true, in: plan))
        XCTAssertNil(moving("## B", up: false, in: plan))
        XCTAssertNil(moving("# T", up: false, in: plan))
    }

    /// Out of the section it is in, and into the next under its first words.
    func testASmallerSectionLeavesTheOneItIsIn() {
        XCTAssertEqual(moving("### Deep", up: true, in: plan), "# T\n\nIntro\n\n### Deep\n\nd\n\n## A\n\na\n\n## B\n\nb\n")
        XCTAssertEqual(moving("### Deep", up: false, in: plan), "# T\n\nIntro\n\n## A\n\na\n\n## B\n\nb\n\n### Deep\n\nd\n")
    }

    // MARK: Quotes

    /// A quote is passed whole, and goes whole from any of its lines.
    func testAQuoteIsOneBlock() {
        XCTAssertEqual(moving("Para", up: false, in: "Para\n\n> a\n> b\n"), "> a\n> b\n\nPara\n")
        XCTAssertEqual(moving("> b", up: true, in: "Para\n\n> a\n> b\n"), "> a\n> b\n\nPara\n")
    }

    /// One of its lines picked alone, as the iPhone can, moves among the others.
    func testALineOfAQuotePickedAloneMovesInIt() throws {
        let note = "> a\n> b\n\nPara\n" as NSString, picked = [note.range(of: "> b\n")], fences = BlockModel.fences(in: note)
        let move = try XCTUnwrap(BlockMove(picked, up: true, in: note, fences: fences, block: BlockModel.reader(of: note, fences: fences, picked: picked)))
        XCTAssertEqual(note.replacingCharacters(in: move.edit.range, with: move.edit.replacement), "> b\n> a\n\nPara\n")
    }

    // MARK: Lists

    /// The first and the last item of a list leave it at the margin, never from under another.
    func testAnItemLeavesItsListAtTheEnds() {
        XCTAssertEqual(moving("- a", up: true, in: "One\n\n- a\n- b\n"), "- a\n\nOne\n\n- b\n")
        XCTAssertEqual(moving("- b", up: false, in: "- a\n- b\n\nOne\n"), "- a\n\nOne\n\n- b\n")
        XCTAssertNil(moving("- in", up: true, in: "- a\n  - in\n- b\n"))
        XCTAssertNil(moving("- in", up: false, in: "- a\n  - in\n- b\n"))
    }

    /// An item with words set in under it is one of its list too: no room comes between.
    func testItemsWithWordsUnderThemStayTight() {
        XCTAssertEqual(dropping("Two", before: "- One", in: "Up.\n\n- One\n  a\n- Two\n  b\n\nDown.\n"), "Up.\n\n- Two\n  b\n- One\n  a\n\nDown.\n")
        XCTAssertEqual(moving("One", up: false, in: "Up.\n\n- One\n  a\n- Two\n  b\n\nDown.\n"), "Up.\n\n- Two\n  b\n- One\n  a\n\nDown.\n")
        // Words of no list that end set in keep their room.
        XCTAssertEqual(dropping("Item", before: "Down", in: "- Item\n\nWords\n  set in\nDown.\n"), "Words\n  set in\n\n- Item\n\nDown.\n")
    }

    /// Numbers go by place, from the one the list started with, in the same edit.
    func testNumbersCountAgainInTheListsLeftAndJoined() {
        XCTAssertEqual(moving("b", up: true, in: "3. a\n4. b\n"), "3. b\n4. a\n")
        XCTAssertEqual(dropping("one", before: "y", in: "1. one\n2. two\n3. three\n\nMid\n\n5. x\n6. y\n"),
                       "1. two\n2. three\n\nMid\n\n5. x\n6. one\n7. y\n")
    }

    /// What was between the two stays between them, there and back: a loose list
    /// loose, a tight one tight, as many empty lines, the note's own line ends.
    func testTheRoomBetweenTwoBlocksStays() {
        for (text, word, swapped) in [("- a\n\n- b\n", "- a", "- b\n\n- a\n"), ("- a\n- b", "- a", "- b\n- a"), ("# H\nOne\n\n\nTwo\n", "One", "# H\nTwo\n\n\nOne\n"),
                                      ("---\nid: 1\n---\nOne\n\nTwo", "One", "---\nid: 1\n---\nTwo\n\nOne"), ("x\r\nOne\r\n> q\r\n", "One", "x\r\n> q\r\n\r\nOne\r\n"),
                                      ("One\r\n\r\nTwo", "One", "Two\r\n\r\nOne")] {
            XCTAssertEqual(moving(word, up: false, in: text), swapped, text.debugDescription)
            guard !text.contains(">") else { continue }
            XCTAssertEqual(moving(word, up: true, in: swapped), text, "\(swapped.debugDescription), back")
        }
    }

    /// Set down over a title, a block has room where there was room.
    func testABlockOverATitleHasTheRoomThatWasThere() {
        XCTAssertEqual(dropping("- b", before: "## K", in: "- a\n- b\n\n# H\n## K\n"), "- a\n\n# H\n- b\n## K\n")
        XCTAssertEqual(dropping("- b", before: "## K", in: "- a\n- b\n\nP\n\n## K\n"), "- a\n\nP\n\n- b\n\n## K\n")
        XCTAssertEqual(moving("Words", up: true, in: "Up\n\n## A\nWords\n"), "Up\n\nWords\n## A\n")
    }

    /// Every list a block left counts on from its own first number.
    func testEveryListLeftCountsAgain() {
        XCTAssertEqual(dropping("a1", "p", before: nil, in: "1. a1\n2. a2\n\nMid\n\n5. p\n6. q\n\nEnd\n"),
                       "1. a2\n\nMid\n\n5. q\n\nEnd\n\n1. a1\n2. p\n")
    }

    /// The buttons ask on every move of the caret, and say what the move does.
    func testWhatCanMoveIsWhatMoves() {
        for text in [plan, "Up\n\n- a\n  - in\n- b\n\nDown\n\n> q\n> r\n\n## T\n\n| a |\n| - |\n| b |\n", "Words\n## A\n## B\n- x\n\n  y\n", "- a\n  - in\n    - deep\n  - by\nEnd"] {
            let note = text as NSString, fences = BlockModel.fences(in: note), read = BlockModel.reader(of: note, fences: fences)
            for block in BlockModel.blocks(in: NSRange(location: 0, length: note.length), of: note, block: read) + [note.range(of: "  - in\n")] where block.length > 0 {
                for up in [true, false] {
                    XCTAssertEqual(BlockMove.hasPlace(for: [block], up: up, in: note, fences: fences, block: read),
                                   BlockMove.place(for: [block], up: up, in: note, fences: fences, block: read) != nil, "\(note.substring(with: block)) up: \(up)")
                }
            }
        }
    }

    /// A copy pasted on an empty line goes in as deep as a block dropped there.
    func testACopyTakesTheDepthOfItsEmptyLine() {
        let landing = { (copy: String, note: String) -> String in
            let caret = (note as NSString).range(of: "‸").location
            return WholeLines.landing(copy, at: caret, in: note.replacingOccurrences(of: "‸", with: "") as NSString)
        }
        XCTAssertEqual(landing("  - in\n    - deep\n", "Text\n\n‸"), "- in\n  - deep\n")
        XCTAssertEqual(landing("  - in\n    - deep\n", "- a\n‸\n    - x\n"), "    - in\n      - deep\n")
        XCTAssertEqual(landing("- in\n", "- a\n‸\n"), "- in\n")
        XCTAssertEqual(landing("  - in\n", "- a ‸\n"), "  - in\n", "words take a paste their own way")
    }

    // MARK: Several, and the caret

    /// An item picked with the one that holds it goes with it, once.
    func testAnItemPickedWithItsHolderGoesOnce() {
        XCTAssertEqual(dropping("- a", "- in", before: nil, in: "- a\n  - in\n- b\n"), "- b\n- a\n  - in\n")
    }

    /// The caret stays on its letter, in the block that moved, beside it and past it.
    func testTheCaretStaysOnItsLetter() throws {
        let note = "Up\n\n1. one\n   1. in\n2. two\n\nDown\n" as NSString, fences = BlockModel.fences(in: note), read = BlockModel.reader(of: note, fences: fences)
        for (word, up) in [("two", true), ("one", false), ("Up", false), ("Down", true)] {
            let move = try XCTUnwrap(BlockMove([XCTUnwrap(read(note.lineRange(for: note.range(of: word))))], up: up, in: note, fences: fences, block: read))
            let after = note.replacingCharacters(in: move.edit.range, with: move.edit.replacement) as NSString
            for letters in ["Up", "one", "in", "two", "Down"] {
                let was = note.range(of: letters), now = after.range(of: letters)
                XCTAssertEqual(move.place(NSRange(location: was.location + 1, length: 0)).location, now.location + 1, "\(letters), when \(word) moved")
                XCTAssertEqual(move.place(was), now, "\(letters) selected, when \(word) moved")
            }
        }
    }

    /// Blocks picked whole are picked whole where they land.
    func testPickedBlocksStayPicked() throws {
        let note = "x\n1. a\n2. b\n" as NSString, blocks = [note.range(of: "1. a\n"), note.range(of: "2. b\n")]
        let move = try XCTUnwrap(BlockMove(blocks, to: 0, in: note))
        let after = note.replacingCharacters(in: move.edit.range, with: move.edit.replacement) as NSString
        XCTAssertEqual(after.substring(with: move.place(NSUnionRange(blocks[0], blocks[1]))), "1. a\n2. b\n")
        XCTAssertEqual(move.starts, [after.range(of: "1. a").location, after.range(of: "2. b").location])
    }

    /// Read alone, a block's own line stays on top and nothing leaves the page.
    func testNothingLeavesWhatIsReadAlone() {
        let note = "- x\n- Trip\n  - a\n  - b\n- y\n" as NSString, fences = BlockModel.fences(in: note), read = BlockModel.reader(of: note, fences: fences)
        let trip = note.range(of: "- Trip\n  - a\n  - b\n")
        let place = { (word: String, up: Bool) in BlockMove.place(for: [note.lineRange(for: note.range(of: word))], up: up, within: trip, in: note, fences: fences, block: read) }
        XCTAssertNil(place("- a", true))
        XCTAssertNil(place("- b", false))
        XCTAssertEqual(place("- b", true), note.range(of: "  - a").location)
    }
}
