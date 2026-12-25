import XCTest
@testable import Kore_Native

/// A note's page is one column: header, title, properties, text, footer.
/// Whatever is typed, each stands under the one before it and none is drawn
/// over another (the Mac's NotePageStackTests, on the phone's editor).
@MainActor
final class NotePageStackTests: XCTestCase {
    private static let fields = "---\nstatus: active\nowner: Lina\n---\n"
    /// Taller than the least height a page's text has.
    private static let manyFields = "---\n" + (1...12).map { "field\($0): value\n" }.joined() + "---\n"

    override func tearDown() {
        for key in ["editor.defaultBullet", "editor.bulletAfterHeading"] { UserDefaults.standard.removeObject(forKey: key) }
        super.tearDown()
    }

    private func page(_ text: String) -> EditorHarness {
        let chrome = NoteChromeModel()
        chrome.store = VaultStore(vault: Vault(root: FileManager.default.temporaryDirectory), id: "page-stack")
        let harness = EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0), path: "notes/Harbour plan.md", page: true, chrome: chrome)
        settle(harness, 0.4)
        return harness
    }

    private func settle(_ harness: EditorHarness, _ seconds: TimeInterval = 0.03) {
        EditorHarness.spin(seconds)
        harness.view.layoutIfNeeded()
    }

    private final class PlacedTap: UITapGestureRecognizer {
        var place = CGPoint.zero
        override func location(in view: UIView?) -> CGPoint { place }
    }

    /// The text's own taps never compete with a button of the page: the
    /// properties under the title as the header and the footer.
    func testATapOnThePropertiesIsNotTheTexts() throws {
        let view = page("\(Self.fields)# Harbour plan\n\nThe boats leave at nine.\n").view
        let tap = PlacedTap()
        for (name, part) in [("header", view.header), ("properties", view.belowTitle), ("footer", view.footer)] {
            let frame = try XCTUnwrap(part).frame
            guard frame.height > 0 else { continue }
            tap.place = CGPoint(x: frame.midX, y: frame.midY)
            XCTAssertFalse(view.gestureRecognizerShouldBegin(tap), "a tap on the \(name) is its own")
        }
        let panel = try XCTUnwrap(view.belowTitle)
        XCTAssertFalse(panel.isHidden)
        XCTAssertGreaterThan(panel.frame.height, 0)
    }

    /// The title's lines and the text's on the page, the frontmatter left out.
    private func lines(_ harness: EditorHarness) throws -> (title: [CGRect], text: [CGRect]) {
        let view = harness.view
        let manager = try XCTUnwrap(view.textLayoutManager), content = try XCTUnwrap(manager.textContentManager)
        let title = harness.coordinator.styler.titleLineRange(in: harness.text as NSString)
        let hidden = BlockModel.frontmatter(harness.text as NSString).map(NSMaxRange) ?? 0
        var found: (title: [CGRect], text: [CGRect]) = ([], [])
        manager.enumerateTextLayoutFragments(from: content.documentRange.location, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            let top = view.textContainerInset.top + fragment.layoutFragmentFrame.minY
            for line in fragment.textLineFragments {
                let isEmptyLast = line.characterRange.length == 0 && fragment.textLineFragments.count > 1
                if start < hidden, !isEmptyLast { continue }
                var rect = line.typographicBounds
                if isEmptyLast, let place = fragment.emptyLastLine(height: MarkdownStyler.lineHeight) { (rect.origin.y, rect.size.height) = (place.minY, place.maxY - place.minY) }
                rect.origin.y += top
                if start == title?.location, !isEmptyLast { found.title.append(rect) } else { found.text.append(rect) }
            }
            return true
        }
        return found
    }

    private func expectStacked(_ harness: EditorHarness, _ step: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let view = harness.view, slack: CGFloat = 1, context = "\(step), on \(harness.marked.debugDescription)"
        let header = try XCTUnwrap(view.header), panel = try XCTUnwrap(view.belowTitle), footer = try XCTUnwrap(view.footer)
        let (title, text) = try lines(harness)
        var above = header.frame.maxY
        if let first = title.first, let last = title.last {
            XCTAssertGreaterThanOrEqual(first.minY, above - slack, "the title is under the header: \(context)", file: file, line: line)
            above = last.maxY
            if !panel.isHidden {
                XCTAssertEqual(panel.frame.minY, above, accuracy: slack, "the properties are right under the title: \(context)", file: file, line: line)
                above = panel.frame.maxY
            }
        } else {
            XCTAssertTrue(panel.isHidden, "no properties without a title over them: \(context)", file: file, line: line)
        }
        let under = text.filter { $0.minY >= (title.first?.minY ?? 0) }
        if let first = under.map(\.minY).min() {
            XCTAssertGreaterThanOrEqual(first, above - slack, "the text is under the properties: \(context)", file: file, line: line)
        }
        above = max(above, under.map(\.maxY).max() ?? 0)
        XCTAssertGreaterThanOrEqual(footer.frame.minY, above - slack, "the footer is under the text: \(context)", file: file, line: line)
        // Right under it, or under the least height a page's text has.
        let least = max(above, view.textContainerInset.top + view.bodyMinHeight)
        XCTAssertLessThanOrEqual(footer.frame.minY, least + Tokens.space4 + 8, "nothing opens over the footer: \(context)", file: file, line: line)
        if let yaml = BlockModel.frontmatter(harness.text as NSString) {
            view.textStorage.enumerateAttribute(.foregroundColor, in: yaml) { ink, range, _ in
                XCTAssertEqual(ink as? UIColor, .clear, "the YAML is never drawn: \(range), \(context)", file: file, line: line)
            }
        }
    }

    /// A title with its properties and nothing written yet, with and without
    /// the newline a file ends with.
    func testANoteWithNoTextKeepsItsOrder() throws {
        for head in [Self.fields, Self.manyFields] {
            for text in ["# Harbour plan", "# Harbour plan\n", "# Harbour plan\n\n", "\n# Harbour plan"] {
                let harness = page(head + text)
                XCTAssertEqual(harness.view.belowTitle?.isHidden, false, "the fields sit under the title")
                try expectStacked(harness, "opened")
                harness.tearDown()
            }
        }
    }

    /// A `#` with a space before it is plain text, not a title: the fields
    /// stay over the text, never on it.
    func testAnIndentedHeadingIsNoTitle() throws {
        for text in [" # Harbour plan\n\nWords", " #\nWords"] {
            let harness = page(Self.manyFields + text)
            defer { harness.tearDown() }
            XCTAssertEqual(harness.view.belowTitle?.isHidden, true)
            try expectStacked(harness, "opened")
        }
    }

    func testReturnUnderTheTitleMakesRoomAndBackspaceTakesItBack() throws {
        EditorPrefs.bulletAfterHeading = false
        for head in [Self.fields, Self.manyFields] {
            let harness = page(head + "# Harbour plan")
            defer { harness.tearDown() }
            for count in 1...4 {
                harness.ret()
                settle(harness)
                try expectStacked(harness, "Return \(count)")
            }
            for count in 1...4 {
                harness.backspace()
                settle(harness)
                try expectStacked(harness, "Backspace \(count)")
            }
            XCTAssertEqual(harness.text, head + "# Harbour plan")
        }
    }

    /// The fields hidden and shown over one empty bullet, with Return, undo
    /// and the caret moving between, then On this day opened under it: the
    /// page is in order in the turn of each tap, and stays so.
    func testFoldingBetweenKeysOverAnEmptyBullet() throws {
        SessionFolds.shared.onThisDay = false
        defer { SessionFolds.shared.onThisDay = false }
        let harness = page(Self.manyFields + "# Harbour plan\n- "), chrome = harness.coordinator.chrome
        defer { harness.tearDown() }
        chrome.onThisDay = OnThisDay(made: (1...6).map { NoteSummary(path: "notes/Day \($0).md", title: "Day \($0)", preview: "", modified: Date(), folder: "notes") })
        settle(harness, 0.4)
        try expectStacked(harness, "opened")
        func fold(_ step: String, _ change: () -> Void) throws {
            change()
            try expectStacked(harness, step)
            settle(harness, 1)
            try expectStacked(harness, step + ", settled")
        }
        func key(_ step: String, _ press: () -> Void) throws {
            press()
            settle(harness)
            try expectStacked(harness, step)
        }
        try fold("fields hidden", chrome.toggleProperties)
        try fold("fields shown", chrome.toggleProperties)
        try fold("fields hidden again", chrome.toggleProperties)
        try key("Return", harness.ret)
        try key("Return again", harness.ret)
        try key("undo") { harness.undo() }
        try key("caret in the title") { harness.caret((Self.manyFields as NSString).length + 4) }
        try key("caret at the end") { harness.caret((harness.text as NSString).length) }
        try key("undo again") { harness.undo() }
        try fold("fields shown after the keys", chrome.toggleProperties)
        try fold("On this day opened") { chrome.folds(.foot) { SessionFolds.shared.onThisDay = true } }
        try fold("fields hidden over it", chrome.toggleProperties)
        try fold("On this day closed") { chrome.folds(.foot) { SessionFolds.shared.onThisDay = false } }
    }

    /// A delete by word from the text's start takes in the closing fence, a
    /// select-all the whole file: the properties stay as they are.
    func testNoKeyReachesTheProperties() throws {
        let start = (Self.fields as NSString).length
        for (range, typed, left) in [(NSRange(location: start - 4, length: 4), "", "# Harbour plan"),
                                     (NSRange(location: start - 4, length: 6), "", "Harbour plan"),
                                     (NSRange(location: 0, length: start + 14), "Tide", "Tide")] {
            let harness = page(Self.fields + "# Harbour plan")
            defer { harness.tearDown() }
            if harness.coordinator.textView(harness.view, shouldChangeTextIn: range, replacementText: typed) { XCTFail("\(range) reaches the properties") }
            settle(harness)
            XCTAssertEqual(harness.text, Self.fields + left)
            try expectStacked(harness, "\(range)")
        }
    }

    /// Zoomed into a block, the page shows neither the title nor its fields.
    func testAZoomedBlockHasNoFieldsOverIt() throws {
        let harness = page(Self.manyFields + "# Harbour plan\n\n- Moor the boats\n- Paint the pier\n")
        defer { harness.tearDown() }
        let line = (harness.text as NSString).lineRange(for: (harness.text as NSString).range(of: "- Moor"))
        harness.coordinator.zoom(into: line)
        settle(harness, 0.3)
        XCTAssertEqual(harness.view.belowTitle?.isHidden, true)
        harness.coordinator.zoomUp()
        settle(harness, 0.3)
        XCTAssertEqual(harness.view.belowTitle?.isHidden, false)
        try expectStacked(harness, "back from the zoom")
    }

    /// A file may end at its closing fence: the first word goes under it, as
    /// does the bullet an empty note starts with.
    func testTypingInAFileThatEndsAtItsClosingFence() {
        for (bullet, start) in [(false, "\n"), (true, "\n- ")] {
            EditorPrefs.startWithBullet = bullet
            let harness = page("---\nstatus: active\n---")
            defer { harness.tearDown() }
            harness.caret((harness.text as NSString).length)
            harness.type("Hi")
            XCTAssertEqual(harness.text, "---\nstatus: active\n---" + start + "Hi")
        }
    }

    /// The end of a note many screens long, where TextKit only guesses the
    /// height of what it has not laid out.
    func testTheFooterFollowsTheEndOfALongNote() throws {
        let words = (1...160).map { "Line \($0) of the harbour log, long enough to wrap onto a second line of the page, tide after tide." }.joined(separator: "\n\n")
        let harness = page(Self.manyFields + "# Harbour log\n" + words), view = harness.view
        defer { harness.tearDown() }
        /// Read off the end alone: laying the whole note out would hide the fault.
        func expectEnd(_ step: String, line: UInt = #line) throws {
            let manager = try XCTUnwrap(view.textLayoutManager), footer = try XCTUnwrap(view.footer)
            var end: CGFloat = 0
            manager.enumerateTextLayoutFragments(from: manager.documentRange.endLocation, options: [.reverse, .ensuresLayout, .ensuresExtraLineFragment]) { last in
                end = last.layoutFragmentFrame.minY + NoteTextView.bottom(of: last)
                return false
            }
            XCTAssertEqual(footer.frame.minY, view.textContainerInset.top + end + Tokens.space4, accuracy: 8, "\(step): the footer is right under the last line", line: line)
        }
        func toEnd() {
            harness.caret((harness.text as NSString).length)
            for _ in 1...3 {
                view.scrollRangeToVisible(NSRange(location: view.textStorage.length, length: 0))
                settle(harness, 0.3)
            }
        }
        toEnd()
        try expectEnd("opened")
        for step in ["properties hidden", "properties shown"] {
            harness.coordinator.chrome.toggleProperties()
            settle(harness, 1)
            toEnd()
            try expectEnd(step)
        }
        for (step, press) in [("Return", { harness.ret() }), ("Return again", { harness.ret() }), ("Backspace", { harness.backspace() }), ("undo", { harness.undo() })] as [(String, () -> Void)] {
            press()
            settle(harness, 0.2)
            try expectEnd(step)
        }
    }

    /// Out of a list, Return, a letter jumped one line up and
    /// its deletion one line down. The caret's line and the footer stay where
    /// they are, Undo goes back through the same places, and the note opens
    /// again as it was left.
    func testALetterAfterTwoReturnsMovesNothing() throws {
        let long = (1...30).map { "- item \($0)\n" }.joined()
        let post = "- **Ada** [@ada](https://x.com/ada) [19 Dec 2025](https://x.com/ada/status/2) [[X posts]]\n\n  > Small tools.\n"
        for (block, leave) in [("- last\n- ", "\n"), ("- last\n- ", ""), ("- [ ] last\n- [ ] ", "\n"), ("1. last\n2. ", "\n"), ("Words", "\n"), ("> quote\n> ", "\n"),
                               ("## ", "\n"), (post, "\n")] {
            let harness = page("# Harbour plan\n" + long + block)
            defer { harness.tearDown() }
            func place(_ step: String) throws -> (caret: CGFloat, footer: CGFloat) {
                settle(harness, 0.1)
                try expectStacked(harness, step)
                return (harness.caretRect.midY, try XCTUnwrap(harness.view.footer).frame.minY)
            }
            if leave.isEmpty { harness.backspace() } else { harness.ret() }
            let first = try place("out of \(block.debugDescription)")
            harness.ret()
            let empty = try place("the empty line")
            XCTAssertGreaterThan(empty.caret - first.caret, Tokens.prose(Tokens.bodySize).lineHeight / 2, "Return is one line down: \(harness.marked.suffix(20).debugDescription)")
            harness.type("M")
            let typed = try place("a letter"), text = harness.text
            XCTAssertEqual(typed.caret, empty.caret, accuracy: 2, "the letter is where the caret was: \(harness.marked.suffix(20).debugDescription)")
            XCTAssertEqual(typed.footer, empty.footer, accuracy: 2, "what is under the note stays: \(harness.marked.suffix(20).debugDescription)")
            harness.backspace()
            let deleted = try place("the letter deleted")
            XCTAssertEqual(deleted.caret, empty.caret, accuracy: 2, "and so does the caret: \(harness.marked.suffix(20).debugDescription)")
            XCTAssertEqual(deleted.footer, empty.footer, accuracy: 2)
            harness.undo()
            XCTAssertEqual(try place("undone").caret, typed.caret, accuracy: 2, "Undo stays on the line")
            XCTAssertEqual(harness.text, text, "the letter is back")
            harness.save()
            harness.reopen()
            XCTAssertEqual(harness.text, text, "the file is the note")
            harness.caret((text as NSString).length)
            XCTAssertEqual(try place("opened again").caret, typed.caret, accuracy: 2)
        }
    }

    /// Fast keys push lines off the screen's foot before a pause measures them,
    /// empty ones and the note's last with them: the footer is under the text in
    /// the turn of every key, off screen too.
    func testTheFooterStaysUnderLinesPushedOffTheScreen() throws {
        for end in ["- one", "Words", "- [ ] one", "> quote"] {
            let harness = page(Self.manyFields + "# Harbour plan\n- top\n" + end)
            defer { harness.tearDown() }
            for _ in 1...8 { harness.ret() }
            harness.type("tide")
            harness.ret()
            harness.caret((harness.text as NSString).range(of: "- top").location + 5)
            harness.view.revealCaret()
            func key(_ step: String, _ press: () -> Void) throws {
                press()
                harness.view.layoutIfNeeded()
                try expectStacked(harness, "\(end), \(step)")
            }
            for turn in 1...12 {
                try key("Return \(turn)", harness.ret)
                try key("letter \(turn)") { harness.type("x") }
            }
            for turn in 1...24 { try key("Backspace \(turn)") { harness.backspace() } }
        }
    }

    /// Hundreds of keys in no order a person would think of.
    func testTheOrderHoldsWhateverIsTyped() throws {
        for seed in UInt64(1)...4 {
            var random = EditorFuzzTests.Rng(state: seed)
            let head = seed % 2 == 0 ? Self.fields : Self.manyFields, harness = page(head + "# Harbour plan\n")
            defer { harness.tearDown() }
            for turn in 1...120 {
                let step = random.pick(Self.steps)
                act(step, on: harness, using: &random)
                settle(harness, step == .properties || step == .word ? 0.15 : 0.04)
                try expectStacked(harness, "seed \(seed), step \(turn), \(step)")
                XCTAssertTrue(harness.text.hasPrefix(head), "seed \(seed), step \(turn), \(step): the properties are whole")
                guard testRun?.failureCount == 0 else { return }
            }
        }
    }

    private enum Step { case word, newline, backspace, moveUp, moveDown, caret, top, select, selectAll, undo, redo, properties }
    private static let steps: [Step] = [.word, .word, .newline, .newline, .newline, .backspace, .backspace, .backspace, .moveUp, .moveUp, .moveDown,
                                        .caret, .caret, .top, .select, .selectAll, .undo, .redo, .properties]

    private func act(_ step: Step, on harness: EditorHarness, using random: inout EditorFuzzTests.Rng) {
        let length = (harness.text as NSString).length
        switch step {
        case .word: harness.type(random.pick(["tide", "# ", "- ", " ", "a long run of words that wraps onto a second line of the page "]))
        case .newline: harness.ret()
        case .backspace: harness.backspace()
        case .moveUp: harness.command(.moveUp)
        case .moveDown: harness.command(.moveDown)
        case .caret: harness.caret(random.int(length + 1))
        case .top: harness.caret(0)
        case .select:
            let from = random.int(length + 1)
            harness.select(NSRange(location: from, length: random.int(length - from + 1)))
        case .selectAll: harness.select(NSRange(location: 0, length: length))
        case .undo: harness.undo()
        case .redo: harness.redo()
        case .properties: harness.coordinator.chrome.toggleProperties()
        }
    }
}
