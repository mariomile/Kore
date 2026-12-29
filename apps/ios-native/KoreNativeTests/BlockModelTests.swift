import XCTest
@testable import Kore_Native

/// The one block definition iPhone and Mac share (EditorCore/BlockModel,
/// BlockOps): what a block is, and the edits on it.
final class BlockModelTests: XCTestCase {
    private func line(_ text: NSString, _ needle: String) -> NSRange {
        text.lineRange(for: NSRange(location: text.range(of: needle).location, length: 0))
    }

    private func block(_ text: String, _ needle: String) -> String {
        let t = text as NSString
        return t.substring(with: BlockModel.block(at: line(t, needle), in: t))
    }

    private func apply(_ move: BlockOps.Move?, to text: String) -> String {
        guard let move else { return text }
        return (text as NSString).replacingCharacters(in: move.range, with: move.replacement)
    }

    // MARK: What a selection covers

    /// Blank lines between blocks are nobody's, and end nothing: every block
    /// past them is still selected (Mac 2026-12-21: only the first had its card).
    func testASelectionAcrossBlankLinesHoldsEveryBlock() {
        let text = "One\n\n- two\n  - child\n\n\nThree\n" as NSString
        let blocks = BlockModel.blocks(in: NSRange(location: 0, length: text.length), of: text) { line in
            BlockModel.isBlank(text.substring(with: line)) ? nil : BlockModel.block(at: line, in: text)
        }
        XCTAssertEqual(blocks.map { text.substring(with: $0) }, ["One\n", "- two\n  - child\n", "Three\n"])
    }

    // MARK: What folds

    /// An item folds what `block(at:)` takes under it, the same rule.
    func testParentItemsAreTheItemsWithChildren() {
        let text = "# T\n\n- a\n  - b\n\n    - c\n  - d\n- e\n- f\n  text under f\n\nAfter\n" as NSString
        let items = BlockModel.parentItems(in: text)
        XCTAssertEqual(items.map { text.substring(with: $0.line) }, ["- a\n", "  - b\n", "- f\n"])
        XCTAssertEqual(items.map { text.substring(with: $0.children) }, ["  - b\n\n    - c\n  - d\n", "\n    - c\n", "  text under f\n"])
        for item in items {
            XCTAssertEqual(NSMaxRange(item.children), NSMaxRange(BlockModel.block(at: item.line, in: text)), "the fold ends where the block does")
        }
    }

    func testFencesAndFrontmatterNeverFold() {
        let text = "---\ntags: [a]\n---\n- a\n  ```\n- not an item\n  ```\n```\n- in code\n  - deeper\n```\n" as NSString
        let items = BlockModel.parentItems(in: text)
        XCTAssertEqual(items.map { text.substring(with: $0.line) }, ["- a\n"])
        XCTAssertEqual(text.substring(with: items[0].children), "  ```\n- not an item\n  ```\n", "a fence under an item is one of its lines")
    }

    /// The rule the iPhone and the Mac share for Return on a folded bullet.
    func testReturnAfterAFoldedBulletGoesUnderItsLines() {
        func returned(_ marked: String) -> String? {
            let caret = (marked as NSString).range(of: "|").location
            let text = NSMutableString(string: marked.replacingOccurrences(of: "|", with: ""))
            guard let new = BlockModel.returnAfterFoldedBullet(caret, in: text) else { return nil }
            text.insert(new.insert, at: new.at)
            text.insert("|", at: new.caret)
            return text as String
        }
        XCTAssertEqual(returned("+ a|\n  - b\n- c\n"), "+ a\n  - b\n- |\n- c\n")
        XCTAssertEqual(returned("+ a|\n  - b\n\n    - c\n\nAfter"), "+ a\n  - b\n\n    - c\n- |\n\nAfter")
        XCTAssertEqual(returned("\t+ 👩‍🚀|\n\t\t- b"), "\t+ 👩‍🚀\n\t\t- b\n\t- |", "the file's last line, nested")
        XCTAssertNil(returned("+ a|b\n  - c\n"), "inside the words it splits")
        XCTAssertNil(returned("- a|\n  - b\n"), "open")
        XCTAssertNil(returned("+ a|\n+ b\n"), "a plain + list")
        XCTAssertNil(returned("|"), "an empty note")
    }

    /// Only bullets fold, and a folded one is written `+ ` (Tauri, the Mac).
    func testBulletFoldsAreTheirMarker() {
        let text = "- [ ] Plan\n  - step\n1. Plan\n   - step\n- Plan\n  - step\n+ Plan\n  - step\n- Alone\n" as NSString
        let sections = HeadingFolds.sections(text)
        XCTAssertEqual(sections.map(\.key), ["list:Plan:0", "list:Plan:1"], "to-dos and numbers do not fold")
        XCTAssertEqual(sections.map(\.startsFolded), [false, true])
        let open = line(text, "- Plan\n")
        let fold = BlockModel.bulletFoldEdit(open, in: text)
        XCTAssertEqual(fold?.marker, "+")
        XCTAssertEqual(fold?.range, NSRange(location: open.location, length: 1))
        XCTAssertEqual(BlockModel.bulletFoldEdit(line(text, "+ Plan"), in: text)?.marker, "-")
        XCTAssertNil(BlockModel.bulletFoldEdit(line(text, "+ Plan"), in: text, open: false), "already shut")
        XCTAssertNil(BlockModel.bulletFoldEdit(line(text, "- Alone"), in: text), "nothing under it")
        XCTAssertNil(BlockModel.bulletFoldEdit(line(text, "- [ ] Plan"), in: text), "a to-do keeps its box")
        XCTAssertFalse(BlockModel.isFoldedBullet("+ [ ] round task"), "Kore's round to-do is no folded bullet")
    }

    // MARK: What a block is

    func testItemTakesItsChildren() {
        XCTAssertEqual(block("- a\n  - b\n    - c\n- d\n", "- a"), "- a\n  - b\n    - c\n")
        XCTAssertEqual(block("- a\n  - b\n- d\n", "  - b"), "  - b\n")
    }

    /// The bug both apps had: a blank line inside an item cut it short, so a
    /// move or an indent left the rest behind.
    func testBlankLineInsideItemStaysWithIt() {
        let text = "- a\n  first\n\n  after the blank\n- b\n"
        XCTAssertEqual(block(text, "- a"), "- a\n  first\n\n  after the blank\n")
    }

    func testTrailingBlankIsNotTheBlocks() {
        XCTAssertEqual(block("- a\n  - b\n\nNext\n", "- a"), "- a\n  - b\n")
    }

    func testHeadingIsItsLine() {
        XCTAssertEqual(block("## Plan\n- a\n", "## Plan"), "## Plan\n")
    }

    func testTableIsOneBlockFromAnyRow() {
        let text = "Intro\n| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\nAfter\n"
        let whole = "| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n"
        XCTAssertEqual(block(text, "| A"), whole)
        XCTAssertEqual(block(text, "| 3"), whole)
    }

    func testCodeFenceIsOneBlock() {
        let text = "x\n```swift\nlet a = 1\n- not a list\n```\ny\n"
        XCTAssertEqual(block(text, "- not"), "```swift\nlet a = 1\n- not a list\n```\n")
    }

    func testFenceInFrontmatterIsNotAFence() {
        let fences = BlockModel.fences(in: "---\nk: ```\n---\n```\ncode\n```\n" as NSString)
        XCTAssertEqual(fences.count, 1)
    }

    func testXCardIsOneBlock() {
        let text = "- [@kore](https://x.com/kore/status/123)\n  > the post\n- next\n"
        XCTAssertEqual(block(text, "  > the"), "- [@kore](https://x.com/kore/status/123)\n  > the post\n")
    }

    func testSubtreeEndMatchesBlock() {
        let lines = ["- a", "  one", "", "  two", "- b"]
        XCTAssertEqual(BlockModel.subtreeEnd(lines, 0), 4)
        XCTAssertEqual(BlockModel.subtreeEnd(["# H", "  x"], 0), 1)
    }

    // MARK: Move up and down

    func testMoveItemDownCarriesBlankLinedChild() {
        let text = "- a\n  first\n\n  after\n- b\n"
        let t = text as NSString
        XCTAssertEqual(apply(BlockOps.move(at: 0, up: false, in: t), to: text), "- b\n- a\n  first\n\n  after\n")
    }

    func testMoveSkipsTableWhole() {
        let text = "Top\n| A |\n|---|\n| 1 |\nBottom\n"
        let t = text as NSString
        let moved = apply(BlockOps.move(at: t.range(of: "Bottom").location, up: true, in: t), to: text)
        XCTAssertEqual(moved, "Top\nBottom\n| A |\n|---|\n| 1 |\n")
    }

    /// Words right under a table would be a row of it: an empty line keeps them apart.
    func testMoveFromInsideTableMovesTheTable() {
        let text = "Top\n| A |\n|---|\n| 1 |\n"
        let t = text as NSString
        XCTAssertEqual(apply(BlockOps.move(at: t.range(of: "| 1").location, up: true, in: t), to: text), "| A |\n|---|\n| 1 |\n\nTop\n")
    }

    func testLooseListItemsSwapAndKeepTheirGap() {
        let text = "- a\n\n- b\n"
        let t = text as NSString
        XCTAssertEqual(apply(BlockOps.move(at: t.range(of: "- b").location, up: true, in: t), to: text), "- b\n\n- a\n")
        XCTAssertEqual(apply(BlockOps.move(at: 0, up: false, in: t), to: text), "- b\n\n- a\n")
    }

    /// As on Tauri: "steps any block over the block next to it".
    func testTopLevelBlocksStepOverEachOtherAcrossABlankLine() {
        let moved = { (text: String, word: String, up: Bool) -> String? in
            let t = text as NSString
            return BlockOps.move(at: t.range(of: word).location, up: up, in: t).map { self.apply($0, to: text) }
        }
        XCTAssertEqual(moved("One\n\nTwo\n", "Two", true), "Two\n\nOne\n")
        XCTAssertEqual(moved("One\n\nTwo", "One", false), "Two\n\nOne")
        XCTAssertEqual(moved("# T\n\nOne\n\n- a\n  - b\n", "- a", true), "# T\n\n- a\n  - b\n\nOne\n")
        XCTAssertEqual(moved("## H\nOne\n\nTwo\n", "One", false), "## H\nTwo\n\nOne\n")
        // Never over the title or into the frontmatter.
        XCTAssertNil(moved("# T\n\nOne\n", "One", true))
        XCTAssertNil(moved("# T\n\nOne\n", "# T", false))
        XCTAssertNil(moved("---\nid: 1\n---\n\nOne\n", "One", true))
        // Never where the swap would run a block into its new neighbour.
        XCTAssertNil(moved("- a\n- b\n\nOne\n", "- b", false))
        XCTAssertNil(moved("- a\n- b\n\nOne\n", "One", true))
        XCTAssertNil(moved("One\n\nTwo\nTwo more\n", "One", false))
        // A loose list stays whole: no item leaves it, nothing lands inside it.
        XCTAssertNil(moved("- a\n\n- b\n\nOne\n", "- b", false))
        XCTAssertNil(moved("1. a\n\n2. b\n\nOne\n", "One", true))
        XCTAssertNil(moved("One\n\n- a\n\n- b\n", "One", false))
        // Windows line ends: no line is added.
        XCTAssertEqual(moved("One\r\n\r\nTwo\r\n", "One", false), "Two\r\n\r\nOne\r\n")
    }

    /// Right under the closing `---` or the title a line has nowhere to go up:
    /// swapped with the fence it became a property, gone from the page.
    func testALineStopsUnderThePropertiesAndTheTitle() {
        let moved = { (text: String, word: String) -> String? in
            let note = text as NSString
            return BlockOps.move(at: note.range(of: word).location, up: true, in: note).map { self.apply($0, to: text) }
        }
        let fields = "---\nstatus: active\n---\n"
        XCTAssertNil(moved(fields + "Words\nMore\n", "Words"))
        XCTAssertNil(moved(fields + "# Harbour plan\nWords", "Words"))
        XCTAssertEqual(moved(fields + "Words\nMore\n", "More"), fields + "More\nWords\n")
        XCTAssertEqual(moved("---\n\nWords\nMore\n", "More"), "---\n\nMore\nWords\n")
    }

    func testItemNeverLeavesItsList() {
        let t = "Text\n- a\n" as NSString
        XCTAssertNil(BlockOps.move(at: t.range(of: "- a").location, up: true, in: t))
    }

    func testMoveKeepsCaretInBlockAndFirstNumber() {
        let text = "3. a\n4. b\n"
        let t = text as NSString
        let move = BlockOps.move(at: t.range(of: "b").location, up: true, in: t)
        XCTAssertEqual(move?.firstNumber, 3)
        XCTAssertEqual(move?.caret, 3)
    }

    /// `words` moved together: the note after it, and the first line of each then.
    private func moved(_ text: String, _ words: [String], up: Bool) -> [String]? {
        let note = text as NSString, fences = BlockModel.fences(in: note)
        let blocks = words.map { BlockModel.block(at: note.lineRange(for: note.range(of: $0)), in: note, fences: fences) }
        guard let move = BlockOps.move(blocks, up: up, in: note, fences: fences) else { return nil }
        let after = note.replacingCharacters(in: move.edit.range, with: move.edit.replacement) as NSString
        return [after as String] + move.starts.map { after.substring(with: after.lineRange(for: NSRange(location: $0, length: 0))).trimmingCharacters(in: .newlines) }
    }

    func testSelectedBlocksMoveTogether() {
        XCTAssertEqual(moved("a\nb\nc\nd", ["b", "d"], up: true), ["b\na\nd\nc", "b", "d"], "a gap stays a gap")
        XCTAssertEqual(moved("a\nb\nc\nd", ["a", "b"], up: false), ["c\na\nb\nd", "a", "b"])
        XCTAssertEqual(moved("a\nb\nc\nd", ["b", "c"], up: false), ["a\nd\nb\nc", "b", "c"], "no newline at the end")
        XCTAssertNil(moved("a\nb\nc\nd", ["b", "d"], up: false), "the last one has nowhere to go: neither has")
        XCTAssertEqual(moved("top\n\n# Head\n\nwords\n\n- item\n", ["# Head", "words", "- item"], up: true),
                       ["# Head\n\nwords\n\n- item\n\ntop\n", "# Head", "words", "- item"], "blocks of any kind over a blank line")
        XCTAssertEqual(moved("top\n\n- one\n- two\n", ["- one", "- two"], up: true), ["- one\n- two\n\ntop\n", "- one", "- two"], "a whole list")
        XCTAssertNil(moved("top\n\nwords\n\n- one\n- two\n", ["words", "- one"], up: true), "nothing lands inside a list")
        XCTAssertNil(moved("- a\n- b\n\nwords\n", ["- b", "words"], up: true), "words don't go into a list")
        XCTAssertEqual(moved("- a\n  - in a\n- b\n\n- c\n", ["- b", "- c"], up: true), ["- b\n\n- c\n- a\n  - in a\n", "- b", "- c"], "over all of the item above")
        XCTAssertEqual(moved("9. a\n10. b\n11. c\n", ["10. b", "11. c"], up: true), ["9. b\n11. c\n9. a\n", "9. b", "11. c"], "the list keeps its first number")
        XCTAssertEqual(moved("9. a\n10. b\n", ["9. a"], up: false), ["9. b\n9. a\n", "9. a"])
    }

    /// A number in the words is not the list's.
    func testAMoveTouchesOnlyTheListsOwnNumber() {
        XCTAssertEqual(moved("3. Buy milk\n- See chapter 7. Then rest\n", ["- See"], up: true), ["- See chapter 7. Then rest\n3. Buy milk\n", "- See chapter 7. Then rest"])
        XCTAssertEqual(moved("3. Buy milk\n\nShipped in 2024. Next is Rome.\n", ["Shipped"], up: true), ["Shipped in 2024. Next is Rome.\n\n3. Buy milk\n", "Shipped in 2024. Next is Rome."])
        XCTAssertEqual(moved("3. Buy milk\n\n## Plan 2025. Draft\n", ["3. Buy"], up: false), ["## Plan 2025. Draft\n\n3. Buy milk\n", "3. Buy milk"])
        XCTAssertEqual(moved("3. Buy milk\n\n> [!note] Rule 12. Rest\n> 7. sleep\n", ["> [!note]"], up: true), ["> [!note] Rule 12. Rest\n> 7. sleep\n\n3. Buy milk\n", "> [!note] Rule 12. Rest"])
        XCTAssertEqual(moved("3. Buy milk\n\n> 12. a quote\n", ["> 12"], up: true), ["> 12. a quote\n\n3. Buy milk\n", "> 12. a quote"])
        XCTAssertEqual(moved("- in\n  9. a\n  10. b 7. c\n  11. d\n", ["10. b", "11. d"], up: true), ["- in\n  9. b 7. c\n  11. d\n  9. a\n", "  9. b 7. c", "  11. d"], "an item set in, its own number only")
        XCTAssertEqual(moved("9. a\n10. b\n\n- c\n- d\n", ["10. b", "- d"], up: true), ["9. b\n9. a\n\n- d\n- c\n", "9. b", "- d"], "a shorter number moves the starts below it")
    }

    /// Whatever moves, the note keeps its lines: only list numbers and the order are new.
    func testAMoveKeepsEveryWord() {
        var random = SeededKeys(seed: 7)
        let pieces = ["1. one 7. a", "9. nine", "10. ten", "- See chapter 7. Then", "* star 12. b", "Shipped in 2024. Next", "## Plan 2025. Draft", "> 4. quoted", "> [!note] Rule 12. x\n> 7. y",
                      "  1. in", "  - in 3. c", "    2. deep", "| 1. a | b |\n|---|---|\n| 2. c | d |", "```\n1. code\n5. code\n```", "- [ ] task 6. d", "2024. A year", "", ""]
        let bare = { (text: String) in text.components(separatedBy: "\n").map { $0.replacingOccurrences(of: #"^(\s*)\d+(?=\. )"#, with: "$1#", options: .regularExpression) } }
        var moves = 0
        for _ in 0..<4000 {
            let text = (0..<Int.random(in: 2...8, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined(separator: "\n") + (Bool.random(using: &random) ? "\n" : "")
            let note = text as NSString, fences = BlockModel.fences(in: note), up = Bool.random(using: &random)
            let blocks = BlockModel.blocks(in: NSRange(location: 0, length: note.length), of: note) { line in
                BlockModel.isBlank(note.substring(with: line)) ? nil : BlockModel.block(at: line, in: note, fences: fences)
            }.filter { _ in Int.random(in: 0..<3, using: &random) == 0 }
            guard !blocks.isEmpty, let move = BlockOps.move(blocks, up: up, in: note, fences: fences) else { continue }
            moves += 1
            let after = NSMutableString(string: note.replacingCharacters(in: move.edit.range, with: move.edit.replacement))
            let sorted = { (text: String) in bare(text).filter { !$0.isEmpty }.sorted() }
            XCTAssertEqual(sorted(after as String), sorted(text), "\(up ? "up" : "down") \(blocks) in \(text.debugDescription)")
            for (block, start) in zip(blocks, move.starts) {
                let words = bare(note.substring(with: block)).filter { !$0.isEmpty }
                XCTAssertEqual(Array(bare(after.substring(from: start)).filter { !$0.isEmpty }.prefix(words.count)), words, "\(up ? "up" : "down") \(blocks) in \(text.debugDescription)")
            }
            for edit in BlockOps.renumbered(around: move.starts, in: after).reversed() { after.replaceCharacters(in: edit.range, with: edit.number) }
            XCTAssertEqual(sorted(after as String), sorted(text), "renumbered, \(text.debugDescription)")
        }
        XCTAssertGreaterThan(moves, 500)
    }

    func testLastLineWithoutNewline() {
        let text = "- a\n- b"
        XCTAssertEqual(apply(BlockOps.move(at: 0, up: false, in: text as NSString), to: text), "- b\n- a")
    }

    // MARK: Indent, duplicate, copy, delete

    func testIndentCarriesChildrenAndKeepsBlankLinesBlank() {
        let text = "- a\n- b\n  c\n\n  d\n"
        let t = text as NSString
        let b = BlockModel.block(at: line(t, "- b"), in: t)
        let edit = BlockOps.indent(b, by: 1, unit: "  ", caret: b.location + 2, in: t)
        XCTAssertEqual(apply(edit, to: text), "- a\n  - b\n    c\n\n    d\n")
        XCTAssertEqual(edit.caret, b.location + 4)
    }

    func testOutdent() {
        let text = "- a\n  - b\n    c\n"
        let t = text as NSString
        let b = BlockModel.block(at: line(t, "  - b"), in: t)
        XCTAssertEqual(apply(BlockOps.indent(b, by: -1, unit: "  ", caret: b.location, in: t), to: text), "- a\n- b\n  c\n")
    }

    func testCanIndentNeedsAnItemAbove() {
        let t = "- a\n- b\nText\n" as NSString
        XCTAssertFalse(BlockModel.canIndent(line(t, "- a"), in: t))
        XCTAssertTrue(BlockModel.canIndent(line(t, "- b"), in: t))
        XCTAssertFalse(BlockModel.canIndent(line(t, "Text"), in: t))
    }

    func testDuplicateTableKeepsABlankLineBetween() {
        let t = "| A |\n|---|\n" as NSString
        let copy = BlockOps.duplicate(BlockModel.block(at: line(t, "| A"), in: t), in: t)
        XCTAssertEqual(copy.text, "\n| A |\n|---|\n")
    }

    func testCopyJoinsBlocksInOrder() {
        let t = "- a\n- b\n" as NSString
        XCTAssertEqual(BlockOps.markdown(of: [line(t, "- b"), line(t, "- a")], in: t), "- a\n- b")
    }

    func testRemovalOfLastBlockTakesItsNewline() {
        let t = "a\nb" as NSString
        XCTAssertEqual(BlockOps.removal(of: NSRange(location: 2, length: 1), in: t), NSRange(location: 1, length: 2))
    }

    // MARK: Table rows

    func testTableRowsReorderInsideTheTable() {
        let text = "| A |\n|---|\n| 1 |\n| 2 |\n"
        let t = text as NSString
        XCTAssertEqual(apply(BlockOps.moveRow(at: line(t, "| 2"), up: true, in: t), to: text), "| A |\n|---|\n| 2 |\n| 1 |\n")
        XCTAssertNil(BlockOps.moveRow(at: line(t, "| 1"), up: true, in: t), "a row never goes above the separator")
        XCTAssertNil(BlockOps.moveRow(at: line(t, "| A"), up: false, in: t), "the header stays")
        XCTAssertNil(BlockOps.moveRow(at: line(t, "| 2"), up: false, in: t))
    }

    // MARK: Copy link

    func testCopyLinkAddsAnIdOnce() {
        let t = "- a\n- b\n" as NSString
        let first = BlockOps.linkToLine(line(t, "- b"), note: "Plan", in: t)!
        XCTAssertEqual(first.append?.at, 7)
        XCTAssertTrue(first.append!.text.hasPrefix(" ^"))
        XCTAssertTrue(first.link.hasPrefix("[[Plan#^"))
        let with = "- a\n- b ^abcd12\n" as NSString
        let again = BlockOps.linkToLine(line(with, "- b"), note: "Plan", in: with)!
        XCTAssertNil(again.append)
        XCTAssertEqual(again.link, "[[Plan#^abcd12]]")
    }

    func testCopyLinkSkipsCodeAndTables() {
        let t = "```\nx\n```\n| A |\n|---|\n" as NSString
        XCTAssertNil(BlockOps.linkToLine(line(t, "x"), note: "N", in: t))
        XCTAssertNil(BlockOps.linkToLine(line(t, "| A"), note: "N", in: t))
    }

    // MARK: Zoom and Move to note

    func testZoomShowsSectionOrBlock() {
        let text = "## Plan\n- a\n  - b\n\n  more\n## Next\n" as NSString
        XCTAssertEqual(text.substring(with: BlockModel.zoomRange(in: text, at: 0)!), "## Plan\n- a\n  - b\n\n  more\n")
        XCTAssertEqual(text.substring(with: BlockModel.zoomRange(in: text, at: text.range(of: "- a").location)!), "- a\n  - b\n\n  more\n")
    }

    func testBranchIgnoresHashInCode() {
        let text = "## A\n```\n# not a heading\n```\ntail\n## B\n" as NSString
        XCTAssertEqual(text.substring(with: BlockModel.branch(at: line(text, "## A"), in: text)), "## A\n```\n# not a heading\n```\ntail\n")
    }

    /// A title under an item has a section of its own, never past the item's
    /// end, and ends none of those outside it.
    func testATitleUnderAnItemEndsWithIt() {
        let text = "## T\n- ## A\n  words\n\n  ### B\n\n  > quote\n\n  #### C\n\n  ### D\n\n    - E\n\n- F\n\n  # G\n\n## U\n" as NSString
        for (head, section) in [
            ("## T", "## T\n- ## A\n  words\n\n  ### B\n\n  > quote\n\n  #### C\n\n  ### D\n\n    - E\n\n- F\n\n  # G\n\n"),
            ("- ## A", "- ## A\n  words\n\n  ### B\n\n  > quote\n\n  #### C\n\n  ### D\n\n    - E\n"),
            ("  ### B", "  ### B\n\n  > quote\n\n  #### C\n\n"), ("  #### C", "  #### C\n\n"), ("  ### D", "  ### D\n\n    - E\n"), ("  # G", "  # G\n"),
        ] {
            XCTAssertEqual(text.substring(with: BlockModel.branch(at: line(text, head), in: text)), section)
        }
    }

    func testDateMakesATodoDueThatDay() {
        func dated(_ text: String) -> String {
            let ns = text as NSString
            let edit = BlockOps.dated(ns.lineRange(for: NSRange(location: 0, length: 0)), day: "2026-12-20", in: ns)
            return ns.replacingCharacters(in: edit.range, with: edit.replacement)
        }
        XCTAssertEqual(dated("- Call Anna\n"), "- [ ] Call Anna [[2026-12-20]]\n")
        XCTAssertEqual(dated("\t1. Call Anna\n"), "\t- [ ] Call Anna [[2026-12-20]]\n")
        XCTAssertEqual(dated("## Plan"), "- [ ] Plan [[2026-12-20]]")
        XCTAssertEqual(dated("- [x] Done [[2026-12-01]] later\n"), "- [x] Done [[2026-12-20]] later\n")
        XCTAssertEqual(dated("Plain line ^ab12cd\n"), "- [ ] Plain line [[2026-12-20]] ^ab12cd\n")
    }

    /// Random notes, carets and stale fences (a styler between full passes
    /// holds shifted ones): every block range stays inside the text and no
    /// walk stalls. Found the iPhone fuzz crash of 2026-12-19.
    func testRandomNotesAndStaleFencesKeepRangesInBounds() {
        let pieces = ["## Meetings\n", "- 10:00 Analisi\n", "\n", "# Plan\n", "Intro **b**\n", "- one\n", "  - nested\n",
                      "    - deeper\n", "- [ ] task\n", "1. first\n", "2. second\n", "> quote\n", "```\n", "let x = 1\n",
                      "| a | b |\n", "|---|---|\n", "| 1 | 2 |\n", "---\n", "\t- tab item\n", "Plain ^ab12cd\n", "no newline"]
        var state: UInt64 = 0x9E3779B97F4A7C15
        func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(max(n, 1)))
        }
        func inside(_ r: NSRange, _ t: NSString, _ what: String) {
            XCTAssert(r.location >= 0 && r.length >= 0 && NSMaxRange(r) <= t.length, "\(what) \(r) in \(t.debugDescription)")
        }
        for _ in 0..<3000 {
            let t = (0..<next(9)).map { _ in pieces[next(pieces.count)] }.joined() as NSString
            guard t.length > 0 else { continue }
            let caret = next(t.length)
            let line = t.lineRange(for: NSRange(location: caret, length: 0))
            var fences = BlockModel.fences(in: t)
            if next(2) == 0 {
                let at = t.lineRange(for: NSRange(location: next(t.length), length: 0)).location
                fences = [NSRange(location: at, length: 1 + next(t.length - at))]
            }
            let block = BlockModel.block(at: line, in: t, fences: fences)
            inside(block, t, "block")
            inside(BlockModel.branch(at: line, in: t, fences: fences), t, "branch")
            for up in [true, false] {
                if let sibling = BlockModel.sibling(of: line, up: up, in: t, fences: fences) { inside(sibling, t, "sibling") }
                if let move = BlockOps.move(at: caret, up: up, in: t, fences: fences) { inside(move.range, t, "move") }
            }
            for step in [1, -1] { inside(BlockOps.indent(block, by: step, unit: "\t", caret: caret, in: t).range, t, "indent") }
            inside(BlockOps.removal(of: block, in: t), t, "removal")
            _ = BlockOps.linkToLine(line, note: "N", in: t, fences: fences)
        }
    }
}
