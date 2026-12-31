import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// A note's page is one column: header, title, properties, text, footer.
/// Whatever is typed, each stands under the one before it, none is drawn
/// over another, and the page scrolls to the end of the last. Driven on the
/// real editor, as the keyboard does.
@MainActor final class NotePageStackTests: XCTestCase {
    @Observable final class Rows {
        var count: Int
        init(_ count: Int) { self.count = count }
    }

    private struct Section: View {
        let rows: Rows
        var body: some View {
            VStack(spacing: 0) {
                ForEach(0..<rows.count, id: \.self) { _ in Color.clear.frame(height: 28) }
            }
        }
    }

    private struct Page {
        let window: NSWindow
        let text: MacNoteTextView
        let properties: Rows
        let links: Rows
        let root: URL
    }

    private var pages: [Page] = []

    override func tearDown() async throws {
        for page in pages {
            page.window.close()
            try? FileManager.default.removeItem(at: page.root)
        }
        pages = []
        UserDefaults.standard.removeObject(forKey: MacAppearance.bulletAfterHeadingKey)
    }

    private func wait(_ seconds: TimeInterval = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// `text` in the editor as a note's page hosts it, the caret at its end.
    private func page(_ text: String, properties: Int = 9, links: Int = 4, height: CGFloat = 700) throws -> Page {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-stack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let vault = Vault(root: root)
        try text.write(to: vault.url(for: "Made up.md"), atomically: true, encoding: .utf8)
        let (fields, linked) = (Rows(properties), Rows(links))
        let editor = MacEditor(path: "Made up.md", vault: vault, header: Color.clear.frame(height: 24),
                               footer: AnyView(Section(rows: linked)), titleAccessory: AnyView(Section(rows: fields)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: editor)
        window.orderFrontRegardless()
        wait(0.4)
        func find(_ view: NSView) -> MacNoteTextView? { (view as? MacNoteTextView) ?? view.subviews.lazy.compactMap(find).first }
        let view = try XCTUnwrap(window.contentView.flatMap(find))
        let page = Page(window: window, text: view, properties: fields, links: linked, root: root)
        pages.append(page)
        XCTAssertEqual(view.string, text)
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        wait(0.3)
        return page
    }

    /// Checks the whole column, top to bottom.
    private func expectStacked(_ page: Page, _ step: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let view = page.text, slack: CGFloat = 1
        let used = view.textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0
        let context = "\(step), on \(view.string.debugDescription), TextKit's own height \(used)"
        let header = try XCTUnwrap(view.header), panel = try XCTUnwrap(view.titleAccessory), footer = try XCTUnwrap(view.footer)
        let lines = try view.drawnLines(), title = lines.filter(\.isTitle), body = lines.filter { !$0.isTitle }
        let opens = MacMarkdownStyler.titleLine(view.string as NSString) != nil
        XCTAssertEqual(panel.isHidden, !opens || page.properties.count == 0, "the properties show under a title: \(context)", file: file, line: line)

        if let yaml = MacMarkdownStyler.frontmatterRange(view.string as NSString), let storage = view.textStorage, NSMaxRange(yaml) > 0 {
            storage.enumerateAttribute(.foregroundColor, in: yaml) { ink, range, _ in
                XCTAssertEqual(ink as? NSColor, .clear, "the YAML is never drawn: \(range), \(context)", file: file, line: line)
            }
        }
        var above = header.frame.maxY
        if opens {
            XCTAssertGreaterThanOrEqual(title.first?.rect.minY ?? 0, above - slack, "the title is under the header: \(context)", file: file, line: line)
            above = title.last?.rect.maxY ?? above
            if !panel.isHidden {
                XCTAssertEqual(panel.frame.height, CGFloat(page.properties.count) * 28, accuracy: slack, "every row has its room: \(context)", file: file, line: line)
                XCTAssertEqual(panel.frame.minY, above + MacTokens.space4, accuracy: slack, "the properties are right under the title: \(context)", file: file, line: line)
                XCTAssertEqual(panel.frame.minY, panel.frame.minY.rounded(), "the rows stand on whole points: \(context)", file: file, line: line)
                above = panel.frame.maxY
            }
        }
        // Blank lines may stand over a title; the text under it never rises.
        let under = body.filter { $0.rect.minY >= (title.first?.rect.minY ?? 0) }
        if let first = under.map(\.rect.minY).min() {
            XCTAssertGreaterThanOrEqual(first, above - slack, "the text is under the properties: \(context)", file: file, line: line)
        }
        above = max(above, under.map(\.rect.maxY).max() ?? 0)
        XCTAssertGreaterThanOrEqual(footer.frame.minY, above + MacTokens.space6 - slack, "the backlinks are under the text: \(context)", file: file, line: line)
        XCTAssertLessThanOrEqual(footer.frame.minY, above + MacTokens.space6 + 16, "the backlinks follow the text: \(context)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(view.frame.height, footer.frame.maxY + MacTokens.space6 - slack, "the page scrolls to its end: \(context)", file: file, line: line)
    }

    private static let fields = "---\nstatus: active\nowner: Lina\n---\n"

    /// A title with its properties and nothing written yet, with and without
    /// the newline a file ends with.
    func testANoteWithNoTextKeepsItsOrder() throws {
        for text in ["# Harbour plan", "# Harbour plan\n", "# Harbour plan\n\n", "# Harbour plan\n- ", "\n\n# Harbour plan", "  \n# Harbour plan\n",
                     "# A plan for the harbour with a name long enough to take two whole lines of the page at this width, and then some\n",
                     Self.fields + "# Harbour plan", Self.fields + "# Harbour plan\n", Self.fields, "Only words", "# "] {
            for rows in [0, 9, 30] {
                try expectStacked(try page(text, properties: rows), "opened with \(rows) rows")
            }
        }
    }

    /// The hidden YAML over a title takes no room: every note's title starts at one height.
    func testTheTitleStandsAtOneHeightInEveryNote() throws {
        func top(_ text: String) throws -> CGFloat {
            let page = try page(text)
            let title = try XCTUnwrap(page.text.drawnLines().first(where: \.isTitle)?.rect)
            return title.minY - (try XCTUnwrap(page.text.header)).frame.maxY
        }
        let plain = try top("# Made up\n\nWords.\n")
        XCTAssertEqual(try top("---\ntype: note\ntags: [one, two]\n---\n# Made up\n\nWords.\n"), plain, accuracy: 0.6, "properties over it")
        XCTAssertEqual(try top("---\ntype: note\n---\n\n# Made up\n\nWords.\n"), plain, accuracy: 0.6, "and a blank line")
        XCTAssertEqual(plain, MacTokens.space1, accuracy: 0.6, "as the title drawn from a file's name")
    }

    /// A link's card has the block gap over it as under it, inside its paragraph.
    func testALinkCardKeepsTheBlockGapOverIt() throws {
        for card in ["https://example.com/page", "```embed\nhttps://example.com/page\n```"] {
            let page = try page("# Made up\n\nWords.\n\n\(card)\n\nMore words.\n")
            let manager = try XCTUnwrap(page.text.textLayoutManager)
            var found: MacLinkCardFragment?
            manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
                found = fragment as? MacLinkCardFragment
                return found == nil
            }
            let link = try XCTUnwrap(found, card)
            XCTAssertEqual(link.cardRect.minY - link.layoutFragmentFrame.minY, 6, accuracy: 0.6, card)
            XCTAssertLessThanOrEqual(link.cardRect.maxY, link.layoutFragmentFrame.maxY + 0.6, "\(card): all of it in its own fragment")
        }
    }

    func testReturnUnderTheTitleMakesRoomAndBackspaceTakesItBack() throws {
        UserDefaults.standard.set(false, forKey: MacAppearance.bulletAfterHeadingKey)
        let page = try page(Self.fields + "# Harbour plan"), view = page.text
        for count in 1...4 {
            view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            wait()
            try expectStacked(page, "Return \(count)")
        }
        for count in 1...4 {
            view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            wait()
            try expectStacked(page, "Backspace \(count)")
        }
        XCTAssertEqual(view.string, Self.fields + "# Harbour plan")
    }

    /// Lines that go all at once bring the backlinks back up with them.
    func testUndoingAPasteBringsTheBacklinksBack() throws {
        let page = try page("# Harbour plan", properties: 6, height: 900), view = page.text
        let place = try XCTUnwrap(view.footer).frame.minY
        view.insertText("\n\n# Second name\n\n- a\n- b\n", replacementRange: NSRange(location: NSNotFound, length: 0))
        wait()
        try expectStacked(page, "pasted")
        view.undoManager?.undo()
        wait()
        XCTAssertEqual(view.string, "# Harbour plan")
        try expectStacked(page, "undone")
        XCTAssertEqual(try XCTUnwrap(view.footer).frame.minY, place, accuracy: 1)
    }

    func testPropertiesAddedToAnEmptyNotePushTheBacklinksDown() throws {
        let page = try page("# Harbour plan", properties: 2)
        for rows in [3, 12, 30, 1, 0, 5] {
            page.properties.count = rows
            wait(0.3)
            try expectStacked(page, "\(rows) rows")
        }
    }

    /// The fold lands the page in the turn of the click, also when the view
    /// is taller than its text and the backlinks are long.
    func testFoldingThePropertiesOfAnEmptyNote() throws {
        for (properties, links) in [(12, 4), (12, 40)] {
            let page = try page(Self.fields + "# Harbour plan\n", properties: properties, links: links)
            for rows in [1, properties, 1, properties] {
                PageFold.perform { page.properties.count = rows }
                wait(0.8)
                try expectStacked(page, "folded to \(rows) rows over \(links) links")
            }
        }
    }

    private typealias Piece = (name: String, isUnder: Bool, offset: CGFloat)

    /// What the text draws over and under the properties, and how far it is
    /// from its place.
    private func drawnPieces(of view: MacNoteTextView) -> [Piece] {
        guard let root = view.layer else { return [] }
        let others = [view.header, view.titleAccessory, view.footer].compactMap { $0?.layer }
        func drawn(_ parent: CALayer, _ way: CGFloat) -> [Piece] {
            (parent.sublayers ?? []).flatMap { layer -> [Piece] in
                guard !layer.isHidden, !others.contains(where: { $0 === layer }) else { return [] }
                let frame = view.convertFromLayer(layer.convert(layer.bounds, to: root)), offset = way + layer.settlingOffset
                let name = "\(layer.delegate.map { "\(type(of: $0))" } ?? "layer") \(UInt(bitPattern: ObjectIdentifier(layer).hashValue) % 100_000) at \(frame.integral)"
                let isUnder = frame.midY > (view.titleAccessory?.frame.maxY ?? 0)
                return (layer.contents != nil ? [(name, isUnder, offset)] : []) + drawn(layer, offset)
            }
        }
        return drawn(root, 0)
    }

    /// The title is in its place, and there are lines, all `away` from theirs.
    private func travel(_ pieces: [Piece], with away: CGFloat) -> Bool {
        pieces.contains(where: \.isUnder) && pieces.allSatisfy { abs($0.offset - ($0.isUnder ? away : 0)) <= 1 }
    }

    /// A spring gets its start time as it goes on screen: until then nothing
    /// read from the page has been shown.
    private func isOnScreen(_ layer: CALayer) -> Bool {
        (layer.animationKeys() ?? []).allSatisfy { layer.animation(forKey: $0)?.beginTime != 0 }
    }

    /// On its way, everything under the properties is as far from its place as
    /// the backlinks are, and the title stands still. With the title in the
    /// text, the lines stood in their new place at once, over the properties
    /// still closing. A tag alone has properties too, with no YAML over the title.
    func testEveryLineUnderThePropertiesTravelsWithThem() throws {
        UserDefaults.standard.set(true, forKey: "KoreFullMotion")
        defer { UserDefaults.standard.removeObject(forKey: "KoreFullMotion") }
        for text in [Self.fields + "# Harbour plan\n- ", Self.fields + "# Harbour plan\n- One\n- ", Self.fields + "# Harbour plan\nWords",
                     Self.fields + "# Harbour plan\n\nWords.\n\n- One\n- Two\n", "# Harbour plan\n#idea", "# Harbour plan\n#idea\n- One\n- "] {
            let page = try page(text, properties: 1, links: 3), view = page.text
            view.setSelectedRange(NSRange(location: NSMaxRange((text as NSString).range(of: "# Harbour plan")), length: 0))
            wait(0.3)
            let footer = try XCTUnwrap(view.footer?.layer)
            // Shown, hidden, then clicked again twice with the page still on its way.
            for (rows, seconds) in [(8, 1.0), (1, 1.0), (8, 0.1), (1, 0.1), (8, 1.0)] {
                let rest = drawnPieces(of: view)
                XCTAssertTrue(rest.contains(where: \.isUnder) && rest.contains { !$0.isUnder }, "the title and the lines are drawn")
                PageFold.perform { page.properties.count = rows }
                let landed = drawnPieces(of: view), end = Date().addingTimeInterval(seconds)
                var seen = 0
                while Date() < end {
                    wait(0.008)
                    guard isOnScreen(footer) else { continue }
                    let away = footer.settlingOffset, lines = drawnPieces(of: view)
                    seen += abs(away) > 30 ? 1 : 0
                    guard !travel(lines, with: away) else { continue }
                    XCTFail("\(text.debugDescription) to \(rows) rows for \(seconds) s, frame \(seen), the backlinks \(away) away; now \(lines); landed \(landed); at rest \(rest)")
                    break
                }
                XCTAssertGreaterThan(seen, 2, "the page was seen on its way")
                wait(max(0, end.timeIntervalSinceNow))
            }
        }
    }

    /// The Mac stops for a while right after a click: the springs start once it
    /// is over. A click made then turns the line under the title, drawn anew,
    /// around with all the rest.
    func testALineTravelsWithTheRestAfterTheMacStopped() throws {
        UserDefaults.standard.set(true, forKey: "KoreFullMotion")
        defer { UserDefaults.standard.removeObject(forKey: "KoreFullMotion") }
        let page = try page(Self.fields + "# Harbour plan\nWords", properties: 1, links: 3), view = page.text
        let footer = try XCTUnwrap(view.footer?.layer), fields = try XCTUnwrap(view.titleAccessory?.layer)
        PageFold.perform { page.properties.count = 8 }
        Thread.sleep(forTimeInterval: 1.5)
        for _ in 0..<50 where !isOnScreen(footer) { wait(0.004) }
        wait(0.03)
        XCTAssertGreaterThan(abs(footer.settlingOffset), 30, "the page has just set off")
        XCTAssertNotNil(fields.mask, "the rows show only down to the text")

        PageFold.perform { page.properties.count = 1 }
        for _ in 0..<50 where !isOnScreen(footer) { wait(0.004) }
        let away = footer.settlingOffset, lines = drawnPieces(of: view)
        XCTAssertTrue(travel(lines, with: away), "the backlinks \(away) away; now \(lines)")
        wait(1.5)
        XCTAssertNil(fields.mask, "at rest, the rows are whole")
        XCTAssertFalse(footer.isSettling)
    }

    /// Fields shown and hidden over one empty bullet, with Return, undo and
    /// the arrows between, then the backlinks opened: the page is in order in
    /// the turn of each click, and stays so.
    func testFoldingBetweenKeysOverAnEmptyBullet() throws {
        let page = try page(Self.fields + "# Harbour plan\n- ", properties: 1, links: 3), view = page.text
        func fold(_ rows: Rows, to count: Int, _ step: String) throws {
            PageFold.perform { rows.count = count }
            try expectStacked(page, step)
            wait(0.8)
            try expectStacked(page, step + ", settled")
        }
        func press(_ keys: Selector...) throws {
            for key in keys {
                view.doCommand(by: key)
                wait()
                try expectStacked(page, "\(key)")
            }
        }
        func undo() throws {
            view.undoManager?.undo()
            wait()
            try expectStacked(page, "undo")
        }
        try fold(page.properties, to: 8, "shown")
        try fold(page.properties, to: 1, "hidden")
        try press(#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertNewline(_:)))
        try undo()
        try press(#selector(NSResponder.moveToRightEndOfLine(_:)), #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.moveLeft(_:)),
                  #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)))
        try undo()
        // A guess taken from the spelling bar rewrites a word of the title,
        // the caret far from it.
        let word = (view.string as NSString).range(of: "Harbour")
        view.insertText("Harbor", replacementRange: word)
        wait()
        try expectStacked(page, "a word of the title corrected")
        try undo()
        XCTAssertTrue(view.string.hasPrefix(Self.fields + "# Harbour plan"))
        try fold(page.properties, to: 8, "shown again")
        try fold(page.links, to: 7, "backlinks opened")
        try fold(page.properties, to: 1, "hidden again")
        try fold(page.links, to: 3, "backlinks closed")
    }

    func testTransposingTheFirstLetterLeavesTheProperties() throws {
        let page = try page(Self.fields + "Words"), view = page.text
        view.setSelectedRange(NSRange(location: (Self.fields as NSString).length, length: 0))
        view.doCommand(by: #selector(NSResponder.transpose(_:)))
        XCTAssertEqual(view.string, Self.fields + "Words")
    }

    /// Move up stops at the title and at the properties: over the closing
    /// fence the line became a property, gone from the page.
    func testMovingALineUpStopsUnderThePropertiesAndTheTitle() throws {
        for head in [Self.fields, Self.fields + "# Harbour plan\n"] {
            let page = try page(head + "Words\nMore"), view = page.text
            XCTAssertEqual(view.onMoveBlock?(true), true)
            XCTAssertEqual(view.string, head + "More\nWords")
            XCTAssertEqual(view.onMoveBlock?(true), false)
            XCTAssertEqual(view.string, head + "More\nWords")
            wait()
            try expectStacked(page, "moved up")
        }
    }

    /// By word from a line's edge, in a note with a page, a delete joins the
    /// lines as a plain one does. It took the caret's own line instead.
    func testDeletingAWordFromALinesEdgeKeepsTheLine() throws {
        let back = #selector(NSResponder.deleteBackward(_:)), wordBack = #selector(NSResponder.deleteWordBackward(_:))
        let ahead = #selector(NSResponder.deleteForward(_:)), wordAhead = #selector(NSResponder.deleteWordForward(_:))
        for (marked, plain, byWord) in [("- Tide\n- |Leo", back, wordBack), ("Tide\n\n|Leo", back, wordBack), ("- Tide|\n- Leo", ahead, wordAhead)] {
            let caret = (marked as NSString).range(of: "|").location
            let left = try [plain, byWord].map { key in
                let view = try page(marked.replacingOccurrences(of: "|", with: "") + "\n- Trip ^page-f0und1\n\t- Hotel").text
                view.setSelectedRange(NSRange(location: caret, length: 0))
                view.doCommand(by: key)
                return view.string
            }
            XCTAssertEqual(left[1], left[0], marked)
            for word in ["Tide", "Leo", "Trip ^page-f0und1\n\t- Hotel"] { XCTAssertTrue(left[1].contains(word), "\(word) of \(marked): \(left[1])") }
        }
    }

    /// Deleting back from the title stops at the text's start: past it, the
    /// closing fence would go and the note's YAML would show as text.
    func testDeletingNeverReachesTheFrontmatter() throws {
        let deletes: [Selector] = [#selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteWordBackward(_:)),
                                   #selector(NSResponder.deleteToBeginningOfLine(_:)), #selector(NSResponder.deleteToBeginningOfParagraph(_:))]
        for text in ["# Harbour plan", "\n\nWords", "- one"] {
            for delete in deletes {
                let page = try page(Self.fields + text), view = page.text
                for _ in 0..<20 { view.doCommand(by: delete); wait(0.01) }
                XCTAssertTrue(view.string.hasPrefix(Self.fields), "\(delete) on \(text.debugDescription): \(view.string.debugDescription)")
                if delete == deletes[0] { XCTAssertEqual(view.string, Self.fields) }
                try expectStacked(page, "\(delete)")
            }
        }
    }

    /// A file may end at its closing fence: the first word goes under it.
    func testTypingInAFileThatEndsAtItsClosingFence() throws {
        let page = try page("---\nstatus: active\n---"), view = page.text
        for letter in ["H", "i"] { view.insertText(letter, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        wait()
        XCTAssertEqual(view.string, "---\nstatus: active\n---\nHi")
        try expectStacked(page, "typed")
    }

    /// The page hears of a title that comes or goes in the turn it is laid
    /// out for it, by the rule the editor draws it with.
    func testThePageHearsOfTheTitle() throws {
        let page = try page("Words"), view = page.text
        var heard: [Bool] = []
        view.onTitle = { heard.append($0) }
        view.type("  \n# Harbour plan\n", in: NSRange(location: 0, length: 0), caret: 0)
        wait()
        XCTAssertEqual(heard, [true])
        try expectStacked(page, "titled")
        view.type("", in: NSRange(location: 0, length: 18), caret: 0)
        wait()
        XCTAssertEqual(heard, [true, false])
        try expectStacked(page, "untitled")
    }

    /// Everything selected and typed over, the caret first on the page: the
    /// fields stay out of sight and the page starts at its top.
    func testTheYAMLStaysOutOfSightWithTheCaretRightUnderIt() throws {
        let page = try page(Self.fields + "# Harbour plan\n\nWords"), view = page.text
        view.setSelectedRange(NSRange(location: 0, length: 0))
        wait()
        try expectStacked(page, "the caret at the top")
        // The first ⌘A takes the title's words.
        view.selectAll(nil)
        view.selectAll(nil)
        view.insertText("# Second name", replacementRange: NSRange(location: NSNotFound, length: 0))
        wait()
        try expectStacked(page, "typed over")
        let title = try XCTUnwrap(try view.drawnLines().first(where: \.isTitle))
        XCTAssertLessThan(title.rect.minY, view.textContainerOrigin.y + 12, "nothing stands over the title")
    }

    /// The end of a note many pages long, where TextKit only guesses the
    /// height of what it has not laid out.
    func testTheBacklinksFollowTheEndOfALongNote() throws {
        let words = (1...160).map { "Line \($0) of the harbour log, long enough to wrap onto a second line of the page at this width, tide after tide." }.joined(separator: "\n\n")
        let page = try page(Self.fields + "# Harbour log\n" + words, properties: 9, links: 3, height: 600), view = page.text
        /// Read off what is on screen: laying the whole note out would hide the fault.
        func expectEnd(_ step: String, line: UInt = #line) throws {
            let manager = try XCTUnwrap(view.textLayoutManager), footer = try XCTUnwrap(view.footer)
            var end: CGFloat = 0
            manager.enumerateTextLayoutFragments(from: manager.documentRange.endLocation, options: [.reverse, .ensuresLayout, .ensuresExtraLineFragment]) { last in
                let own = view.styler.flatMap { last.emptyLastLine(height: $0.lineHeight)?.maxY }
                end = last.layoutFragmentFrame.minY + (own ?? last.textLineFragments.last?.typographicBounds.maxY ?? 0)
                return false
            }
            end += view.textContainerOrigin.y + MacTokens.space6
            XCTAssertEqual(footer.frame.minY, end, accuracy: 8, "\(step): the backlinks are right under the last line", line: line)
            XCTAssertEqual(view.frame.height, footer.frame.maxY + MacTokens.space6, accuracy: 2, "\(step): the page ends right under the backlinks", line: line)
            print("[e2e] long note, \(step): \(Int(view.frame.height - footer.frame.maxY)) pt under the backlinks")
        }
        func toEnd() { view.scrollToEndOfDocument(nil); wait(0.4); view.scrollToEndOfDocument(nil); wait(0.4) }
        toEnd()
        try expectEnd("opened")
        for rows in [1, 9, 0] {
            page.properties.count = rows
            wait(0.4)
            toEnd()
            try expectEnd("\(rows) properties")
        }
        for key in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.moveUp(_:))] {
            view.doCommand(by: key)
            wait(0.2)
            try expectEnd("\(key)")
        }
        view.undoManager?.undo()
        wait(0.2)
        try expectEnd("undone")
    }

    /// Out of a list, Return, a letter jumped one line up and its deletion one
    /// line down. The caret's line and the backlinks stay where they are, Undo
    /// goes back through the same places, and the note opens as it was left.
    func testALetterAfterTwoReturnsMovesNothing() throws {
        UserDefaults.standard.set(false, forKey: MacAppearance.bulletAfterHeadingKey)
        let enter = #selector(NSResponder.insertNewline(_:)), back = #selector(NSResponder.deleteBackward(_:))
        let post = "- **Ada** [@ada](https://x.com/ada) [19 Dec 2025](https://x.com/ada/status/2) [[X posts]]\n\n  > Small tools.\n"
        for (block, leave) in [("- last\n- ", enter), ("- last\n- ", back), ("- [ ] last\n- [ ] ", enter), ("1. last\n2. ", enter), ("Words", enter),
                               ("> quote\n> ", enter), ("## Low water", enter), (post, enter)] {
            for items in [3, 40] {
                let text = "# Harbour plan\n" + (1...items).map { "- item \($0)\n" }.joined() + block
                let page = try page(text, properties: 2, links: 3), view = page.text
                func place(_ step: String, in page: Page) throws -> (caret: NSRect, footer: CGFloat) {
                    wait(0.1)
                    XCTAssertEqual(page.text.selectedRange().location, (page.text.string as NSString).length, "\(step): the caret is at the end")
                    let caret = try XCTUnwrap(page.text.caretRect())
                    XCTAssertGreaterThan(caret.height, 14, "\(step): the caret's line has its height, on \(page.text.string.suffix(20).debugDescription)")
                    let footer = try XCTUnwrap(page.text.footer).frame.minY
                    XCTAssertGreaterThanOrEqual(footer, caret.maxY + MacTokens.space6 - 1, "\(step): the backlinks are under the caret")
                    return (caret, footer)
                }
                view.scrollToEndOfDocument(nil)
                view.doCommand(by: leave)
                let first = try place("out of \(block.debugDescription)", in: page)
                view.doCommand(by: enter)
                let empty = try place("the empty line", in: page), left = view.string.suffix(20).debugDescription
                XCTAssertGreaterThan(empty.caret.minY - first.caret.minY, 10, "Return is one line down: \(left)")
                view.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
                let typed = try place("a letter", in: page), note = view.string
                XCTAssertEqual(typed.caret.minY, empty.caret.minY, accuracy: 2, "the letter is where the caret was: \(left)")
                XCTAssertEqual(typed.footer, empty.footer, accuracy: 2, "what is under the note stays: \(left)")
                view.doCommand(by: back)
                let deleted = try place("the letter deleted", in: page)
                XCTAssertEqual(deleted.caret.minY, empty.caret.minY, accuracy: 2, "and so does the caret: \(left)")
                XCTAssertEqual(deleted.footer, empty.footer, accuracy: 2, left)
                // How much of the typing one Undo takes back is AppKit's choice.
                view.undoManager?.undo()
                wait(0.1)
                try expectStacked(page, "undone: \(left)")
                guard items == 3 else { continue }
                let again = try place("opened again", in: try self.page(note, properties: 2, links: 3))
                XCTAssertEqual(again.caret.minY, typed.caret.minY, accuracy: 2, "opened again: \(left)")
            }
        }
    }

    /// A number with one more digit sets every item of its list further in,
    /// also those over the screen: the page keeps its order, and the line
    /// being read stays, in Undo too. In a long list too, where the height of
    /// the first items stays a guess.
    func testOneMoreDigitKeepsTheLineBeingRead() throws {
        let rows = String(repeating: "Boats leave at high water. ", count: 8)
        for (count, item, after, isLong) in [(99, "item", 99, false), (99, "item", 60, false), (99, rows, 99, true), (999, "item", 999, true)] {
            let list = "# Harbour plan\n" + (1...count).map { "\($0). \(item)" }.joined(separator: "\n"), text = list as NSString
            let page = try page(list, properties: 2, links: 3), view = page.text, clip = try XCTUnwrap(view.enclosingScrollView?.contentView)
            let caret = NSRange(location: NSMaxRange(text.range(of: "\n\(after). " + item)), length: 0)
            view.setSelectedRange(caret)
            view.scrollRangeToVisible(caret)
            wait(0.3)
            let read = text.range(of: "\(after - 3). ")
            func place() throws -> CGFloat { try XCTUnwrap(view.firstRectForLine(read)).minY - clip.bounds.minY }
            /// Asking where a line stands can lay lines out, and give TextKit
            /// another height for those it guesses. The page follows in its
            /// next pass, before the screen is drawn: what counts is after it.
            func settle() {
                wait(0.1)
                _ = (view.firstRectForLine(read), view.caretRect())
                wait(0.1)
            }
            func check(_ step: String) throws {
                settle()
                XCTAssertEqual(try place(), before, accuracy: 1, "\(step): the line being read stays")
                // A long list is never laid out whole: only its end is asked for.
                guard isLong else { return try expectStacked(page, step) }
                let end = try XCTUnwrap(view.caretRect()).maxY, footer = try XCTUnwrap(view.footer).frame
                XCTAssertEqual(footer.minY, end + MacTokens.space6, accuracy: 16, "\(step): the backlinks are right under the text")
                XCTAssertGreaterThanOrEqual(view.frame.height, footer.maxY + MacTokens.space6 - 1, "\(step): the page scrolls to its end")
            }
            settle()
            let before = try place(), step = "\(count) of \(item.count) letters, after \(after)"
            view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            XCTAssertTrue(view.string.contains("\n\(count + 1). "), "\(step): the list counts on")
            try check(step)
            view.undoManager?.undo()
            XCTAssertEqual(view.string, list, "\(step), undone")
            try check(step + ", undone")
        }
    }

    /// A card that ends the note is the card it is with words under it: the
    /// same room under its last line, the empty last line out of it, and the
    /// backlinks as far below it as from any text.
    func testACardThatEndsTheNoteKeepsItsRoom() throws {
        let post = "- **Ada** [@ada](https://x.com/ada) [19 Dec 2025](https://x.com/ada/status/2) [[X posts]]\n\n  > Small tools."
        for block in [post, "> [!note] Title\n> Last words.", "```\nx\n```", "| a |\n|---|\n| b |"] {
            func card(_ after: String) throws -> (rect: CGRect, footer: CGFloat, caret: NSRect?) {
                let note = "# Harbour plan\n" + block
                let page = try page(note + after, properties: 2, links: 3), view = page.text
                view.setSelectedRange(NSRange(location: 0, length: 0))
                wait(0.1)
                // The last line the card draws on: a code block's closing fence is out of sight.
                let storage = try XCTUnwrap(view.textStorage), cards: [NSAttributedString.Key] = [.macBlock, .macTable]
                let drawn = try XCTUnwrap((0..<(note as NSString).length).last { index in
                    cards.contains { storage.attribute($0, at: index, effectiveRange: nil) != nil }
                })
                let last = (note as NSString).lineRange(for: NSRange(location: drawn, length: 0))
                let rect = try XCTUnwrap(view.firstRectForLine(last)), footer = try XCTUnwrap(view.footer).frame.minY
                guard after == "\n" else { return (rect, footer, nil) }
                view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
                wait(0.1)
                return (rect, footer, view.caretRect())
            }
            let inside = try card("\n\nafter"), last = try card(""), over = try card("\n")
            XCTAssertEqual(last.rect.height, inside.rect.height, accuracy: 1, "the note's last line: \(block)")
            XCTAssertEqual(last.footer, last.rect.maxY + MacTokens.space6, accuracy: 1, "the backlinks under it: \(block)")
            XCTAssertEqual(over.rect.height, inside.rect.height, accuracy: 1, "with an empty line under it: \(block)")
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(over.caret).minY, over.rect.maxY - 1, "the empty line is outside the card: \(block)")
        }
    }

    /// A note's empty last line, under every kind of block: the caret stands
    /// where the letter will, before it is typed and once it is deleted, and
    /// the letter is plain text.
    func testALetterOnTheLastLineStandsWhereTheCaretWas() throws {
        UserDefaults.standard.set(false, forKey: MacAppearance.bulletAfterHeadingKey)
        let post = "- **Ada** [@ada](https://x.com/ada) [19 Dec 2025](https://x.com/ada/status/2) [[X posts]]\n\n  > Small tools.\n"
        for block in ["", "First\nWords\n", "Words\n\n", "Words\n\n\n", "- last\n", "- last\n\n", "- last\n\n\n", "## High water\n", "> quote\n", "> quote\n\n", post,
                      "```\nx\n```\n", "| a |\n|---|\n| b |\n", "***\n"] {
            let page = try page("# Harbour plan\n" + block, properties: 2, links: 3), view = page.text
            func place() throws -> (caret: NSRect, footer: CGFloat) {
                wait(0.1)
                return (try XCTUnwrap(view.caretRect()), try XCTUnwrap(view.footer).frame.minY)
            }
            let empty = try place()
            view.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
            let typed = try place(), font = view.textStorage?.attribute(.font, at: view.selectedRange().location - 1, effectiveRange: nil) as? NSFont
            XCTAssertEqual(font, view.styler?.body, "plain text: \(block.debugDescription)")
            view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            let deleted = try place()
            for (step, now) in [("typed", typed), ("deleted", deleted)] {
                XCTAssertEqual(now.caret.minY, empty.caret.minY, accuracy: 1, "the caret, \(step): \(block.debugDescription)")
                XCTAssertEqual(now.caret.height, empty.caret.height, accuracy: 0.5, "its height, \(step): \(block.debugDescription)")
                XCTAssertEqual(now.footer, empty.footer, accuracy: 1, "the backlinks, \(step): \(block.debugDescription)")
            }
        }
    }

    /// The caret put on the room between two blocks opens it to a line, with
    /// the syntax hidden or shown: a letter typed there moves nothing.
    func testALetterBetweenTwoBlocksMovesNothing() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        for marks in MarkdownMarks.allCases {
            UserDefaults.standard.set(marks.rawValue, forKey: MacAppearance.marksKey)
            for (above, below) in [("abc\n", "\nabc"), ("abc\n", "\n\nabc"), ("- abc\n", "\n- abc"), ("- abc\n", "\n\nabc"), ("## abc\n", "\n> abc")] {
                let page = try page("Harbour\n\n" + above + below), view = page.text
                let context = "\(marks), \((above + "|" + below).debugDescription)"
                func place() throws -> (caret: NSRect, last: CGFloat) {
                    wait(0.1)
                    return (try XCTUnwrap(view.caretRect()), try XCTUnwrap(view.drawnLines().last).rect.minY)
                }
                view.setSelectedRange(NSRange(location: ("Harbour\n\n" + above as NSString).length, length: 0))
                let empty = try place()
                XCTAssertGreaterThan(empty.caret.height, 10, "a whole line: \(context)")
                view.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
                let typed = try place()
                view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
                let deleted = try place()
                for (step, now) in [("typed", typed), ("deleted", deleted)] {
                    XCTAssertEqual(now.caret.midY, empty.caret.midY, accuracy: 4, "the caret, \(step): \(context)")
                    XCTAssertEqual(now.last, empty.last, accuracy: 1, "the block under it, \(step): \(context)")
                }
            }
        }
    }

    /// The arrows go from block to block, in the same column, and stop on the
    /// empty lines alone.
    func testTheArrowsPassTheRoomBetweenBlocks() throws {
        let down = #selector(NSResponder.moveDown(_:)), up = #selector(NSResponder.moveUp(_:))
        let right = #selector(NSResponder.moveRight(_:)), left = #selector(NSResponder.moveLeft(_:))
        for (before, key, after) in [
            ("abc|def\n\nabcdef", down, "abcdef\n\nabc|def"), ("abcdef\n\nabc|def", up, "abc|def\n\nabcdef"),
            ("abc|\n\ndef", right, "abc\n\n|def"), ("abc\n\n|def", left, "abc|\n\ndef"),
            ("abc|\n\n\ndef", right, "abc\n\n|\ndef"), ("abc|\n\n", down, "abc\n\n|"),
            ("```\na|\n\nb\n```", right, "```\na\n|\nb\n```"),
        ] {
            let caret = (before as NSString).range(of: "|").location
            let view = try page(before.replacingOccurrences(of: "|", with: "")).text
            view.setSelectedRange(NSRange(location: caret, length: 0))
            view.doCommand(by: key)
            let marked = (view.string as NSString).replacingCharacters(in: NSRange(location: view.selectedRange().location, length: 0), with: "|")
            XCTAssertEqual(marked, after, "\(key) on \(before.debugDescription)")
        }
        // A shorter block on the way does not lose the column.
        let note = "abcdef\n\nab\n\nabcdef", view = try page(note).text
        view.setSelectedRange(NSRange(location: 5, length: 0))
        view.doCommand(by: down)
        XCTAssertEqual(view.selectedRange().location, 10, "the short block's end")
        view.doCommand(by: down)
        XCTAssertEqual(view.selectedRange().location, 17, "the column it came with")
        view.doCommand(by: up)
        view.doCommand(by: up)
        XCTAssertEqual(view.selectedRange().location, 5, "and back")
    }

    /// Up from under a line that wraps goes to its last row, at the column the
    /// caret had, and the caret is drawn there: that row's start is also the
    /// end of the one above it.
    func testUpGoesToTheLastRowOfALineThatWraps() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let words = Array(repeating: "Lanterns drift over the quiet harbour", count: 8).joined(separator: " ")
        for lead in ["", "- ", "- [ ] ", "> ", "> [!note] ", "> [!note] Harbour\n> "] {
            for (under, below) in [("\n", 1), ("\n\n", 2), ("\n\n\nTide", 2), ("\n\nTide and reef", 2), ("\n\nTide and reef", 11)] {
                let view = try page(lead + words + under).text, end = ((lead + words) as NSString).length
                let step = "\(lead.debugDescription), \(under.debugDescription) from \(below)"
                view.setSelectedRange(NSRange(location: end + below, length: 0))
                wait(0.1)
                let from = try XCTUnwrap(view.caretRect(), step)
                // An empty line that is drawn is a stop of its own.
                for _ in 0..<3 where view.selectedRange().location > end { view.doCommand(by: #selector(NSResponder.moveUp(_:))) }
                wait(0.1)
                let manager = try XCTUnwrap(view.textLayoutManager), content = try XCTUnwrap(manager.textContentManager)
                let line = (view.string as NSString).lineRange(for: NSRange(location: end, length: 0))
                let fragment = try XCTUnwrap(manager.textLayoutFragment(for: XCTUnwrap(content.location(content.documentRange.location, offsetBy: line.location))), step)
                // A note's empty last line is one more row of the line above it.
                let rows = fragment.textLineFragments.filter { line.location + $0.characterRange.location < end }
                let row = try XCTUnwrap(rows.last, step), start = line.location + row.characterRange.location
                XCTAssertGreaterThan(rows.count, 1, "the line wraps, \(step)")
                let caret = view.selectedRange().location, to = try XCTUnwrap(view.caretRect(), step)
                let origin = CGPoint(x: view.textContainerOrigin.x + fragment.layoutFragmentFrame.minX, y: view.textContainerOrigin.y + fragment.layoutFragmentFrame.minY)
                let drawn = row.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)
                let facts = "\(step): caret \(caret - start) from the last row's start, affinity \(view.selectionAffinity.rawValue), at \(to), row \(drawn), came from \(from)"
                XCTAssertGreaterThanOrEqual(caret, start, facts)
                if caret == start { XCTAssertEqual(view.selectionAffinity, .downstream, facts) }
                XCTAssertTrue((drawn.minY...drawn.maxY).contains(to.midY), facts)
                XCTAssertEqual(to.minX, max(from.minX, drawn.minX), accuracy: 12, "within a letter, \(facts)")
            }
        }
    }

    /// A marker is drawn as a dot, a box or a title, never as text: no arrow
    /// leaves the caret before it, where a letter would break the block.
    func testNoArrowStopsBeforeAMarkerOutOfSight() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        let down = #selector(NSResponder.moveDown(_:)), up = #selector(NSResponder.moveUp(_:))
        let right = #selector(NSResponder.moveRight(_:)), left = #selector(NSResponder.moveLeft(_:))
        let lineStart = #selector(NSResponder.moveToBeginningOfLine(_:)), top = #selector(NSResponder.moveToBeginningOfDocument(_:))
        func expect(_ before: String, _ keys: Selector..., gives after: String, line: UInt = #line) throws {
            let view = try page(before.replacingOccurrences(of: "|", with: "")).text
            view.setSelectedRange(NSRange(location: (before as NSString).range(of: "|").location, length: 0))
            for key in keys { view.doCommand(by: key) }
            view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertEqual(view.string, after, "\(keys) on \(before.debugDescription)", line: line)
        }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        for marker in ["- [ ] ", "- [x] ", "- ", "1. ", "## ", "> ", "> [!note] "] {
            try expect("|Tide\n\n\(marker)Tell Leo", down, gives: "Tide\n\n\(marker)xTell Leo")
            try expect("\(marker)Tell Leo\n\n|Tide", up, gives: "\(marker)xTell Leo\n\nTide")
            try expect("Tide|\n\n\(marker)Tell Leo", right, gives: "Tide\n\n\(marker)xTell Leo")
            try expect("Tide\n\n\(marker)|Tell Leo", left, gives: "Tidex\n\n\(marker)Tell Leo")
            try expect("Tide\n\n\(marker)Te|ll Leo", lineStart, lineStart, gives: "Tide\n\n\(marker)xTell Leo")
            try expect("\(marker)Te|ll Leo", left, left, left, gives: "\(marker)xTell Leo")
            try expect("\(marker)Tell Leo\n\nTi|de", top, gives: "\(marker)xTell Leo\n\nTide")
        }
        try expect("|Tide\n- Tell\n\t- Leo", down, down, gives: "Tide\n- Tell\n\t- xLeo")
        // In code a marker is only characters.
        try expect("```\n|a\n- b\n```", down, gives: "```\na\nx- b\n```")
        // With the syntax shown the marker is text too.
        UserDefaults.standard.set(MarkdownMarks.show.rawValue, forKey: MacAppearance.marksKey)
        try expect("Tide\n\n- [ ] Te|ll Leo", lineStart, gives: "Tide\n\nx- [ ] Tell Leo")
    }

    /// Left and right go on from the first word after a marker out of sight, a
    /// letter or a word at a time, on the note's first line as on any other.
    func testLeftAndRightGoOnFromTheFirstWord() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let right = #selector(NSResponder.moveRight(_:)), left = #selector(NSResponder.moveLeft(_:))
        let wordRight = #selector(NSResponder.moveWordRight(_:)), wordLeft = #selector(NSResponder.moveWordLeft(_:))
        let lineStart = #selector(NSResponder.moveToLeftEndOfLine(_:))
        /// Where each walk from `lead`'s end leaves the caret, counted from there.
        func expect(_ lead: String, _ words: String, _ walks: [([Selector], Int)], line: UInt = #line) throws {
            let view = try page(lead + words).text, first = (lead as NSString).length
            for (keys, place) in walks {
                view.setSelectedRange(NSRange(location: first, length: 0))
                for key in keys { view.doCommand(by: key) }
                XCTAssertEqual(view.selectedRange(), NSRange(location: first + place, length: 0), "\(keys) from \(lead.debugDescription)", line: line)
            }
        }
        for marker in ["- ", "- [ ] ", "12. ", "\t- ", "> ", "> [!note] ", "## "] {
            for above in ["", "Tide\n\n"] {
                let lineBack = above.isEmpty ? 0 : -2 - (marker as NSString).length, wordBack = above.isEmpty ? 0 : lineBack - 4
                try expect(above + marker, "Tell Leo", [
                    ([right], 1), ([right, right, right], 3), ([right, left], 0), ([right, right, lineStart, right], 1),
                    ([wordRight], 4), ([wordRight, wordRight], 8), ([wordRight, wordLeft], 0),
                    ([left], lineBack), ([wordLeft], wordBack),
                ])
            }
        }
        // One letter is a word, and a drawn letter is one step however it is written.
        try expect("- ", "A buoy", [([wordRight], 1)])
        try expect("- ", "\u{1F469}\u{200D}\u{1F680} crew", [([right], 5)])
        // An item with no words yet: on to the next line's, or nowhere.
        try expect("- ", "\n- Leo", [([right], 3)])
        try expect("Tide\n- ", "", [([right], 0), ([wordRight], 0)])
        // From right to left the words go on to the left.
        try expect("Tide\n- ", "\u{5E9}\u{5DC}\u{5D5}\u{5DD}", [([left], 1), ([right], -3)])
        // The word above, past the marker of its own line.
        try expect("- Tide\n- ", "Leo", [([left], -3), ([wordLeft], -7)])
        try expect("Tide\n1. \n- ", "Leo", [([wordLeft], -3)])
        // A word deleted forward from there is the first one, the marker stays.
        for lead in ["- ", "- [ ] "] {
            let view = try page(lead + "Tell Leo").text
            view.setSelectedRange(NSRange(location: (lead as NSString).length, length: 0))
            view.doCommand(by: #selector(NSResponder.deleteWordForward(_:)))
            XCTAssertEqual(view.string, lead + " Leo", lead.debugDescription)
        }
    }

    /// Every kind of line opened, held and ended by every kind of mark: each
    /// press moves the caret one letter that can be seen, to the same places
    /// from both sides, and a letter typed there never breaks a mark.
    func testTheArrowsGoOverMarksOutOfSight() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let marks = [("", ""), ("#", ""), ("**", "**"), ("*", "*"), ("_", "_"), ("***", "***"), ("~~", "~~"), ("==", "=="), ("`", "`"),
                     ("[[", "]]"), ("[[Quay ledger|", "]]"), ("[", "](https://kore.example/quay)"), ("**[[", "]]**")]
        /// A note with `marker` before each line, and the caret's places in it.
        func note(_ above: String, _ marker: (Int) -> String) -> (text: String, places: [Int]) {
            var text = above, places: [Int] = []
            for (open, close) in marks {
                for (before, after) in [("", " watch"), ("By ", " watch"), ("By ", "")] {
                    if !text.isEmpty { text += "\n" }
                    text += marker(places.count)
                    places.append((text as NSString).length)
                    for letter in before { text.append(letter); places.append((text as NSString).length) }
                    text += open
                    if open == "#" { places.append((text as NSString).length) }
                    for letter in "Dawn" { text.append(letter); places.append((text as NSString).length) }
                    text += close
                    places[places.count - 1] = (text as NSString).length
                    for letter in after { text.append(letter); places.append((text as NSString).length) }
                }
            }
            return (text, places)
        }
        func walk(_ view: MacNoteTextView, _ key: Selector, _ places: [Int], _ text: String) {
            view.setSelectedRange(NSRange(location: places[0], length: 0))
            for (from, place) in zip(places, places.dropFirst()) {
                view.doCommand(by: key)
                guard view.selectedRange() == NSRange(location: place, length: 0) else {
                    let line = (text as NSString).substring(with: (text as NSString).lineRange(for: NSRange(location: from, length: 0)))
                    return XCTFail("\(key) from \(from) goes to \(view.selectedRange()), not \(place), in \(line.debugDescription)")
                }
            }
            XCTAssertEqual(view.string, text)
        }
        let right = #selector(NSResponder.moveRight(_:)), left = #selector(NSResponder.moveLeft(_:))
        let leads: [(String, (Int) -> String)] = [("", { _ in "- " }), ("", { _ in "- [ ] " }), ("", { _ in "> " }), ("", { _ in "## " }), ("", { _ in "" }), ("- Tide", { _ in "\t- " })]
        for (above, marker) in leads {
            let (text, places) = note(above, marker), view = try page(text).text
            walk(view, right, places, text)
            walk(view, left, places.reversed(), text)
        }
        // Numbered lines alone, in their own order.
        for (open, close) in marks where open != "#" {
            let text = "1. " + open + "Dawn" + close + " watch", view = try page(text).text, words = 3 + (open as NSString).length
            walk(view, right, [3, words + 1, words + 2], text)
        }
        // Typed at every place of the list, and taken back: never between a mark and its words.
        let (text, places) = note("", { _ in "- " }), view = try page(text).text
        for place in places {
            view.setSelectedRange(NSRange(location: place, length: 0))
            view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertEqual(view.string, (text as NSString).replacingCharacters(in: NSRange(location: place, length: 0), with: "x"))
            view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            XCTAssertEqual(view.string, text, "typed and taken back at \(place)")
        }
    }

    /// Marks that can be seen are letters like any other, and a word still
    /// being composed is never taken from where it is written.
    func testTheCaretKeepsItsPlaceAmongMarksInSight() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        let right = #selector(NSResponder.moveRight(_:)), left = #selector(NSResponder.moveLeft(_:))
        for marks in [MarkdownMarks.show, .hybrid] {
            UserDefaults.standard.set(marks.rawValue, forKey: MacAppearance.marksKey)
            let text = "By **Dawn** and [[Reef]] watch", view = try page(text).text, end = (text as NSString).length
            for (key, places) in [(right, Array(0...end)), (left, Array((0...end).reversed()))] {
                view.setSelectedRange(NSRange(location: places[0], length: 0))
                for place in places.dropFirst() {
                    view.doCommand(by: key)
                    XCTAssertEqual(view.selectedRange(), NSRange(location: place, length: 0), "\(marks), \(key)")
                }
            }
        }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let nowhere = NSRange(location: NSNotFound, length: 0)
        // Before the bold, after its first letter, at its end and after a link.
        for (text, place) in [("- **Dawn** watch", 2), ("- **Dawn** watch", 5), ("- **Dawn** watch", 8), ("- [[Dawn]] watch", 10)] {
            let view = try page(text).text
            func written(_ word: String) -> String { (text as NSString).replacingCharacters(in: NSRange(location: place, length: 0), with: word) }
            view.setSelectedRange(NSRange(location: place, length: 0))
            for word in ["に", "にほ"] {
                view.setMarkedText(word, selectedRange: NSRange(location: word.count, length: 0), replacementRange: nowhere)
                XCTAssertEqual(view.string, written(word))
                XCTAssertEqual(view.selectedRange(), NSRange(location: place + word.count, length: 0), "composing at \(place) of \(text.debugDescription)")
            }
            view.insertText("日本", replacementRange: nowhere)
            XCTAssertEqual(view.string, written("日本"))
            XCTAssertEqual(view.selectedRange(), NSRange(location: place + 2, length: 0))
        }
    }

    /// By word the marks are passed too, and a link's address is no word.
    func testWordsPassMarksOutOfSight() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let right = #selector(NSResponder.moveWordRight(_:)), left = #selector(NSResponder.moveWordLeft(_:))
        for (open, close) in [("**", "**"), ("_", "_"), ("[[Quay ledger|", "]]"), ("[", "](https://kore.example/quay)")] {
            let text = "- " + open + "Dawn" + close + " watch\n- Reef", view = try page(text).text
            let end = 2 + ((open + "Dawn" + close) as NSString).length
            for (from, key, place) in [(2, right, end), (end, right, end + 6), (end + 6, left, end + 1), (end + 1, left, 2)] {
                view.setSelectedRange(NSRange(location: from, length: 0))
                view.doCommand(by: key)
                XCTAssertEqual(view.selectedRange(), NSRange(location: place, length: 0), "\(key) from \(from) in \(text.debugDescription)")
            }
            XCTAssertEqual(view.string, text)
        }
        // At a line's end the next press goes on to the line below, past its id too.
        for tail in ["", " ^b1c2"] {
            let text = "- **Dawn**" + tail + "\n- Leo", view = try page(text).text
            for (key, place) in [(#selector(NSResponder.moveRight(_:)), (text as NSString).range(of: "Leo").location), (right, (text as NSString).length)] {
                view.setSelectedRange(NSRange(location: 10, length: 0))
                view.doCommand(by: key)
                XCTAssertEqual(view.selectedRange().location, place, "\(key) in \(text.debugDescription)")
            }
        }
        // A bold word from right to left, and one in a table's cell: every press goes on.
        for (text, last) in [("Say **שלום** now", 16), ("| Tide | Reef |\n| --- | --- |\n| **Dawn** | Leo |", 46)] {
            let view = try page(text).text, first = (text as NSString).range(of: "**").location
            view.setSelectedRange(NSRange(location: first, length: 0))
            for _ in 0..<20 where view.selectedRange().location < last {
                let from = view.selectedRange().location
                view.doCommand(by: #selector(NSResponder.moveRight(_:)))
                XCTAssertGreaterThan(view.selectedRange().location, from, text.debugDescription)
            }
            XCTAssertGreaterThanOrEqual(view.selectedRange().location, last, text.debugDescription)
        }
    }

    /// From the end of a cell the arrows go to the next one, an empty one too,
    /// and out of the table at its ends; back the same way.
    func testTheArrowsGoFromCellToCell() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let right = #selector(NSResponder.moveRight(_:)), left = #selector(NSResponder.moveLeft(_:))
        let wordRight = #selector(NSResponder.moveWordRight(_:)), wordLeft = #selector(NSResponder.moveWordLeft(_:))
        for word in ["Leo", "**Leo**", "[[Leo]]"] {
            let text = "By\n\n| Ed | Reef |\n| --- | --- |\n| \(word) |  |\n| \(word) | Io |\n\nEnd", note = text as NSString
            let view = try page(text).text, first = note.range(of: word), second = note.range(of: word, options: .backwards)
            // Every place the caret has, from the end of the line above to the start of the one below.
            var places = [2, 6, 7, 8, 11, 12, 13, 14, 15]
            for row in [first, second] {
                let letters = note.range(of: "Leo", range: row).location
                places += [row.location, letters + 1, letters + 2, NSMaxRange(row)]
                places += row == first ? [NSMaxRange(row) + 3] : [0, 1, 2].map { note.range(of: "Io").location + $0 }
            }
            places.append(note.range(of: "End").location)
            for (key, walk) in [(right, places), (left, places.reversed())] {
                // Into the table from a line beside it is AppKit's step: the walk starts in it.
                view.setSelectedRange(NSRange(location: walk[1], length: 0))
                var gone = [walk[1]]
                for _ in 2..<walk.count {
                    view.doCommand(by: key)
                    gone.append(view.selectedRange().location)
                }
                XCTAssertEqual(gone, Array(walk.dropFirst()), "\(key) in \(text.debugDescription)")
            }
            // From beside a pipe a key takes the letter seen.
            for (from, key, place) in [(NSMaxRange(second) + 2, right, note.range(of: "Io").location + 1),
                                       (8, wordRight, 15), (11, wordLeft, 6)] {
                view.setSelectedRange(NSRange(location: from, length: 0))
                view.doCommand(by: key)
                XCTAssertEqual(view.selectedRange(), NSRange(location: place, length: 0), "\(key) from \(from) in \(text.debugDescription)")
            }
            XCTAssertEqual(view.string, text)
            // A table that is the whole note: the caret stays in its last cell, and in its first.
            let whole = "| Ed | Reef |\n| --- | --- |\n| Io | \(word) |", table = try page(whole).text
            for (key, place) in [(right, (whole as NSString).length - 2), (wordRight, (whole as NSString).length - 2), (left, 2), (wordLeft, 2)] {
                table.setSelectedRange(NSRange(location: place, length: 0))
                for _ in 0..<3 {
                    table.doCommand(by: key)
                    XCTAssertEqual(table.selectedRange(), NSRange(location: place, length: 0), "\(key) in \(whole.debugDescription)")
                }
            }
        }
    }

    /// Hebrew in a cell, a line's id after the last one, a picture under the
    /// table and a drawing above it.
    func testTheArrowsLeaveATableForWhatIsBesideIt() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let right = #selector(NSResponder.moveRight(_:)), left = #selector(NSResponder.moveLeft(_:))
        let row = "| שלום | Leo | ^b1c2\n", head = "| Ed | Reef |\n| --- | --- |\n", picture = "![[a.png]]", drawing = "```mermaid\ngraph TD\n```\n"
        for (text, from, key, gone) in [
            (head + row + "\nEnd", 30, right, [31, 32, 33, 34, 37, 38, 39, 40, 50].map { NSRange(location: $0, length: 0) }),
            (head + row + picture, 40, right, [NSRange(location: 49, length: 10)]),
            // The drawing is taken whole, as the picture is.
            (drawing + head, 26, left, [NSRange(location: 0, length: 24)]),
        ] {
            let view = try page(text).text
            view.setSelectedRange(NSRange(location: from, length: 0))
            for place in gone {
                view.doCommand(by: key)
                XCTAssertEqual(view.selectedRange(), place, "\(key) in \(text.debugDescription)")
            }
            XCTAssertEqual(view.string, text)
        }
    }

    /// What a key deletes is the letter seen beside the caret, never half a
    /// mark, and marks with no letter left go with the last one.
    func testDeletesTakeTheLetterSeen() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let back = #selector(NSResponder.deleteBackward(_:)), forward = #selector(NSResponder.deleteForward(_:))
        let wordBack = #selector(NSResponder.deleteWordBackward(_:)), wordForward = #selector(NSResponder.deleteWordForward(_:))
        let enter = #selector(NSResponder.insertNewline(_:)), shiftWord = #selector(NSResponder.moveWordRightAndModifySelection(_:))
        for (open, close) in [("**", "**"), ("_", "_"), ("[[Quay ledger|", "]]"), ("[", "](https://kore.example/quay)")] {
            let item = "- " + open + "Dawn" + close, text = item + " watch", end = (item as NSString).length
            for (from, keys, left) in [
                (end, [back], text.replacingOccurrences(of: "Dawn", with: "Daw")), (2, [forward], text.replacingOccurrences(of: "Dawn", with: "awn")),
                (end, [forward], item + "watch"), (end, [back, back, back, back], "-  watch"),
                (end, [wordBack], "-  watch"), (2, [wordForward], "-  watch"), (2, [shiftWord, back], "-  watch"),
            ] as [(Int, [Selector], String)] {
                let view = try page(text).text
                view.setSelectedRange(NSRange(location: from, length: 0))
                for key in keys { view.doCommand(by: key) }
                XCTAssertEqual(view.string, left, "\(keys) at \(from) of \(text.debugDescription)")
            }
            // From beside the next word, and with a part of the marked words left.
            for (words, from, key, left) in [
                ("Dawn", "watch", wordBack, "By watch"), ("Dawn", " ", wordForward, "By watch"),
                ("By Dawn", "watch", wordBack, "By \(open)By\(close) watch"), ("Dawn reef", " ", wordForward, "By \(open)reef\(close) watch"),
            ] {
                let text = "By " + open + words + close + " watch", view = try page(text).text
                view.setSelectedRange(NSRange(location: (text as NSString).range(of: from).location, length: 0))
                view.doCommand(by: key)
                XCTAssertEqual(view.string, left, "\(key) before \(from.debugDescription) in \(text.debugDescription)")
            }
            // At the edge of the marked words the space goes outside them too.
            for (from, key, left) in [("Dawn", wordForward, "By  \(open)reef\(close) watch"), (" watch", wordBack, "By \(open)Dawn\(close)  watch")] {
                let text = "By " + open + "Dawn reef" + close + " watch", view = try page(text).text
                view.setSelectedRange(NSRange(location: from == "Dawn" ? 3 : (text as NSString).range(of: from).location, length: 0))
                view.doCommand(by: key)
                XCTAssertEqual(view.string, left, "\(key) before \(from.debugDescription) in \(text.debugDescription)")
            }
            // Cut and Edit > Delete, with a selection that holds only the mark that closes.
            for remove in [{ $0.cut(nil) }, { $0.delete(nil) }] as [(MacNoteTextView) -> Void] {
                let view = try page(text).text, board = NSPasteboard.withUniqueName()
                defer { board.releaseGlobally() }
                view.clipboard = board
                view.setSelectedRange(NSRange(location: 2 + (open as NSString).length, length: 4 + (close as NSString).length))
                remove(view)
                XCTAssertEqual(view.string, "-  watch", text.debugDescription)
            }
            // Return and Shift-Return right after a Backspace leave the pair whole.
            for key in [enter, #selector(NSResponder.insertLineBreak(_:))] {
                let view = try page(text).text
                view.setSelectedRange(NSRange(location: end, length: 0))
                view.doCommand(by: back)
                view.doCommand(by: key)
                XCTAssertTrue(view.string.hasPrefix("- " + open + "Daw" + close + "\n"), "\(key) in \(view.string.debugDescription)")
            }
        }
    }

    /// Two bolds with nothing left between them are one; two links never are.
    func testMarksWithNothingBetweenThemAreOne() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        for (text, left) in [("**Dawn**x**reef**", "**Dawnreef**"), ("==Dawn==x==reef==", "==Dawnreef=="), ("[[Dawn]]x[[Reef]]", "[[Dawn]][[Reef]]"), ("**Dawn**x_reef_", "**Dawn**_reef_")] {
            let view = try page(text).text
            view.setSelectedRange(NSRange(location: NSMaxRange((text as NSString).range(of: "x")), length: 0))
            view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            XCTAssertEqual(view.string, left, text)
        }
    }

    /// Shift goes over the marks with the letters beside them, and leaves
    /// nothing selected when only marks are left between the two ends.
    func testShiftGoesOverMarksOutOfSight() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let shiftRight = #selector(NSResponder.moveRightAndModifySelection(_:)), shiftLeft = #selector(NSResponder.moveLeftAndModifySelection(_:))
        let wordRight = #selector(NSResponder.moveWordRightAndModifySelection(_:)), wordLeft = #selector(NSResponder.moveWordLeftAndModifySelection(_:))
        for (open, close) in [("**", "**"), ("[[", "]]"), ("[", "](https://kore.example/quay)")] {
            for lead in ["- ", "By "] {
                let note = lead + open + "Dawn" + close + " watch", view = try page(note).text
                let first = (lead as NSString).length, words = first + (open as NSString).length, end = words + 4 + (close as NSString).length
                func expect(_ start: Int, _ keys: [Selector], _ ends: Range<Int>, line: UInt = #line) {
                    view.setSelectedRange(NSRange(location: start, length: 0))
                    for key in keys { view.doCommand(by: key) }
                    XCTAssertEqual(view.selectedRange(), NSRange(ends), "\(keys) in \(note.debugDescription)", line: line)
                }
                expect(first, [shiftRight], words..<(words + 1))
                expect(first, [shiftRight, shiftRight, shiftLeft], words..<(words + 1))
                expect(first, [shiftRight, shiftLeft], first..<first)
                expect(first, [wordRight], words..<(words + 4))
                expect(first, [wordRight, wordLeft], first..<first)
                // Past the word both marks come along, and back they are left again.
                expect(first, [wordRight, shiftRight], first..<(end + 1))
                expect(first, [wordRight, shiftRight, shiftLeft], words..<(words + 4))
                expect(end + 1, [shiftLeft, shiftLeft], (words + 3)..<(end + 1))
                expect(end + 1, [shiftLeft, shiftLeft, shiftRight], end..<(end + 1))
                expect(end + 1, [shiftLeft, wordLeft], first..<(end + 1))
                expect(end, [shiftLeft, shiftRight], end..<end)
            }
        }
        // In a table's cell the selection goes on past the bold too.
        let table = "| Tide | Reef |\n| --- | --- |\n| **Dawn** | Leo |", view = try page(table).text
        view.setSelectedRange(NSRange(location: (table as NSString).range(of: "**").location, length: 0))
        for key in [wordRight, shiftRight] {
            let before = view.selectedRange().length
            view.doCommand(by: key)
            XCTAssertGreaterThan(view.selectedRange().length, before, "\(key)")
        }
    }

    /// Shift moves one end by the same steps, never into a marker out of sight,
    /// and leaves the other where it was, also when the way turns. A step into
    /// another block takes both whole, as from any line (`snappedToBlocks`).
    func testShiftExtendsFromTheFirstWord() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let left = #selector(NSResponder.moveLeft(_:)), right = #selector(NSResponder.moveRight(_:))
        let shiftRight = #selector(NSResponder.moveRightAndModifySelection(_:)), shiftLeft = #selector(NSResponder.moveLeftAndModifySelection(_:))
        let wordRight = #selector(NSResponder.moveWordRightAndModifySelection(_:)), wordLeft = #selector(NSResponder.moveWordLeftAndModifySelection(_:))
        let shiftUp = #selector(NSResponder.moveUpAndModifySelection(_:)), shiftDown = #selector(NSResponder.moveDownAndModifySelection(_:))
        /// The two ends each walk from `lead`'s end leaves selected, counted from there.
        func expect(_ lead: String, _ words: String, _ walks: [([Selector], Range<Int>)], line: UInt = #line) throws {
            let view = try page(lead + words).text, first = (lead as NSString).length
            for (keys, ends) in walks {
                view.setSelectedRange(NSRange(location: first, length: 0))
                for key in keys { view.doCommand(by: key) }
                XCTAssertEqual(view.selectedRange(), NSRange(location: first + ends.lowerBound, length: ends.count), "\(keys) from \(lead.debugDescription)", line: line)
            }
        }
        for lead in ["- ", "- [ ] ", "Tide\n- [ ] "] {
            try expect(lead, "Tell Leo", [
                ([shiftRight, shiftRight], 0..<2), ([shiftRight, shiftRight, shiftLeft], 0..<1), ([shiftRight, shiftLeft], 0..<0),
                ([right, shiftLeft], 0..<1), ([right, shiftLeft, shiftRight], 1..<1),
                ([wordRight, wordLeft], 0..<0), ([wordRight, shiftLeft], 0..<3),
            ])
        }
        for marker in ["12. ", "\t- ", "> ", "> [!note] ", "## "] {
            try expect("Tide\n" + marker, "Tell Leo", [([shiftRight], 0..<1), ([right, shiftLeft], 0..<1), ([wordRight], 0..<4)])
        }
        // On the note's first line there is nowhere to go back to.
        try expect("- ", "Tell Leo", [
            ([shiftLeft], 0..<0), ([wordLeft], 0..<0), ([right, shiftLeft, shiftLeft], 0..<1), ([right, right, shiftUp], 0..<2), ([right, right, shiftUp, shiftRight], 1..<2),
        ])
        // The line above is in the same block: a selection of text goes there and back.
        for (above, marker) in [("Tide\n", "\t- "), ("- Tide\n", "\t- [ ] ")] {
            let end = -1 - (marker as NSString).length
            try expect(above + marker, "Tell Leo", [
                ([shiftLeft], end..<0), ([shiftLeft, shiftLeft], (end - 1)..<0), ([shiftLeft, shiftRight], 0..<0), ([right, shiftLeft, shiftLeft], end..<1),
                ([wordLeft], (end - 4)..<0), ([shiftLeft, wordRight], 0..<0), ([shiftUp, shiftDown], 0..<0),
                ([left, shiftRight], end..<0), ([left, shiftRight, shiftRight], end..<1), ([left, shiftRight, shiftLeft], end..<end),
            ])
        }
        try expect("- [ ] ", "Tell Leo\n\t- Buoy", [([shiftDown], 0..<12), ([shiftRight, shiftLeft, shiftDown], 0..<12)])
        // The end that stays is the text's own end, and is crossed from the left.
        try expect("Tide\n\t- ", "Buoy", [([right, right, right, right, shiftLeft, shiftLeft, shiftLeft, shiftLeft, shiftLeft, shiftRight, shiftDown], 4..<4)])
        try expect("- ", "Tell Leo", [([right, right, wordLeft, wordRight], 2..<2), ([right, right, wordLeft, wordRight, wordRight], 2..<4)])
        // The line between two blocks is out of sight, and never selected alone.
        try expect("Tide\n\n- ", "Leo", [([shiftLeft], -8..<3), ([left, shiftRight], -8..<3)])
        // Two blocks of three: both whole, and never the third.
        try expect("- Tide\n- ", "Leo\n- Buoy", [([shiftLeft], -9..<4), ([wordLeft], -9..<4), ([right, shiftUp], -9..<4), ([left, left, shiftDown], -9..<4), ([left, wordRight], -9..<4)])
        // A drawn letter is one step; from right to left the words go on to the left.
        try expect("- ", "\u{1F469}\u{200D}\u{1F680} crew", [([shiftRight], 0..<5)])
        try expect("Tide\n- ", "\u{5E9}\u{5DC}\u{5D5}\u{5DD}", [([shiftLeft], 0..<1), ([shiftRight], -7..<4)])
    }

    /// A task or a heading opened from a search or a link takes the letters in its words.
    func testALineShownFromElsewhereTakesTheLettersInItsWords() throws {
        for line in ["- [ ] Tell Leo", "## Tell Leo", "Tell Leo"] {
            let page = try page("Tide\n\n" + line), view = page.text
            try XCTUnwrap(view.session).reveal(6)
            view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertEqual(view.string, "Tide\n\n" + line.replacingOccurrences(of: "Tell", with: "xTell"))
        }
    }

    /// Shift-Tab keeps the words that were selected, no more, wherever in the
    /// line's indentation the selection began.
    func testShiftTabKeepsTheSelectedWords() throws {
        for (before, after) in [
            ("[\t\t- ]", "[\t- ]"), ("- a\n[\t- b]", "- a\n[- b]"), ("- a\n[  - b]", "- a\n[- b]"),
            ("- a\n\t[- b]", "- a\n[- b]"), ("- a\n\t- [b]", "- a\n- [b]"), ("- a\n[\t]- b", "- a\n[]- b"),
            ("- a\n[\t- b]\n- c", "- a\n[- b]\n- c"), ("- a\n[\t- b\n\t- c]", "- a\n[- b\n- c]"),
        ] {
            let start = (before as NSString).range(of: "[").location, end = (before as NSString).range(of: "]").location - 1
            let view = try page(before.filter { $0 != "[" && $0 != "]" }).text
            view.setSelectedRange(NSRange(location: start, length: end - start))
            view.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
            let marked = NSMutableString(string: view.string), selection = view.selectedRange()
            XCTAssertLessThanOrEqual(NSMaxRange(selection), marked.length, before.debugDescription)
            marked.insert("]", at: min(NSMaxRange(selection), marked.length))
            marked.insert("[", at: selection.location)
            XCTAssertEqual(marked as String, after, before.debugDescription)
        }
    }

    /// A table's `|---|` row is out of sight: the arrows go over it in their
    /// column, and a caret put there, as by typing it, opens it to a full line.
    func testTheArrowsPassTheHiddenRowOfATable() throws {
        let note = "| ab | cd |\n|---|---|\n| ef | gh |", view = try page(note).text
        func caret(_ from: Int, _ key: Selector) -> Int {
            view.setSelectedRange(NSRange(location: from, length: 0))
            view.doCommand(by: key)
            return view.selectedRange().location
        }
        XCTAssertEqual(caret(11, #selector(NSResponder.moveRight(_:))), 24, "right, to the first words under it")
        XCTAssertEqual(caret(24, #selector(NSResponder.moveLeft(_:))), 9, "left, back to the header's last words")
        XCTAssertTrue((23...27).contains(caret(4, #selector(NSResponder.moveDown(_:)))), "down, in the first column")
        for (from, cell) in [(24, 1...5), (26, 1...5), (30, 6...10)] {
            let up = caret(from, #selector(NSResponder.moveUp(_:)))
            XCTAssertTrue(cell.contains(up), "up from \(from), in the same column: \(up)")
        }
        view.setSelectedRange(NSRange(location: 16, length: 0))
        wait(0.1)
        XCTAssertGreaterThan(try XCTUnwrap(view.caretRect()).height, 14, "the row opens for the caret")
    }

    /// From a code block the note opens with down to the empty line under it:
    /// the caret stands where the letter will.
    func testTheCaretLeavesACodeBlockToTheLineUnderIt() throws {
        let view = try page("```\nx\n```\n").text, end = (view.string as NSString).length
        func place(_ step: String) throws -> NSRect {
            wait(0.1)
            let caret = try XCTUnwrap(view.caretRect()), manager = try XCTUnwrap(view.textLayoutManager)
            var lines = ""
            manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
                let words = (fragment.textElement as? NSTextParagraph)?.attributedString
                let style = words?.length == 0 ? nil : words?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
                lines += "\(words?.string.debugDescription ?? "-") \(fragment.layoutFragmentFrame.minY) + \(fragment.layoutFragmentFrame.height), lines \(fragment.textLineFragments.map(\.typographicBounds.maxY)), after \(style?.paragraphSpacing ?? -1)\n"
                return true
            }
            print("under code, \(step): caret \(caret), origin \(view.textContainerOrigin.y)\n\(lines)")
            return caret
        }
        for from in [end, 4, 0] {
            view.setSelectedRange(NSRange(location: from, length: 0))
            wait(0.1)
            view.setSelectedRange(NSRange(location: end, length: 0))
            let empty = try place("the caret from \(from)")
            view.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
            let typed = try place("a letter")
            view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            let deleted = try place("the letter deleted")
            XCTAssertEqual(typed.minY, empty.minY, accuracy: 1, "a letter, the caret from \(from)")
            XCTAssertEqual(deleted.minY, empty.minY, accuracy: 1, "the letter deleted, the caret from \(from)")
        }
    }

    /// A real click anywhere from one block to the next, the hair-thin break
    /// included, lands on their words and moves neither.
    func testAClickBetweenTwoBlocksMovesNothing() throws {
        for note in ["abcdef\n\nghijkl", "- abc\n\n- def", "## abc\n\n> def"] {
            let view = try page(note).text, at = (note as NSString).range(of: "\n\n").location + 1
            func tops() throws -> [CGFloat] { try view.drawnLines().map(\.rect).filter { $0.height > 1 }.map(\.minY) }
            view.setSelectedRange(NSRange(location: 0, length: 0))
            wait(0.1)
            let before = try tops(), rows = try view.drawnLines().map(\.rect)
            let manager = try XCTUnwrap(view.textLayoutManager), content = try XCTUnwrap(manager.textContentManager)
            let gap = try XCTUnwrap(manager.textLayoutFragment(for: XCTUnwrap(content.location(content.documentRange.location, offsetBy: at)))).layoutFragmentFrame
            XCTAssertEqual(before.count, 2, "two lines of words show: \(note.debugDescription)")
            let thin = view.textContainerOrigin.y + gap.minY
            let first = try XCTUnwrap(rows.first), last = try XCTUnwrap(rows.last)
            for y in [thin, thin + gap.height / 2] + stride(from: first.midY, through: last.midY, by: 1) {
                view.setSelectedRange(NSRange(location: 0, length: 0))
                func event(_ type: NSEvent.EventType) throws -> NSEvent {
                    try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(NSPoint(x: view.textContainerOrigin.x + 40, y: y), to: nil), modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                }
                // AppKit follows the press until this release.
                NSApp.postEvent(try event(.leftMouseUp), atStart: true)
                view.mouseDown(with: try event(.leftMouseDown))
                wait(0.02)
                let context = "a click at \(y), the break at \(thin), \(note.debugDescription)"
                XCTAssertNotEqual(view.selectedRange().location, at, context)
                XCTAssertEqual(try tops(), before, context)
            }
            // A caret already there keeps its line.
            view.setSelectedRange(NSRange(location: at, length: 0))
            XCTAssertEqual(view.pressed(view.selectedRange()).location, at)
            view.setSelectedRange(NSRange(location: 0, length: 0))
            XCTAssertEqual(view.pressed(NSRange(location: at, length: 0)).location, at - 1)
        }
    }

    /// The keys around an empty line, and the text each leaves in the file.
    func testTheKeysAroundAnEmptyLine() throws {
        UserDefaults.standard.set(false, forKey: MacAppearance.bulletAfterHeadingKey)
        let enter = #selector(NSResponder.insertNewline(_:)), back = #selector(NSResponder.deleteBackward(_:))
        let wordBack = #selector(NSResponder.deleteWordBackward(_:))
        for (before, key, after) in [
            ("a|\nb", enter, "a\n\n|\nb"), ("a|\n\nb", enter, "a\n\n|\nb"), ("a\n\n|", enter, "a\n\n\n|"), ("a\n|", enter, "a\n\n\n|"),
            ("- a\n- |\n- b", enter, "- a\n\n|\n- b"), ("- a\n- |", back, "- a\n\n|"), ("```\na|\nb\n```", enter, "```\na\n|\nb\n```"), ("~~~\na|\nb\n~~~", enter, "~~~\na\n|\nb\n~~~"),
            ("a\n\nM|\n\nb", back, "a\n\n|\nb"), ("a\n\nMast|\n\nb", wordBack, "a\n\n|\nb"), ("a\n\n|\nb", back, "a|\n\nb"),
        ] {
            let caret = (before as NSString).range(of: "|").location
            let page = try page(before.replacingOccurrences(of: "|", with: "")), view = page.text
            view.setSelectedRange(NSRange(location: caret, length: 0))
            view.doCommand(by: key)
            let marked = (view.string as NSString).replacingCharacters(in: NSRange(location: view.selectedRange().location, length: 0), with: "|")
            XCTAssertEqual(marked, after, "\(key) on \(before.debugDescription)")
        }
        let page = try page("a\n\n\nb"), view = page.text
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(view.string, "a\n\nM\n\nb", "a blank line keeps the words apart from the block under them")
        view.type("a\n\n\n\nb", in: NSRange(location: 0, length: (view.string as NSString).length), caret: 3)
        view.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(view.string, "a\n\nM\n\n\nb", "the empty line under it stays")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 4, length: 0))
        for (typed, after) in [("+ b", "- a\n+ [ ] b"), ("- b", "- a\n- b"), ("so", "- a\n\nso")] {
            view.type("- a\n", in: NSRange(location: 0, length: (view.string as NSString).length), caret: 4)
            for letter in typed { view.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0)) }
            XCTAssertEqual(view.string, after, "right under a list")
        }
        // On an open item's page the empty line is one of the item's own.
        let item = try self.page("- a\n  b\n- c").text
        item.session?.zoom(into: NSRange(location: 0, length: 8))
        item.setSelectedRange(NSRange(location: 7, length: 0))
        item.doCommand(by: enter)
        item.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(item.string, "- a\n  b\n  M\n- c", "the page ends there, as a note would")
        item.doCommand(by: back)
        item.doCommand(by: back)
        XCTAssertEqual(item.string, "- a\n  b\n- c", "the letter, then up to the words above in one key")
        XCTAssertEqual(item.selectedRange().location, 7)
    }

    /// Undo of a longer embed, or its bin button, makes the note shorter
    /// than what TextKit last drew: the card of the old source goes in the
    /// same turn, or it stays over the text with buttons that do nothing.
    func testACardGoesWithItsFence() throws {
        func fence(_ words: String) -> String { "```embed\n<div>\(words)</div>\n```\n" }
        let long = fence("a widget with a good many words"), short = fence("one")
        let page = try page("# Widgets\n\n" + long + "\nAfter it.\n"), view = page.text
        func cards() -> [NSView] { view.subviews.filter { $0 is MacFrameCard && !$0.isHidden } }
        func change(_ old: String, to new: String) {
            let range = (view.string as NSString).range(of: old)
            guard view.shouldChangeText(in: range, replacementString: new) else { return XCTFail("the edit is let through") }
            view.textStorage?.replaceCharacters(in: range, with: new)
            view.didChangeText()
            view.placeEmbedsNow()
        }
        let first = try XCTUnwrap(cards().first, "the embed shows its card")
        change(long, to: short)
        XCTAssertEqual(cards().count, 1, "one card for one fence")
        XCTAssertFalse(cards().first === first, "the card is the new source's")
        change(short, to: "")
        XCTAssertEqual(cards().count, 0, "no fence, no card")
    }

    /// A click under a short note's last line lands in the note, whatever the
    /// window is resized to.
    func testAShortNoteFillsTheWindowItIsIn() throws {
        let page = try page("# Harbour plan\nWords", properties: 2, links: 2), view = page.text
        for (width, height) in [(900.0, 1000.0), (900.0, 620.0), (640.0, 620.0), (640.0, 900.0)] {
            page.window.setContentSize(NSSize(width: width, height: height))
            wait(0.2)
            let shown = try XCTUnwrap(view.enclosingScrollView).contentSize
            XCTAssertEqual(view.frame.height, shown.height, accuracy: 1, "\(width) x \(height)")
            XCTAssertEqual(view.frame.width, shown.width, accuracy: 1, "\(width) x \(height)")
            try expectStacked(page, "\(width) x \(height)")
        }
    }

    /// What a key costs with the page laid out under it, on a page that fits
    /// the window and at the end of a long one.
    func testAKeyIsLaidOutWithinAFrame() throws {
        let line = "A line of the harbour log, long enough to wrap onto a second line of the page at this width, tide after tide."
        for count in [6, 400] {
            let page = try page(Self.fields + "# Harbour log\n" + Array(repeating: line, count: count).joined(separator: "\n\n"), height: 900), view = page.text
            view.scrollToEndOfDocument(nil)
            wait(0.5)
            var spent: [Double] = []
            for letter in "the tide turned and the boats came home before the rain" {
                let start = CFAbsoluteTimeGetCurrent()
                view.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0))
                view.layoutSubtreeIfNeeded()
                spent.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
                wait(0.02)
            }
            spent.sort()
            let middle = spent[spent.count / 2], slow = spent[spent.count * 9 / 10]
            print("[e2e] a key over \(count) paragraphs: median \(middle) ms, nine in ten under \(slow) ms")
            XCTAssertLessThan(middle, 16, "\(count) paragraphs")
        }
    }

    /// Hundreds of keys in no order a person would think of.
    func testTheOrderHoldsWhateverIsTyped() throws {
        for seed in UInt64(1)...4 {
            var random = Seeded(state: seed)
            let page = try page(seed % 2 == 0 ? Self.fields + "# Harbour plan\n" : "# Harbour plan", properties: 6, height: seed > 2 ? 420 : 900)
            let view = page.text
            let failed = testRun?.failureCount ?? 0
            for turn in 1...120 {
                let step = Self.steps[Int.random(in: 0..<Self.steps.count, using: &random)]
                let before = view.string.debugDescription, foot = view.footer?.frame.minY ?? 0
                act(step, on: page, using: &random)
                wait(step == .properties || step == .links ? 0.2 : 0.04)
                let name = "seed \(seed), step \(turn), \(step) of \(before) with the backlinks at \(foot)"
                try expectStacked(page, name)
                if seed % 2 == 0 { XCTAssertTrue(view.string.hasPrefix(Self.fields), "\(name): the properties are whole") }
                // One fault a seed: the steps after it start from a broken page.
                guard testRun?.failureCount == failed else { break }
            }
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    private enum Step { case word, newline, backspace, wordBack, lineBack, forward, moveUp, moveDown, caret, top, select, selectAll, paste, undo, redo, properties, links }
    private static let steps: [Step] = [.word, .word, .newline, .newline, .newline, .backspace, .backspace, .backspace, .wordBack, .lineBack, .forward, .moveUp, .moveUp, .moveDown,
                                        .caret, .caret, .top, .select, .selectAll, .paste, .undo, .undo, .redo, .properties, .links]

    private func act(_ step: Step, on page: Page, using random: inout Seeded) {
        let view = page.text, length = (view.string as NSString).length
        func press(_ selector: Selector) { view.doCommand(by: selector) }
        func insert(_ text: String) { view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        switch step {
        case .word: insert(["tide", "# ", "- ", " ", "> ", "a long run of words that wraps onto a second line of the page once it is typed a few times over "].randomElement(using: &random)!)
        case .newline: press(#selector(NSResponder.insertNewline(_:)))
        case .backspace: press(#selector(NSResponder.deleteBackward(_:)))
        case .wordBack: press(#selector(NSResponder.deleteWordBackward(_:)))
        case .lineBack: press(#selector(NSResponder.deleteToBeginningOfLine(_:)))
        case .forward: press(#selector(NSResponder.deleteForward(_:)))
        case .moveUp, .moveDown: _ = view.onMoveBlock?(step == .moveUp)
        case .caret: view.setSelectedRange(NSRange(location: Int.random(in: 0...length, using: &random), length: 0))
        case .top: view.setSelectedRange(NSRange(location: 0, length: 0))
        case .select:
            let start = Int.random(in: 0...length, using: &random)
            view.setSelectedRange(NSRange(location: start, length: Int.random(in: 0...(length - start), using: &random)))
        case .selectAll: view.selectAll(nil)
        case .paste: insert(["one\ntwo\n\nthree\n", "\n\n\n", "# Second name\n\n- a\n- b\n"].randomElement(using: &random)!)
        case .undo: view.undoManager?.undo()
        case .redo: view.undoManager?.redo()
        case .properties: page.properties.count = Int.random(in: 0...14, using: &random)
        case .links: page.links.count = Int.random(in: 0...10, using: &random)
        }
    }
}
