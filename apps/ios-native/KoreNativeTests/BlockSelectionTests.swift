import XCTest
import UIKit
@testable import Kore_Native

/// Block selection on a real hosted editor (as EditorUIRowsBTests drives
/// it): the cards and the count agree, a tap toggles a block,
/// and a hold-and-drag carries every selected block at once.
@MainActor
final class BlockSelectionTests: XCTestCase {
    /// The starter note Mario's TestFlight screenshot shows (Vault.starterNotes).
    static let welcome = "# Welcome to Kore Native\n\nThis is a **prototype**: the same vault of plain Markdown files, drawn with native iPhone views.\n\n- [ ] Open a note, type, and go back\n- [x] Every change is saved to the vault on disk\n- Links like [[Ideas]] keep working in Obsidian and in Kore on the Mac\n\n> Speed first: the list, the editor and the save are all native."

    // MARK: Helpers

    private func opened(_ content: String) -> EditorHarness {
        let h = EditorHarness("x", page: true)
        try? content.write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        h.reopen()
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.05)
        return h
    }

    private func at(_ h: EditorHarness, _ needle: String) -> Int { (h.text as NSString).range(of: needle).location }

    private func caret(_ h: EditorHarness, _ offset: Int) -> CGRect {
        guard let p = h.view.position(from: h.view.beginningOfDocument, offset: offset) else { return .null }
        return h.view.caretRect(for: p)
    }

    /// The selected-block cards on the page, top to bottom.
    private func cards(_ h: EditorHarness) -> [UIView] {
        h.view.subviews.filter { $0.accessibilityIdentifier == "selected-block" && $0.alpha > 0.5 }.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// What VoiceOver finds over the blocks, top to bottom.
    private func marks(_ h: EditorHarness) -> [UIView] {
        h.view.subviews.filter { $0.accessibilityIdentifier == "block-mark" }.sorted { $0.frame.minY < $1.frame.minY }
    }

    private func mark(_ h: EditorHarness, _ words: String) -> UIView? { marks(h).first { $0.accessibilityLabel?.contains(words) == true } }

    private final class FakeTap: UITapGestureRecognizer {
        var at: CGPoint = .zero
        override func location(in view: UIView?) -> CGPoint { at }
    }

    private func tap(_ h: EditorHarness, at p: CGPoint) {
        let t = FakeTap()
        t.at = p
        h.coordinator.tapped(t)
        EditorHarness.spin(0.05)
    }

    /// Turn into on every selected block: the note, and what the sheet lights after it.
    func testTurnIntoTheKindsOfTheMac() {
        func turned(_ content: String, _ needles: [String], _ kinds: BlockKind..., lit: BlockKind? = nil) -> String {
            let h = opened(content)
            defer { h.tearDown() }
            for needle in needles { h.coordinator.blockSelector?.select(at(h, needle)) }
            for kind in kinds {
                h.coordinator.blockSelector?.setKind(kind)
                XCTAssertEqual(BlockSelectionModel.shared.state.kind, lit ?? kind, "\(kind) in \(h.text)")
            }
            EditorHarness.spin(0)
            return h.text
        }
        let list = "First\nSecond\n\nlast"
        XCTAssertEqual(turned(list, ["First", "Second"], .numbered), "1. First\n2. Second\n\nlast")
        XCTAssertEqual(turned(list, ["First", "Second"], .numbered, .bullet), "- First\n- Second\n\nlast")
        XCTAssertEqual(turned(list, ["First"], .heading(1), .heading(3)), "### First\nSecond\n\nlast")
        XCTAssertEqual(turned(list, ["First", "Second"], .code), "```\nFirst\nSecond\n```\n\nlast")
        XCTAssertEqual(turned(list, ["First", "Second"], .code, .text), list)
        // The numbers written in the words become items, and are picked with the block they were in.
        XCTAssertEqual(turned("- t\n  - **1. One**\n\n    text\n\n    **2. Two**\n\nlast", ["1. One"], .numbered), "- t\n  1. **One**\n\n     text\n\n  2. **Two**\n\nlast")
        // Opened, the last code is a block like any other: its fence is gone from the page too,
        // and the sheet lights what its lines are.
        let codes = "```\nA\n```\n```\n1. b\n1. c\n```\n\nlast"
        XCTAssertEqual(turned(codes, ["1. b"], .text, lit: .numbered), "```\nA\n```\n1. b\n1. c\n\nlast", "its lines as they are")
        let diagram = "```Mermaid\ngraph TD\n```\n\nlast"
        let h = opened(diagram)
        defer { h.tearDown() }
        h.coordinator.blockSelector?.select(at(h, "graph"))
        XCTAssertNil(BlockSelectionModel.shared.state.kind, "a diagram is a card, not code")
        h.coordinator.blockSelector?.setKind(.text)
        XCTAssertEqual(h.text, diagram)
    }

    /// A hold on `from`, a slide to below `to`, a let go (BlockDrag's own steps).
    /// `change` comes in while the block is held, `late` once it is let go.
    private func drag(_ h: EditorHarness, from: String, to: String, change: () -> Void = {}, late: () -> Void = {}) -> Bool {
        guard let blocks = h.coordinator.blockDrag else { return false }
        let a = CGPoint(x: 8, y: caret(h, at(h, from)).midY)
        let b = CGPoint(x: 8, y: caret(h, at(h, to) + 1).maxY + 12)
        guard blocks.begin(at: a) else { return false }
        for i in 1...8 {
            blocks.track(.changed, at: CGPoint(x: 8, y: a.y + (b.y - a.y) * CGFloat(i) / 8))
            EditorHarness.spin(0.02)
        }
        change()
        blocks.track(.ended, at: b)
        late()
        EditorHarness.spin(0.9)
        return true
    }

    // MARK: Count and cards

    func testTwoSelectedBlocksShowTwoCardsAndTheCountSaysTwo() {
        let h = opened(Self.welcome)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- [x] Every"))
        selector.select(at(h, "- Links"))
        EditorHarness.spin(0.3)
        XCTAssertEqual(selector.starts, [at(h, "- [x] Every"), at(h, "- Links")], "two blocks, top to bottom")
        XCTAssertEqual(BlockSelectionModel.shared.state.count, 2, "the bar counts two")
        let shown = cards(h)
        XCTAssertEqual(shown.count, 2, "one card per selected block, no more, got \(shown.map(\.frame))")
        guard shown.count == 2 else { return }
        let task = caret(h, at(h, "Every change")), links = caret(h, at(h, "Links like")), last = caret(h, at(h, "the Mac"))
        XCTAssertTrue(shown[0].frame.minY <= task.minY && shown[0].frame.maxY >= task.maxY, "the task's card covers its line: \(shown[0].frame) vs \(task)")
        XCTAssertTrue(shown[1].frame.minY <= links.minY && shown[1].frame.maxY >= last.maxY, "the bullet's card covers both its rows: \(shown[1].frame) vs \(links) ... \(last)")
        XCTAssertLessThanOrEqual(shown[0].frame.maxY, shown[1].frame.minY + 0.5, "the cards do not overlap: no double layer")
        XCTAssertEqual(shown[0].frame.minX, shown[1].frame.minX, accuracy: 0.5, "both cards share the text's inset")
        XCTAssertEqual(shown[0].frame.width, shown[1].frame.width, accuracy: 0.5, "both cards share the text's inset")
        XCTAssertEqual(shown[0].layer.cornerRadius, Tokens.radiusXl, "one rounded fill from the radius token")
    }

    /// Every item of a long note, selected: they stay so down to its end, with
    /// cards and rings only near the screen.
    func testManySelectedBlocksKeepTheirCardsAllTheWayDown() {
        let h = opened("# Title\n\n" + (1...400).map { "- item \($0) with a few words" }.joined(separator: "\n"))
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        _ = h.view.becomeFirstResponder()
        h.view.contentOffset.y = h.view.contentSize.height / 2
        EditorHarness.spin(0.3)
        guard let read = h.view.place()?.offset else { return XCTFail("nothing on screen") }
        let stood = selector.top(of: read, in: h.view)
        selector.select(read)
        selector.selectEveryBlock()
        EditorHarness.spin(1)
        XCTAssertEqual(selector.top(of: read, in: h.view), stood, accuracy: 1, "what was being read stays where it was")
        XCTAssertEqual(BlockSelectionModel.shared.state.count, 400, "every item, not the title")
        XCTAssertFalse(h.view.isFirstResponder, "the keyboard goes")
        for step in 0...6 {
            let bottom = h.view.contentSize.height + h.view.adjustedContentInset.bottom - h.view.bounds.height
            h.view.contentOffset.y = bottom * CGFloat(step) / 6
            EditorHarness.spin(0.1)
            XCTAssertEqual(selector.starts.count, 400, "still every item at step \(step)")
            let shown = cards(h), screen = h.view.bounds
            XCTAssertLessThan(shown.count, 200, "step \(step): cards only near the screen")
            for ring in marks(h) where screen.contains(ring.frame) && ring.accessibilityLabel?.contains("item") == true {
                let on = shown.filter { $0.frame.insetBy(dx: 0, dy: -2).contains(CGPoint(x: $0.frame.midX, y: ring.frame.midY)) }
                XCTAssertEqual(on.count, 1, "step \(step): one card under \(ring.accessibilityLabel ?? "")")
                XCTAssertTrue(ring.accessibilityTraits.contains(.selected), "step \(step): its ring is filled")
            }
        }
        selector.clear()
        EditorHarness.spin(0.4)
        XCTAssertTrue(cards(h).isEmpty, "no card is left behind")
    }

    /// The screen around the editor updates while blocks are selected (the
    /// keyboard leaves Daily's pages): the note does not take typing back.
    func testTheNoteTakesNoTypingWhileBlocksAreSelected() {
        let h = opened("First\n\nSecond")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "Second"))
        h.show(backlinks: [])
        selector.editable = true
        EditorHarness.spin(0.1)
        XCTAssertFalse(h.view.isEditable, "no caret while selecting")
        selector.clear()
        XCTAssertTrue(h.view.isEditable, "typing is back after")
        selector.editable = false
        selector.select(at(h, "First"))
        selector.clear()
        XCTAssertFalse(h.view.isEditable, "a note only read stays so after a selection")
    }

    /// Another writer adds a line above and rewrites one while blocks are
    /// selected: the others stay selected where they are now.
    func testBlocksStaySelectedWhenAnotherWriterChangesTheNote() {
        let h = opened("- one\n- two\n- three\n- four")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- two"))
        selector.select(at(h, "- four"))
        h.diskChange("- zero\n- one\n- two\n- three\n- four")
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.text, "- zero\n- one\n- two\n- three\n- four")
        XCTAssertEqual(selector.starts, [at(h, "- two"), at(h, "- four")])
        h.diskChange("- zero\n- one\n- two\n- three\n- five")
        EditorHarness.spin(0.3)
        XCTAssertEqual(selector.starts, [at(h, "- two")], "the one rewritten leaves")
        selector.clear()
    }

    /// Lines folded away go with everything selected, with no card of their own.
    func testFoldedLinesHaveNoCard() {
        let h = opened("## Closed\n\nHidden one\n\nHidden two\n\n## Open\n\nShown")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        guard let mark = h.view.textStorage.attribute(.koreFold, at: at(h, "## Closed"), effectiveRange: nil) as? FoldMark else { return XCTFail("no fold") }
        h.coordinator.toggleFold(mark.key, in: h.view)
        EditorHarness.spin(0.6)
        selector.selectEveryBlock()
        EditorHarness.spin(0.5)
        XCTAssertEqual(selector.starts.count, 5, "the closed section comes along")
        XCTAssertEqual(cards(h).count, 3, "a card on each row that shows")
        selector.clear()
    }

    func testAStartInsideASelectedBlockIsThatBlockAndCountsOnce() {
        let h = opened("- a\n  - child\n- b")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "  - child"))
        selector.select(at(h, "- a"))
        EditorHarness.spin(0.3)
        XCTAssertEqual(selector.starts, [0], "the parent carries its child: one block, got \(selector.starts)")
        XCTAssertEqual(BlockSelectionModel.shared.state.count, 1, "the count matches the cards")
        XCTAssertEqual(cards(h).count, 1, "one card, never a card drawn over another")
    }

    func testTheTitleKeepsItsSyntaxHiddenWhileSelecting() {
        let h = opened(Self.welcome)
        defer { h.tearDown() }
        // Typing in the title, then selecting a block: the view keeps its
        // selection in the title. An edit while selecting (here Turn into,
        // as a swipe right's tick) restyled the line of that stale selection
        // as the caret's, so the title showed its `#` (TestFlight 0.3.21).
        _ = h.view.becomeFirstResponder()
        h.caret(at(h, "Welcome") + 3)
        EditorHarness.spin(0.05)
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- Links"))
        EditorHarness.spin(0.3)
        selector.setKind(.task)
        EditorHarness.spin(0.1)
        XCTAssertTrue(h.text.contains("- [ ] Links like"), "setup: the edit ran")
        let hash = (h.view.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize ?? 99
        XCTAssertLessThanOrEqual(hash, 1, "the H1's # takes no room while blocks are selected (no caret on its line)")
    }

    func testMoveToNoteCarriesEverySelectedBlockInOrder() {
        let h = opened(Self.welcome)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- [x] Every"))
        selector.select(at(h, "- Links"))
        try? "# Other\n".write(to: h.root.appendingPathComponent("notes/Other.md"), atomically: true, encoding: .utf8)
        selector.moveToNote(NoteSummary(path: "notes/Other.md", title: "Other", preview: "", modified: .now, folder: "notes"))
        EditorHarness.spin(0.2)
        let other = (try? String(contentsOf: h.root.appendingPathComponent("notes/Other.md"), encoding: .utf8)) ?? ""
        XCTAssertTrue(other.contains("- [x] Every change") && other.contains("- Links like"), "both blocks moved, got \(other.debugDescription)")
        XCTAssertLessThan((other as NSString).range(of: "Every").location, (other as NSString).range(of: "Links").location, "in their order")
        XCTAssertFalse(h.text.contains("Every change") || h.text.contains("Links like"), "and left this note")
    }

    /// The list the blocks leave counts on, from the number it started with, and one Undo puts it all back.
    func testTheListLeftCountsAgain() throws {
        for (list, picked, left) in [("1. a\n2. b\n3. c\n", ["2. b"], "1. a\n2. c\n"), ("3. a\n4. b\n5. c\n", ["3. a"], "3. b\n4. c\n"),
                                     ("1. a\n2. b\n\nWords\n\n1. c\n2. d\n3. e\n", ["1. a", "2. d"], "1. b\n\nWords\n\n1. c\n2. e\n")] {
            for isMoved in [false, true] {
                let h = opened(list)
                defer { h.tearDown() }
                let selector = try XCTUnwrap(h.coordinator.blockSelector)
                for words in picked { selector.select(at(h, words)) }
                if isMoved {
                    try "# Other\n".write(to: h.root.appendingPathComponent("notes/Other.md"), atomically: true, encoding: .utf8)
                    selector.moveToNote(NoteSummary(path: "notes/Other.md", title: "Other", preview: "", modified: .now, folder: "notes"))
                } else {
                    selector.remove()
                }
                XCTAssertEqual(h.text, left, "moved: \(isMoved)")
                EditorHarness.spin(0.05)
                h.view.undoManager?.undo()
                XCTAssertEqual(h.text, list, "one Undo, moved: \(isMoved)")
            }
        }
    }

    // MARK: Indent

    /// Several blocks go in and out together: words among them stay and an item
    /// carries what is under it once. Items a step in puts under selected words
    /// are in the words' block, and are blocks again once they come out.
    func testIndentMovesEverySelectedItemTogether() {
        let content = "Words\n\n- one\n  - under\n\nMore words\n\n1. two\n2. three\n3. four\n\nlast"
        let h = opened(content)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        for block in ["Words", "- one", "More", "2. three", "3. four"] { selector.select(at(h, block)) }
        XCTAssertTrue(BlockSelectionModel.shared.state.canIndent, "there are items among them")
        selector.indent(1)
        let moved = "Words\n\n  - one\n    - under\n\nMore words\n\n1. two\n  1. three\n  2. four\n\nlast"
        XCTAssertEqual(h.text, moved)
        XCTAssertEqual(selector.starts, ["Words", "More", "  1. three", "  2. four"].map { at(h, $0) }, "the first item is the words' now")
        selector.indent(1)
        XCTAssertEqual(h.text, "Words\n\n    - one\n      - under\n\nMore words\n\n1. two\n    1. three\n    2. four\n\nlast", "and still moves with the rest")
        XCTAssertTrue(BlockSelectionModel.shared.state.canOutdent)
        selector.indent(-1)
        XCTAssertEqual(h.text, moved)
        selector.indent(-1)
        XCTAssertEqual(h.text, content)
        XCTAssertEqual(selector.starts, ["Words", "- one", "More", "2. three", "3. four"].map { at(h, $0) })
        XCTAssertTrue(BlockSelectionModel.shared.state.canOutdent, "the item under the first can still come out")
    }

    /// A title that comes out takes along the blocks after it in the item, and
    /// all of them stay picked: Indent puts everything back.
    func testWhatComesOutOfAnItemStaysPicked() {
        let inside = "- item\n\n  ## One\n\n  words\n\n  ## Two\n\nafter\n\nlast"
        let h = opened(inside)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "## One"))
        selector.indent(-1)
        XCTAssertEqual(h.text, "- item\n\n## One\n\nwords\n\n## Two\n\nafter\n\nlast")
        XCTAssertEqual(selector.starts, ["## One", "words", "## Two"].map { at(h, $0) })
        selector.indent(1)
        XCTAssertEqual(h.text, inside)
    }

    /// Turn into: Heading on a bullet that holds something keeps the bullet.
    func testABulletThatHoldsSomethingTurnsIntoATitle() {
        let h = opened("- plan\n  - under\n- alone\n\nlast")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- plan"))
        selector.setKind(.heading(2))
        XCTAssertEqual(h.text, "- ## plan\n  - under\n- alone\n\nlast")
        XCTAssertEqual(BlockSelectionModel.shared.state.kind, .heading(2))
        selector.setKind(.bullet)
        XCTAssertEqual(h.text, "- plan\n  - under\n- alone\n\nlast")
    }

    // MARK: Toggling

    func testATapTogglesABlockAndNeverEdits() {
        let h = opened(Self.welcome)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- Links"))
        EditorHarness.spin(0.3)
        let task = CGPoint(x: h.view.bounds.midX, y: caret(h, at(h, "Every change") + 2).midY)
        tap(h, at: task)
        XCTAssertEqual(selector.starts, [at(h, "- [x] Every"), at(h, "- Links")], "a tap on a block adds it")
        XCTAssertEqual(h.text, Self.welcome, "a tap while selecting never edits")
        XCTAssertFalse(h.view.isFirstResponder, "nor opens the keyboard")
        tap(h, at: task)
        XCTAssertEqual(selector.starts, [at(h, "- Links")], "a second tap drops it")
        tap(h, at: CGPoint(x: h.view.bounds.midX, y: caret(h, at(h, "Speed first")).maxY + 200))
        XCTAssertFalse(selector.active, "a tap on empty page ends the selection")
    }

    func testVoiceOverReadsAndTogglesEveryBlock() {
        let h = opened(Self.welcome)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        XCTAssertTrue(marks(h).isEmpty, "nothing over the text until a selection starts")
        selector.select(at(h, "- Links"))
        EditorHarness.spin(0.3)
        // Title, paragraph, two tasks, the bullet, the quote.
        XCTAssertEqual(marks(h).count, 6, "every block is one element: \(marks(h).map { "\($0.frame) \($0.accessibilityLabel ?? "")" })")
        guard let links = mark(h, "Links like"), let task = mark(h, "Every change") else { return XCTFail("no marks") }
        XCTAssertFalse(links.accessibilityLabel?.contains("[[") ?? true, "its words, without the Markdown")
        XCTAssertTrue(links.accessibilityTraits.contains(.selected))
        XCTAssertEqual(links.accessibilityCustomActions?.map(\.name), ["Deselect"])
        XCTAssertFalse(task.accessibilityTraits.contains(.selected))
        XCTAssertEqual(task.accessibilityCustomActions?.map(\.name), ["Select"])
        XCTAssertTrue(task.accessibilityActivate(), "a double tap selects it")
        XCTAssertEqual(selector.starts, [at(h, "- [x] Every"), at(h, "- Links")])
        XCTAssertTrue(task.accessibilityTraits.contains(.selected))
        let deselect = links.accessibilityCustomActions?.first
        XCTAssertEqual(deselect.flatMap { $0.actionHandler?($0) }, true)
        XCTAssertEqual(selector.starts, [at(h, "- [x] Every")], "Deselect drops it")
        selector.clear()
        XCTAssertTrue(marks(h).isEmpty, "they leave with the selection")
    }

    // MARK: Tables and code blocks

    private static let pieces = "above\n| A | B |\n| --- | --- |\n| one | two |\nmiddle\n```swift\nlet a = 1\n\nlet b = 2\n```\nbelow"

    /// As Tauri: a tap on any row or line takes the whole table or code block.
    func testATableAndACodeBlockAreOneBlockEach() {
        let h = opened(Self.pieces)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        let table = at(h, "| A"), code = at(h, "```swift")
        selector.select(at(h, "two"))
        EditorHarness.spin(0.3)
        XCTAssertEqual(selector.starts, [table], "a row selects its table")
        tap(h, at: CGPoint(x: h.view.bounds.midX, y: caret(h, at(h, "let b") + 2).midY))
        XCTAssertEqual(selector.starts, [table, code], "a line selects its code block")
        EditorHarness.spin(0.3)
        let shown = cards(h)
        XCTAssertEqual(shown.count, 2)
        guard shown.count == 2 else { return }
        XCTAssertTrue(shown[0].frame.minY <= caret(h, at(h, "A |")).minY && shown[0].frame.maxY >= caret(h, at(h, "two")).maxY, "one card over every row")
        XCTAssertLessThan(shown[0].frame.minY, caret(h, at(h, "A |")).minY - Tokens.space2, "and over the border above them")
        XCTAssertGreaterThan(shown[0].frame.maxY, caret(h, at(h, "two")).maxY + Tokens.space2, "and below them")
        XCTAssertTrue(shown[1].frame.minY <= caret(h, at(h, "let a")).minY && shown[1].frame.maxY >= caret(h, at(h, "let b")).maxY, "one card over every line")
        XCTAssertEqual(marks(h).map(\.accessibilityLabel), ["above", "Table: A, B, one, two", "middle", "Code: let a = 1\n\nlet b = 2", "below"])
        tap(h, at: CGPoint(x: h.view.bounds.midX, y: caret(h, at(h, "A |")).midY))
        XCTAssertEqual(selector.starts, [code], "a tap on another row lets the table go")
        selector.zoom()
        XCTAssertEqual(h.coordinator.styler.zoom, NSRange(location: code, length: at(h, "below") - code), "Zoom opens all of it")
        h.coordinator.zoomOut()
        selector.select(code)
        selector.remove()
        XCTAssertEqual(h.text, "above\n| A | B |\n| --- | --- |\n| one | two |\nmiddle\nbelow", "Delete takes the whole code block")
    }

    func testMovingPastOrWithATableOrACodeBlockNeverSplitsIt() {
        let table = "| A | B |\n| --- | --- |\n| one | two |\n", code = "```swift\nlet a = 1\n\nlet b = 2\n```\n"
        let h = opened(Self.pieces)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "middle"))
        selector.move(up: true)
        XCTAssertEqual(h.text, "above\nmiddle\n" + table + code + "below", "up past a table")
        selector.clear()
        selector.select(at(h, "let b"))
        selector.move(up: true)
        XCTAssertEqual(h.text, "above\nmiddle\n" + code + table + "\nbelow", "a code block past a table: words right under one would be a row of it")
        XCTAssertEqual(selector.starts, [at(h, "```swift")], "still selected, whole")
        selector.move(up: true)
        XCTAssertEqual(h.text, "above\n" + code + "middle\n" + table + "\nbelow")
        selector.clear()
        XCTAssertTrue(drag(h, from: "one", to: "below"), "a held row lifts the table")
        XCTAssertEqual(h.text, "above\n" + code + "middle\n\nbelow\n" + table.dropLast(), "and drops it whole")
    }

    private func forgetNotice() {
        if let notice = IntentInbox.shared.notice { IntentInbox.shared.forget(notice.id) }
    }

    func testCommandsThatWouldBreakATableOrACodeBlockLeaveItAlone() {
        let h = opened(Self.pieces)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "one"))
        selector.select(at(h, "middle"))
        selector.select(at(h, "let a"))
        selector.setKind(.bullet)
        XCTAssertEqual(h.text, Self.pieces.replacingOccurrences(of: "middle", with: "- middle"), "only the paragraph turns into a bullet")
        XCTAssertEqual(IntentInbox.shared.notice?.text, "Tables and code blocks stay as they are.")
        selector.clear()
        let before = h.text
        for block in ["one", "let a"] {
            forgetNotice()
            selector.quickAction(at: at(h, block))
            XCTAssertEqual(h.text, before, "a swipe right leaves it alone")
            XCTAssertEqual(IntentInbox.shared.notice?.text, "Tables and code blocks stay as they are.")
        }
        forgetNotice()
        selector.select(at(h, "one"))
        selector.duplicate()
        XCTAssertTrue(h.text.contains("| one | two |\n\n| A | B |"), "the copy is a table of its own")
    }

    // MARK: Alignment

    /// The note of Mario's 0.3.28 screenshot: an empty bullet, then the
    /// note's last line, a heading, with a newline after it.
    static let daily = "- \n\n## Audio mem\n"

    /// Cards hang off the text column (its edge less one token inset) and
    /// reach the page's right edge less the same inset, the rings inside;
    /// they hug the lines that show and centre on them. The text gives the
    /// rings their room only while selecting (Mario 2026-12-21), and the page
    /// is exactly as it was once the selection ends.
    func testCardsFollowTheTextColumnAndThePageComesBackWhole() {
        for (name, text) in [("daily", Self.daily), ("welcome", Self.welcome)] {
            let h = opened(text)
            defer { h.tearDown() }
            guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
            let left = h.view.textContainerInset.left + h.view.textContainer.lineFragmentPadding
            let inset = h.view.textContainerInset.right
            let needles = name == "daily" ? ["- ", "## Audio"] : ["- [x] Every", "- Links"]
            let probe = name == "daily" ? "Audio mem" : "This is a"
            // Cards and embeds above the probe lay out after the open; measure
            // the settled page, not the first pass.
            EditorHarness.spin(0.6)
            let before = h.view.convert(caret(h, at(h, probe)), to: h.window)
            let held = h.view.convert(caret(h, at(h, needles[0])), to: h.window)
            for needle in needles { selector.select(at(h, needle)) }
            EditorHarness.spin(0.6)
            XCTAssertEqual(h.view.textContainerInset.right, inset + BlockSelector.ringGutter, accuracy: 0.5, "\(name): the text makes room for the rings")
            if name == "daily" {
                XCTAssertEqual(h.view.convert(caret(h, at(h, needles[0])), to: h.window).minY, held.minY, accuracy: 1, "\(name): the first selected block stays under the finger")
            }
            let shown = cards(h)
            XCTAssertEqual(shown.count, needles.count)
            for card in shown {
                let frame = h.view.convert(card.frame, to: h.window)
                XCTAssertEqual(frame.minX, left - Tokens.space2, accuracy: 0.5, "\(name): the left edge, one inset off the text")
                XCTAssertEqual(frame.maxX, h.view.bounds.width - Tokens.space2, accuracy: 0.5, "\(name): the right edge, one inset off the page")
            }
            for mark in marks(h) {
                let ring = mark.frame.minX + ((mark as? BlockMark)?.ringCenter.x ?? 0)
                XCTAssertEqual(ring, h.view.bounds.width - BlockSelector.ringInset, accuracy: 0.5, "\(name): every ring on one line")
                let textRight = h.view.bounds.width - h.view.textContainerInset.right - h.view.textContainer.lineFragmentPadding
                XCTAssertGreaterThanOrEqual(ring - BlockSelector.ringSize / 2, textRight, "\(name): no ring over the text")
            }
            if name == "daily", let last = shown.last {
                let line = caret(h, at(h, "Audio mem") + 2)
                XCTAssertLessThan(last.frame.height, line.height + 2 * Tokens.space3, "one line, a one-line card: no empty line after it")
                XCTAssertEqual(last.frame.midY, line.midY, accuracy: 2, "centred on its line")
                XCTAssertEqual(marks(h).map(\.accessibilityLabel), ["Empty block", "Audio mem"])
            }
            selector.clear()
            EditorHarness.spin(0.6)
            XCTAssertEqual(h.view.textContainerInset.right, inset, accuracy: 0.5, "\(name): the text gets its width back")
            XCTAssertEqual(h.view.convert(caret(h, at(h, probe)), to: h.window), before, "\(name): the page is as it was")
        }
    }

    /// The lines above rewrap as a selection starts and ends: the selected
    /// block is back in its place at once, for whatever measures the page next.
    func testTheBlockHoldsItsPlaceTheMomentTheLinesRewrap() {
        let wrapping = Array(repeating: "Some words that fill the line and run on to the next one, so a narrower column wraps them anew every time.", count: 12)
        let h = opened((wrapping + ["Held block"] + wrapping).joined(separator: "\n\n"))
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        EditorHarness.spin(0.6)
        h.view.contentOffset.y = caret(h, at(h, "Held")).minY - 300
        EditorHarness.spin(0.1)
        let place = { h.view.convert(self.caret(h, self.at(h, "Held")), to: h.window).minY }
        let before = place()
        selector.select(at(h, "Held"))
        XCTAssertEqual(place(), before, accuracy: 1, "as the text narrows")
        EditorHarness.spin(1)
        let selected = place()
        selector.clear()
        XCTAssertEqual(place(), selected, accuracy: 1, "as the text widens")
    }

    /// A callout on its own card: the selection's corners run beside the
    /// callout's, its radius plus the inset between them.
    /// Nothing of the callout spills out of it.
    func testACalloutsCardSitsConcentricInItsSelection() {
        for after in ["\n\nAfter", ""] {
            let h = opened("Intro\n\n> [!note] Heads up\n> The body" + after)
            defer { h.tearDown() }
            guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
            selector.select(at(h, "> [!note]"))
            EditorHarness.spin(0.3)
            XCTAssertEqual(cards(h).first?.layer.cornerRadius ?? 0, Tokens.radiusMd + Tokens.space2, accuracy: 0.01, "concentric with the callout's own corners")
            let head = caret(h, at(h, "Heads up")), body = caret(h, at(h, "The body")), frame = cards(h).first?.frame ?? .zero
            XCTAssertLessThanOrEqual(frame.minY, head.minY - MarkdownStyler.blockMargin, "over the tint's top edge")
            XCTAssertGreaterThanOrEqual(frame.maxY, body.maxY + MarkdownStyler.blockMargin, "and under its bottom edge")
        }
    }

    /// Turn into: Callout goes around the block, which stays selected as one
    /// card; Text opens it back.
    func testTurnIntoCalloutAndBack() {
        let h = opened("Intro\n\n- Plan\n  - one\n\nAfter")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- Plan"))
        selector.setKind(.callout)
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.text, "Intro\n\n> [!NOTE]\n> Plan\n> - one\n\nAfter")
        XCTAssertEqual(cards(h).count, 1, "the callout is one block")
        XCTAssertEqual(BlockSelectionModel.shared.state.kind, .callout)
        XCTAssertNotNil(mark(h, "Callout: Plan"), "VoiceOver reads its words")
        XCTAssertEqual((h.view.textStorage.attribute(.koreMarker, at: at(h, "> - one"), effectiveRange: nil) as? ListMarker)?.kind, .bullet, "its list keeps its bullets")
        selector.setKind(.text)
        XCTAssertEqual(h.text, "Intro\n\nPlan\n- one\n\nAfter")
        XCTAssertEqual(BlockSelectionModel.shared.state.count, 2, "what it opened into stays selected")
        selector.setKind(.callout)
        XCTAssertEqual(h.text, "Intro\n\n> [!NOTE]\n> Plan\n> - one\n\nAfter")
    }

    /// Neighbours go in one callout, and the selection is that callout.
    func testSelectedNeighboursShareACallout() {
        let h = opened("- one\n- two\n\nAfter")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- one"))
        selector.select(at(h, "- two"))
        selector.setKind(.callout)
        XCTAssertEqual(h.text, "> [!NOTE]\n> - one\n> - two\n\nAfter")
        XCTAssertEqual(BlockSelectionModel.shared.state.count, 1)
    }

    /// A ring fills when its block is selected and empties when it leaves.
    func testTheRingFillsWithItsBlock() {
        let h = opened(Self.welcome)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "- Links"))
        EditorHarness.spin(0.3)
        let on = marks(h).compactMap { $0 as? BlockMark }.filter(\.on)
        XCTAssertEqual(on.count, 1, "one ring filled")
        XCTAssertTrue(on.first?.accessibilityLabel?.contains("Links like") == true, "the selected block's")
        XCTAssertGreaterThan(marks(h).count, 3, "every block shows its ring")
        selector.select(at(h, "This is a"))
        EditorHarness.spin(0.3)
        XCTAssertEqual(marks(h).compactMap { $0 as? BlockMark }.filter(\.on).count, 2, "a second block fills its ring")
    }

    // MARK: Multi-block drag

    func testDraggingThreeSelectedBlocksMovesThemTogetherAndOneUndoPutsThemBack() {
        let original = "a\nb\nc\nd\ne\nf"
        let h = opened(original)
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "b"))
        selector.select(at(h, "c"))
        selector.select(at(h, "e"))
        EditorHarness.spin(0.3)
        XCTAssertTrue(drag(h, from: "b", to: "f"), "the held block lifts")
        XCTAssertEqual(h.text, "a\nd\nf\nb\nc\ne", "all three landed together below f, in their order, got \(h.text.debugDescription)")
        XCTAssertEqual(selector.starts, [at(h, "b"), at(h, "c"), at(h, "e")], "they stay selected where they landed")
        XCTAssertEqual(cards(h).count, 3, "three cards")
        h.undo()
        XCTAssertEqual(h.text, original, "one Undo restores the original text, got \(h.text.debugDescription)")
    }

    /// A block goes past a quote whole; a line of the quote still leaves it.
    func testNothingLandsInsideAQuote() {
        let h = opened("Para\n\n> a\n> b\n\nEnd")
        defer { h.tearDown() }
        XCTAssertTrue(drag(h, from: "Para", to: "> a"), "the held block lifts")
        XCTAssertFalse(h.text.contains("> a\n\nPara"), "the quote stays whole, got \(h.text.debugDescription)")
        XCTAssertTrue(h.text.contains("> a\n> b"), "the quote stays whole, got \(h.text.debugDescription)")
    }

    func testHoldingAnUnselectedBlockWhileSelectingCarriesItWithTheOthers() {
        let h = opened("a\nb\nc\nd")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "a"))
        EditorHarness.spin(0.3)
        XCTAssertTrue(drag(h, from: "c", to: "d"), "the held block lifts")
        XCTAssertEqual(h.text, "b\nd\na\nc", "the held block joins the selection and both move, got \(h.text.debugDescription)")
    }

    /// Sync or an agent writes the note while a finger holds a block: the block
    /// goes back and the note stays as it came in, longer or shorter.
    func testABlockHeldWhileTheNoteChangesMovesNothing() {
        for (text, last) in [("first\n\na\nb\nc\nd", "d"), ("a\nb", "b")] {
            for late in [false, true] {
                let h = opened("a\nb\nc\nd")
                defer { h.tearDown() }
                let write = { h.diskChange(text) }
                XCTAssertTrue(drag(h, from: "b", to: "d", change: late ? {} : write, late: late ? write : {}), "the held block lifts")
                XCTAssertEqual(h.text, text, late ? "changed as the card came down" : "changed under the finger")
                XCTAssertFalse(BlockDrag.holding)
                XCTAssertTrue(drag(h, from: "a", to: last), "the next hold lifts as ever")
                XCTAssertTrue(h.text.hasSuffix(last + "\na"), "and moves: \(h.text.debugDescription)")
            }
        }
    }

    func testAHoldLetGoInPlaceSelectsTheBlock() {
        let h = opened("a\nb\nc")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector, let blocks = h.coordinator.blockDrag else { return XCTFail("no selector") }
        let p = CGPoint(x: 8, y: caret(h, at(h, "b")).midY)
        XCTAssertTrue(blocks.begin(at: p))
        blocks.track(.ended, at: p)
        EditorHarness.spin(0.6)
        XCTAssertEqual(selector.starts, [at(h, "b")], "a long press on a block selects it")
        XCTAssertEqual(h.text, "a\nb\nc", "and moves nothing")
    }

    /// The block's menu offers the word under the finger, before the hold selects the block.
    func testAHeldWordIsOfferedForLinkingWhileReading() {
        let h = opened("one [[Two]] three\n\nfour")
        defer { h.tearDown() }
        guard let word = h.coordinator.blockDrag?.holdMenu?.word else { return XCTFail("no hold menu") }
        let on = { (needle: String) in
            let rect = self.caret(h, self.at(h, needle) + 1)
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        XCTAssertEqual(word(on("three"))?.text, "three")
        XCTAssertNil(word(on("Two")), "a link is linked already")
        XCTAssertNil(word(CGPoint(x: h.view.bounds.width - 24, y: on("four").y)), "nothing past the line's end")
        h.coordinator.blockSelector?.select(at(h, "four"))
        XCTAssertNil(word(on("three")), "blocks are selected: the hold carries them")
    }

    /// A hold on a link with a note is the link's preview, every time: the
    /// block steps aside, and neither press waits for the other in a circle.
    func testAHeldNoteLinkIsNeverItsBlocks() throws {
        let text = "one [[Atlas]] three [[Nowhere]]\nlast"
        let h = EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0)) {
            $0 == "Atlas" ? NoteSummary(path: "notes/Atlas.md", title: "Atlas", preview: "", modified: .now, folder: "notes") : nil
        }
        defer { h.tearDown() }
        let blocks = try XCTUnwrap(h.coordinator.blockDrag)
        let on = { (needle: String) in
            let rect = self.caret(h, self.at(h, needle) + 2)
            return CGPoint(x: rect.minX + 3, y: rect.midY)
        }
        XCTAssertEqual(h.coordinator.link(at: on("Atlas"), in: h.view), "Atlas", "the finger is on the link")
        XCTAssertEqual(h.coordinator.link(at: on("Nowhere"), in: h.view), "Nowhere", "and on the one with no note")
        XCTAssertEqual(blocks.skip?(on("Atlas")), true, "the link previews its note")
        XCTAssertEqual(blocks.skip?(on("Nowhere")), false, "nothing to preview: the block's menu")
        XCTAssertEqual(blocks.skip?(on("three")), false, "a word is its block's")
        let presses = (h.view.gestureRecognizers ?? []).filter { $0 is UILongPressGestureRecognizer }
        let press = try XCTUnwrap(presses.first { $0.delegate === blocks })
        let hold = try XCTUnwrap(presses.first { $0.delegate === h.coordinator })
        XCTAssertTrue(blocks.gestureRecognizer(press, shouldBeRequiredToFailBy: hold), "the link's hold waits for the block's")
        XCTAssertFalse(h.coordinator.gestureRecognizer(hold, shouldBeRequiredToFailBy: press), "the block's never waits for the link's")
    }

    /// The hold menu takes taps the moment the finger lets go, while the
    /// lifted card is still settling: the hold must not select a second time.
    func testAnActionTakenAsTheCardSettlesLeavesOnlyItsBlockSelected() {
        let h = opened("a\nb\nc")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector, let blocks = h.coordinator.blockDrag else { return XCTFail("no selector") }
        let p = CGPoint(x: 8, y: caret(h, at(h, "b")).midY)
        XCTAssertTrue(blocks.begin(at: p))
        blocks.track(.ended, at: p)
        XCTAssertEqual(selector.starts, [at(h, "b")], "selected as the finger lets go")
        selector.move(up: false)
        EditorHarness.spin(0.6)
        XCTAssertEqual(h.text, "a\nc\nb", "Move down took the held block")
        XCTAssertEqual(selector.starts, [at(h, "b")], "and only that block is selected, not the one now in its old place")
    }

    func testASheetEndsWithItsSelection() {
        let h = opened("a\nb")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "a"))
        BlockSelectionModel.shared.sheet = .turn
        selector.clear()
        selector.select(at(h, "b"))
        XCTAssertNil(BlockSelectionModel.shared.sheet, "the next selection does not open on the last one's sheet")
    }

    /// The first item under another has nowhere to go: "Words" moved without it.
    /// A selection moves whole, so Delete takes what was selected.
    func testSelectedBlocksMoveAllTogetherOrNotAtAll() {
        let h = opened("Top\nWords\n- A\n  - B\n\nMore\n")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "Words"))
        XCTAssertTrue(BlockSelectionModel.shared.state.canMoveUp, "alone it can")
        selector.select(at(h, "  - B"))
        XCTAssertFalse(BlockSelectionModel.shared.state.canMoveUp, "the button is off")
        selector.move(up: true)
        XCTAssertEqual(h.text, "Top\nWords\n- A\n  - B\n\nMore\n", "nothing moved")
        XCTAssertEqual(selector.starts, [at(h, "Words"), at(h, "  - B")])
        selector.remove()
        XCTAssertEqual(h.text, "Top\n- A\n\nMore\n", "Delete takes what was selected")
    }

    func testAMoveOfSeveralBlocksIsOneUndo() throws {
        let h = opened("1. a\n2. b\n3. c\n4. d\n")
        defer { h.tearDown() }
        let selector = try XCTUnwrap(h.coordinator.blockSelector)
        for item in ["b", "d"] { selector.select(at(h, ". \(item)") - 1) }
        selector.move(up: true)
        XCTAssertEqual(h.text, "1. b\n2. a\n3. d\n4. c\n", "each group moves one place, and the list counts on")
        XCTAssertEqual(selector.starts, [0, 10])
        EditorHarness.spin(0.05)
        h.view.undoManager?.undo()
        XCTAssertEqual(h.text, "1. a\n2. b\n3. c\n4. d\n", "one Undo")
    }

    /// What the More sheet's Move down does, on blocks of several lines.
    func testTablesCodeAndPostsMoveDownWhole() {
        for block in ["| Name | Role |\n| --- | --- |\n| Anna | Design |\n| Luca | Build |",
                      "```\nlet first = 1\nlet second = 2\n```",
                      "- **Ada** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/2001) [[X posts]]\n\n  > Words of the post.\n  >\n  > More of them."] {
            let h = EditorHarness(raw: "# Title\n\n\(block)\n\nThe words after it.\n", selection: NSRange(location: 0, length: 0))
            defer { h.tearDown() }
            guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
            selector.select((h.text as NSString).range(of: block).location)
            XCTAssertTrue(BlockSelectionModel.shared.state.canMoveDown, "can move: \(block)")
            selector.move(up: false)
            h.save()
            XCTAssertEqual(h.file, "# Title\n\nThe words after it.\n\n\(block)\n")
        }
    }

    /// The page went away with a block selected, and nothing said Done: the
    /// next note's bar would show it, with no page left for Done to act on.
    func testAPageThatGoesTakesItsSelectionAlong() {
        let h = opened("First\n\nSecond\n")
        defer { h.tearDown() }
        h.coordinator.blockSelector?.select(at(h, "First"))
        XCTAssertEqual(BlockSelectionModel.shared.state.count, 1)
        // What SwiftUI calls when the page goes: a bare window does not unmount it in time.
        NoteEditor.dismantleUIView(h.view, coordinator: h.coordinator)
        XCTAssertFalse(BlockSelectionModel.shared.active, "no blocks are selected any more")
    }

    /// A closed editor is released: it would otherwise stay for the app's life.
    func testAClosedEditorIsReleased() {
        weak var coordinator: AnyObject?
        weak var view: UIView?
        autoreleasepool {
            let h = EditorHarness("Words|")
            h.type(" more")
            h.save()
            coordinator = h.coordinator
            view = h.view
            h.tearDown()
        }
        let deadline = Date().addingTimeInterval(5)
        while coordinator != nil || view != nil, Date() < deadline { EditorHarness.spin(0.05) }
        XCTAssertNil(coordinator, "the coordinator")
        XCTAssertNil(view, "the text view")
    }
}

extension BlockSelector {
    /// Selects every block under the note's title, as a drag that carried them all leaves them.
    func selectEveryBlock() {
        guard let view, let editor else { return }
        let text = view.textStorage.string as NSString, top = BlockModel.firstBlock(in: text)
        moved(to: BlockModel.blocks(in: NSRange(location: top, length: text.length - top), of: text) { line in
            BlockModel.isBlank(text.substring(with: line)) ? nil : editor.blockRange(at: line.location)
        }.map(\.location))
    }
}
