import XCTest
@testable import Kore_Native

/// Opening and closing a section of the page: the page is right in the turn
/// of the tap, and only layers move after it.
@MainActor
final class PageFoldTests: XCTestCase {
    private func page(_ head: String = "", heading: Bool = true) -> EditorHarness {
        let lines = (1...60).map { "Line \($0) of the note." }.joined(separator: "\n\n")
        let chrome = NoteChromeModel()
        chrome.store = VaultStore(vault: Vault(root: FileManager.default.temporaryDirectory), id: "page-fold")
        let harness = EditorHarness(raw: head + (heading ? "# Case\n\n" : "") + lines + "\n", selection: NSRange(location: 0, length: 0), page: true, chrome: chrome)
        _ = harness.view.resignFirstResponder()
        EditorHarness.spin(0.6)
        return harness
    }

    /// Where the first line under the title stands on the page.
    private func firstLine(_ harness: EditorHarness) -> CGFloat {
        let at = (harness.text as NSString).range(of: "Line 1 ").location
        return harness.view.caretRect(for: harness.view.position(from: harness.view.beginningOfDocument, offset: at)!).minY
    }

    private func moving(_ layer: CALayer) -> Int {
        (layer.isSettling ? 1 : 0) + (layer.sublayers ?? []).reduce(0) { $0 + moving($1) }
    }

    func testANewPageHasNoFoldToLand() {
        XCTAssertNil(NoteTextView(usingTextLayoutManager: true).foldStart)
    }

    func testTheTextFollowsThePropertiesInTheTurnOfTheTap() throws {
        let harness = page("---\nstatus: active\ndue: 2026-12-31\narea: Home\nowner: Lina\n---\n")
        defer { harness.tearDown() }
        let chrome = harness.coordinator.chrome, fields = try XCTUnwrap(harness.view.belowTitle)
        XCTAssertTrue(chrome.propertiesOpen)
        XCTAssertFalse(fields.isHidden, "the fields sit under the title")
        let (line, room, offset) = (firstLine(harness), harness.view.roomOverText, harness.view.contentOffset.y)

        chrome.toggleProperties()
        let closed = harness.view.roomOverText
        XCTAssertLessThan(closed, room - 60, "the page has the closed height at once")
        XCTAssertEqual(firstLine(harness) - line, closed - room, accuracy: 1, "the text is under it")
        XCTAssertEqual(harness.view.contentOffset.y, offset, accuracy: 0.5)
        XCTAssertNotNil(fields.layer.mask, "the rows show only down to the text")
        XCTAssertGreaterThan(moving(harness.view.layer), 3, "the lines travel there")
        EditorHarness.spin(1.2)
        XCTAssertNil(fields.layer.mask)
        XCTAssertEqual(moving(harness.view.layer), 0)

        chrome.toggleProperties()
        XCTAssertEqual(firstLine(harness), line, accuracy: 1, "open again, the text is back where it was")
        XCTAssertNotNil(fields.layer.mask)
        // A second tap mid-flight turns it around.
        EditorHarness.spin(0.1)
        chrome.toggleProperties()
        XCTAssertEqual(harness.view.roomOverText, closed, accuracy: 1)
        EditorHarness.spin(1.2)
        XCTAssertNil(fields.layer.mask)
        XCTAssertNil(harness.view.foldTail)
        XCTAssertEqual(firstLine(harness) - line, closed - room, accuracy: 1)
    }

    /// The title, over the properties or in the text above them, is the one
    /// thing a fold leaves alone: every frame has it whole, in its place.
    func testTheTitleStaysStillInEveryFrame() throws {
        XCTAssertFalse(UIAccessibility.isReduceMotionEnabled, "with Reduce Motion on, nothing travels")
        // An icon stands over a file's name, on a line of its own.
        for (name, heading, icon) in [("name", false, ""), ("icon", false, "icon: ⬛\n"), ("heading", true, "")] {
            let harness = page("---\n\(icon)status: active\ndue: 2026-12-31\narea: Home\nowner: Lina\n---\n", heading: heading)
            defer { harness.tearDown() }
            let chrome = harness.coordinator.chrome
            harness.window.overrideUserInterfaceStyle = .light
            harness.window.windowScene = try EditorHarness.scene()
            EditorHarness.spin(0.3)
            XCTAssertEqual(chrome.inlineName, heading ? nil : "Case")
            XCTAssertTrue(chrome.foldsFromTitle, name)
            // Under a file's name the text has no title line, and nothing in the piece below one.
            XCTAssertEqual(harness.view.belowTitle?.isHidden, !heading, "\(name): an empty piece takes no room")
            // The title's words, short of their chevron, which turns.
            let words = ("Case" as NSString).size(withAttributes: [.font: Tokens.prose(Tokens.subjectSize, .semibold)]).width
            let column = CGRect(x: Tokens.space4, y: 0, width: words, height: harness.window.bounds.height)

            func fold(_ step: String, taps: () -> Void) throws {
                let room = harness.view.roomOverText
                let frames = try WindowFilm.shoot(harness.window, "title-\(name)-\(step)", taps)
                XCTAssertGreaterThan(abs(harness.view.roomOverText - room), 60, "\(name), \(step): the properties folded")
                let lines = frames[0].ink(in: column, rows: true).rangeView, line = try XCTUnwrap(lines.dropFirst(icon.isEmpty ? 0 : 1).first, "\(name): the title shows")
                XCTAssertTrue((13...50).contains(line.count), "\(name): one whole line, \(line)")
                // From the screen's top to just under the title.
                let place = CGRect(x: column.minX, y: 0, width: column.width, height: CGFloat(line.upperBound + 2))
                let rest = (rows: frames[0].ink(in: place, rows: true), columns: frames[0].ink(in: place), ink: frames[0].darkest(in: place))
                for (index, frame) in frames.enumerated() {
                    XCTAssertEqual(frame.ink(in: place, rows: true), rest.rows, "\(name), \(step), frame \(index): the title is where it was")
                    XCTAssertEqual(frame.ink(in: place), rest.columns, "\(name), \(step), frame \(index): and whole")
                    XCTAssertEqual(frame.darkest(in: place), rest.ink, accuracy: 8, "\(name), \(step), frame \(index): and never fades")
                }
            }
            try fold("close") { chrome.toggleProperties() }
            try fold("open") { chrome.toggleProperties() }
            // Turned around twice on the way.
            try fold("quick") {
                for _ in 0..<2 {
                    chrome.toggleProperties()
                    EditorHarness.spin(0.1)
                }
                chrome.toggleProperties()
            }
        }
    }

    func testOnThisDayOpensIntoViewAndClosesInPlace() throws {
        SessionFolds.shared.onThisDay = false
        defer { SessionFolds.shared.onThisDay = false }
        let harness = page()
        defer { harness.tearDown() }
        let chrome = harness.coordinator.chrome, footer = try XCTUnwrap(harness.view.footer)
        chrome.onThisDay = OnThisDay(made: (1...6).map { NoteSummary(path: "notes/Day \($0).md", title: "Day \($0)", preview: "", modified: Date(), folder: "notes") })
        EditorHarness.spin(0.4)
        func foot() -> CGFloat { harness.view.contentOffset.y + clearHeight(harness.view) }
        scrollToFoot(harness.view)
        let closed = footer.frame.height

        // As the header's button does it.
        chrome.folds(.foot) { SessionFolds.shared.onThisDay = true }
        XCTAssertGreaterThan(footer.frame.height, closed + 200, "the page is as long as the open section at once")
        EditorHarness.spin(1)
        XCTAssertEqual(foot(), footer.frame.maxY, accuracy: 1, "its rows come into view, and the page no higher")

        // Closed and opened again on the way.
        chrome.folds(.foot) { SessionFolds.shared.onThisDay = false }
        EditorHarness.spin(0.1)
        chrome.folds(.foot) { SessionFolds.shared.onThisDay = true }
        EditorHarness.spin(1)
        XCTAssertEqual(foot(), footer.frame.maxY, accuracy: 1)

        let (top, offset) = (footer.frame.minY, harness.view.contentOffset.y)
        chrome.folds(.foot) { SessionFolds.shared.onThisDay = false }
        EditorHarness.spin(0.5)
        XCTAssertEqual(footer.frame.height, closed, accuracy: 1)
        XCTAssertEqual(footer.frame.minY - harness.view.contentOffset.y, top - offset, accuracy: 1, "the line tapped stays under the finger")
    }

    /// How much of the page shows over the room it keeps for the tab bar.
    private func clearHeight(_ view: NoteTextView) -> CGFloat {
        view.bounds.height - view.adjustedContentInset.bottom - view.baseInsets.bottom
    }

    /// Scrolled to the page's end: the closed section's line is the last
    /// thing over the tab bar, where a thumb taps it.
    private func scrollToFoot(_ view: NoteTextView) {
        view.contentOffset.y = (view.footer?.frame.maxY ?? 0) - clearHeight(view)
        EditorHarness.spin(0.3)
    }

    /// A page with three sources, two lines each.
    private func pageWithBacklinks() throws -> EditorHarness {
        let harness = page(), chrome = harness.coordinator.chrome
        chrome.vault = harness.vault
        harness.show(backlinks: (1...3).map { number in
            let quotes = [SourceQuote(pieces: [.words("Moored beside "), .here("Case"), .words(" all week")]), .words("A second line")]
            return Backlink(note: NoteSummary(path: "Berth \(number).md", title: "Berth \(number)", preview: "", modified: Date(), folder: ""), quotes: quotes, mentions: 2)
        })
        EditorHarness.spin(0.8)
        return harness
    }

    /// Incoming backlinks: one tap is one new height, and folded its header
    /// line alone is left.
    func testTheBacklinksOpenAndCloseInOneStep() throws {
        SessionFolds.shared.backlinks = false
        defer { SessionFolds.shared.backlinks = false }
        let harness = try pageWithBacklinks()
        defer { harness.tearDown() }
        let chrome = harness.coordinator.chrome, footer = try XCTUnwrap(harness.view.footer)
        let closed = footer.frame.height
        XCTAssertGreaterThan(closed, 44, "the header line shows")
        XCTAssertLessThan(closed, 28 + 44 + 60, "folded, the header line is all there is")
        func tap() -> CGFloat {
            chrome.folds(.foot) { SessionFolds.shared.backlinks.toggle() }
            return footer.frame.height
        }
        let open = tap()
        XCTAssertGreaterThan(open, closed + 3 * (44 + 2 * 28), "each source has its name and its lines in the turn of the tap")
        EditorHarness.spin(1)
        XCTAssertEqual(footer.frame.height, open, accuracy: 1, "nothing comes in after it")
        for turn in 1...5 {
            XCTAssertEqual(tap(), turn % 2 == 1 ? closed : open, accuracy: 1, "tap \(turn)")
            EditorHarness.spin(0.08)
        }
        EditorHarness.spin(1)
        XCTAssertEqual(footer.frame.height, closed, accuracy: 1)
    }

    /// Sources read from the vault that reach the page long after it opened,
    /// as on a busy phone. Each brings its lines with it and no row reads any
    /// of its own, so the section opens whole, the page brings it into view
    /// and nothing moves after that.
    func testBacklinksThatComeLateOpenWhole() throws {
        SessionFolds.shared.backlinks = false
        defer { SessionFolds.shared.backlinks = false }
        let harness = page()
        defer {
            harness.tearDown()
            VaultIndex.forget(harness.root)
        }
        let chrome = harness.coordinator.chrome, view = harness.view, footer = try XCTUnwrap(view.footer)
        chrome.vault = harness.vault
        for number in 1...3 {
            let words = "# Berth \(number)\n\nMoored beside [[Case]] all week.\n\nNew ropes for [[Case]] on Friday.\n"
            try words.write(to: harness.root.appendingPathComponent("notes/Berth \(number).md"), atomically: true, encoding: .utf8)
        }
        let links = harness.vault.backlinks(to: harness.path)
        XCTAssertEqual(links.map(\.quotes.count), [2, 2, 2])
        func place() -> CGFloat { footer.frame.minY - view.contentOffset.y }
        func staysPut(_ height: CGFloat, _ step: String) {
            let top = place()
            for tenth in 1...12 {
                EditorHarness.spin(0.1)
                XCTAssertEqual(footer.frame.height, height, accuracy: 1, "\(step), \(tenth) tenths later")
                XCTAssertEqual(place(), top, accuracy: 1, "\(step), \(tenth) tenths later")
            }
        }
        /// The page only ever comes up, as far as the section needs.
        func comesIntoView(_ height: CGFloat) {
            for tenth in 1...6 {
                let top = place()
                EditorHarness.spin(0.1)
                XCTAssertEqual(footer.frame.height, height, accuracy: 1, "coming into view, \(tenth) tenths later")
                XCTAssertLessThanOrEqual(place(), top + 1, "coming into view, \(tenth) tenths later")
            }
            XCTAssertLessThanOrEqual(place() + height, clearHeight(view) + 1, "all of it shows, over the tab bar")
            XCTAssertGreaterThanOrEqual(place(), view.adjustedContentInset.top - 1, "its header line too")
        }

        EditorHarness.spin(1.2)
        harness.show(backlinks: links)
        EditorHarness.spin(0.3)
        scrollToFoot(view)
        let closed = footer.frame.height
        chrome.folds(.foot) { SessionFolds.shared.backlinks = true }
        let open = footer.frame.height
        XCTAssertGreaterThan(open, closed + 3 * (44 + 2 * 28), "each source has its name and its lines in the turn of the tap")
        comesIntoView(open)
        staysPut(open, "opened")

        // Left open from another note, the section comes in whole too.
        harness.show(backlinks: [])
        EditorHarness.spin(1.2)
        XCTAssertLessThan(footer.frame.height, closed)
        harness.show(backlinks: links)
        EditorHarness.spin(0.3)
        staysPut(open, "come in open")
    }

    /// One source folds its own lines, and the page stands still around it.
    func testASourceFoldsInPlace() throws {
        SessionFolds.shared.backlinks = true
        defer { SessionFolds.shared.backlinks = false }
        let harness = try pageWithBacklinks()
        let chrome = harness.coordinator.chrome, view = harness.view, footer = try XCTUnwrap(view.footer)
        defer {
            SessionFolds.shared.fold(["Berth 1.md", "Berth 2.md", "Berth 3.md"], on: chrome.path, false)
            harness.tearDown()
        }
        func fold(_ sources: [String], _ isFolded: Bool) -> CGFloat {
            chrome.folds(.row) { SessionFolds.shared.fold(sources, on: chrome.path, isFolded) }
            return footer.frame.height
        }
        // The section is half in sight: opening a row must not pull the page up.
        view.contentOffset.y = footer.frame.minY + 120 - view.bounds.height
        EditorHarness.spin(0.3)
        let open = footer.frame.height, offset = view.contentOffset.y
        let one = fold(["Berth 2.md"], true)
        XCTAssertLessThan(one, open - 2 * 28, "its lines are gone in the turn of the tap")
        XCTAssertGreaterThan(one, open - 100, "its name and the other sources stay")
        XCTAssertEqual(fold(["Berth 2.md"], false), open, accuracy: 1)
        EditorHarness.spin(0.6)
        XCTAssertEqual(view.contentOffset.y, offset, accuracy: 1, "the row tapped stays under the finger")
        let none = fold(["Berth 1.md", "Berth 2.md", "Berth 3.md"], true)
        XCTAssertEqual(open - none, 3 * (open - one), accuracy: 2, "Collapse all folds each of them")
    }
}
