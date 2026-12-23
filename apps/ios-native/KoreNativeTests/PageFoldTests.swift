import XCTest
@testable import Kore_Native

/// Opening and closing a section of the page: the page is right in the turn
/// of the tap, and only layers move after it.
@MainActor
final class PageFoldTests: XCTestCase {
    private func page(_ head: String = "") -> EditorHarness {
        let lines = (1...60).map { "Line \($0) of the note." }.joined(separator: "\n\n")
        let chrome = NoteChromeModel()
        chrome.store = VaultStore(vault: Vault(root: FileManager.default.temporaryDirectory), id: "page-fold")
        let harness = EditorHarness(raw: head + "# Case\n\n" + lines + "\n", selection: NSRange(location: 0, length: 0), page: true, chrome: chrome)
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

    func testOnThisDayOpensIntoViewAndClosesInPlace() throws {
        SessionFolds.shared.onThisDay = false
        defer { SessionFolds.shared.onThisDay = false }
        let harness = page()
        defer { harness.tearDown() }
        let chrome = harness.coordinator.chrome, footer = try XCTUnwrap(harness.view.footer)
        chrome.onThisDay = OnThisDay(made: (1...6).map { NoteSummary(path: "notes/Day \($0).md", title: "Day \($0)", preview: "", modified: Date(), folder: "notes") })
        EditorHarness.spin(0.4)
        func foot() -> CGFloat { harness.view.contentOffset.y + harness.view.bounds.height - harness.view.adjustedContentInset.bottom }
        harness.view.contentOffset.y = footer.frame.maxY + 20 - harness.view.bounds.height + harness.view.adjustedContentInset.bottom
        EditorHarness.spin(0.3)
        let closed = footer.frame.height

        // As the header's button does it.
        chrome.folds { SessionFolds.shared.onThisDay = true }
        XCTAssertGreaterThan(footer.frame.height, closed + 200, "the page is as long as the open section at once")
        EditorHarness.spin(1)
        XCTAssertGreaterThanOrEqual(foot(), footer.frame.maxY - 1, "its rows come into view")

        // Closed and opened again on the way.
        chrome.folds { SessionFolds.shared.onThisDay = false }
        EditorHarness.spin(0.1)
        chrome.folds { SessionFolds.shared.onThisDay = true }
        EditorHarness.spin(1)
        XCTAssertGreaterThanOrEqual(foot(), footer.frame.maxY - 1)

        let (top, offset) = (footer.frame.minY, harness.view.contentOffset.y)
        chrome.folds { SessionFolds.shared.onThisDay = false }
        EditorHarness.spin(0.5)
        XCTAssertEqual(footer.frame.height, closed, accuracy: 1)
        XCTAssertEqual(footer.frame.minY - harness.view.contentOffset.y, top - offset, accuracy: 1, "the line tapped stays under the finger")
    }

    /// Incoming backlinks: one tap is one new height, folded only its header
    /// line is left, and a source folds its own lines (Mario 2026-12-23).
    func testTheBacklinksOpenAndCloseInOneStep() throws {
        SessionFolds.shared.backlinks = false
        defer { SessionFolds.shared.backlinks = false }
        let harness = page()
        defer { harness.tearDown() }
        let chrome = harness.coordinator.chrome, footer = try XCTUnwrap(harness.view.footer)
        let stem = ((chrome.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let links = try (1...3).map { number in
            let path = "Berth \(number).md", line = "- Moored beside [[\(stem)]] all week"
            try "# Berth \(number)\n\n\(line)\n\t- Two lines\n\t- under it\n".write(to: harness.root.appendingPathComponent(path), atomically: true, encoding: .utf8)
            return Backlink(note: NoteSummary(path: path, title: "Berth \(number)", preview: "", modified: Date(), folder: ""), context: line)
        }
        chrome.vault = harness.vault
        harness.show(backlinks: links)
        EditorHarness.spin(0.8)
        let closed = footer.frame.height
        XCTAssertGreaterThan(closed, 44, "the header line shows")
        XCTAssertLessThan(closed, Tokens.space6 + 44 + 60, "folded, the header line is all there is")
        func tap() -> CGFloat {
            chrome.folds { SessionFolds.shared.backlinks.toggle() }
            return footer.frame.height
        }
        let open = tap()
        XCTAssertGreaterThan(open, closed + 3 * 60, "each source has its title and its lines in the turn of the tap")
        EditorHarness.spin(1)
        XCTAssertEqual(footer.frame.height, open, accuracy: 1, "nothing comes in after it")
        for turn in 1...5 {
            XCTAssertEqual(tap(), turn % 2 == 1 ? closed : open, accuracy: 1, "tap \(turn)")
            EditorHarness.spin(0.08)
        }
        EditorHarness.spin(1)
        XCTAssertEqual(footer.frame.height, closed, accuracy: 1)
    }
}
