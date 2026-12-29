import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// A long note read halfway while the page around it changes width: the
/// sidebar shown and hidden, the window pulled, a split opened. The line being
/// read stays, and the rest of the note is whole all the way to its end.
@MainActor final class LongNotePlaceTests: XCTestCase {
    private struct Page {
        let window: NSWindow
        let text: MacNoteTextView
        let clip: NSClipView
        let layout: NSTextLayoutManager
        let root: URL
    }

    private var pages: [Page] = []

    override func tearDown() async throws {
        for page in pages {
            page.window.close()
            try? FileManager.default.removeItem(at: page.root)
        }
        pages = []
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Paragraphs of every length, so that a narrower column gives more rows.
    /// The caret is at the note's end, far from what is read. `halfway` stands
    /// over the paragraph in the middle.
    private func page(paragraphs: Int, halfway: String? = nil) throws -> Page {
        var words = (1...paragraphs).map { "Line \($0) of the harbour log" + String(repeating: ", tide after tide past the old sea wall", count: $0 % 7) + "." }
        if let halfway { words.insert(halfway, at: paragraphs / 2 - 1) }
        let text = "---\nstatus: active\n---\n# Harbour log\n" + words.joined(separator: "\n\n")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-place-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let vault = Vault(root: root)
        try text.write(to: vault.url(for: "Made up.md"), atomically: true, encoding: .utf8)
        let editor = MacEditor(path: "Made up.md", vault: vault, header: Color.clear.frame(height: 24),
                               footer: AnyView(Color.clear.frame(height: 84)), titleAccessory: AnyView(Color.clear.frame(height: 252)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: editor)
        window.orderFrontRegardless()
        wait(0.6)
        func find(_ view: NSView) -> MacNoteTextView? { (view as? MacNoteTextView) ?? view.subviews.lazy.compactMap(find).first }
        let view = try XCTUnwrap(window.contentView.flatMap(find))
        let page = Page(window: window, text: view, clip: try XCTUnwrap(view.enclosingScrollView).contentView,
                        layout: try XCTUnwrap(view.textLayoutManager), root: root)
        pages.append(page)
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        wait(0.3)
        return page
    }

    /// Scrolls to the note's middle, a line right under the window's top: the
    /// first one whole in sight is the one held, and what is under it moves
    /// down when its paragraph takes one more row.
    private func readHalfway(_ page: Page, paragraphs: Int) throws -> NSRange {
        let line = (page.text.string as NSString).range(of: "Line \(paragraphs / 2) ")
        page.text.scrollRangeToVisible(line)
        wait(0.4)
        scroll(page, to: try XCTUnwrap(page.text.firstRectForLine(line)).minY - 8)
        wait(0.4)
        return line
    }

    private func scroll(_ page: Page, to offset: CGFloat) {
        page.clip.setBoundsOrigin(NSPoint(x: 0, y: max(0, min(offset, page.text.frame.height - page.clip.bounds.height))))
        page.text.enclosingScrollView?.reflectScrolledClipView(page.clip)
    }

    private func place(_ line: NSRange, on page: Page) throws -> CGFloat {
        try XCTUnwrap(page.text.firstRectForLine(line)).minY - page.clip.bounds.minY
    }

    /// The lines drawn now stand one under the other, and the backlinks come
    /// into sight only under the last of them.
    private func expectWhole(_ page: Page, _ step: String) throws {
        let drawn = try XCTUnwrap(page.layout.textViewportLayoutController.viewportRange), document = page.layout.documentRange
        var end: CGFloat?, faults: [String] = []
        page.layout.enumerateTextLayoutFragments(from: drawn.location, options: []) { fragment in
            guard fragment.rangeInElement.location.compare(drawn.endLocation) == .orderedAscending else { return false }
            let frame = fragment.layoutFragmentFrame
            if let end, abs(frame.minY - end) > 1 { faults.append("\(frame.minY - end) before \(frame)") }
            end = frame.maxY
            return true
        }
        XCTAssertEqual(faults, [], "\(step): the lines stand one under the other")
        let footer = try XCTUnwrap(page.text.footer), shown = page.clip.bounds
        guard footer.frame.minY < shown.maxY else { return }
        XCTAssertEqual(drawn.endLocation.compare(document.endLocation), .orderedSame, "\(step): the backlinks show, and the text above them ends there")
        XCTAssertGreaterThanOrEqual(footer.frame.minY, (end ?? 0) + page.text.textContainerOrigin.y - 1, "\(step): the backlinks are under the text")
    }

    private func pull(_ page: Page, to width: CGFloat) -> Double {
        let began = CFAbsoluteTimeGetCurrent()
        page.window.setContentSize(NSSize(width: width, height: 600))
        page.text.layoutSubtreeIfNeeded()
        return (CFAbsoluteTimeGetCurrent() - began) * 1000
    }

    /// Pulls the page through every width, the line being read watched, then
    /// scrolls to the note's end.
    private func expectPlaceKept(paragraphs: Int, laidOut: Bool) throws {
        let page = try page(paragraphs: paragraphs)
        if laidOut { page.layout.ensureLayout(for: page.layout.documentRange) }
        let line = try readHalfway(page, paragraphs: paragraphs), clip = page.clip
        XCTAssertLessThanOrEqual(page.text.string.utf16.count, MacNoteTextView.heldLength, "a note that is held")
        let start = try place(line, on: page), scrolled = clip.bounds.minY
        XCTAssertGreaterThan(scrolled, 2_000, "halfway down")
        var highest = scrolled
        let watch = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { _ in
            MainActor.assumeIsolated { highest = min(highest, clip.bounds.minY) }
        }
        var ends: Set<Int> = []
        // The column is as wide in the first three; in the others every line wraps again.
        for width in [900.0, 1_101, 1_000, 560, 480, 640, 1_000] {
            let spent = pull(page, to: width), now = try place(line, on: page)
            wait(0.4)
            let after = try place(line, on: page)
            ends.insert(Int(clip.bounds.minY))
            print("[e2e] \(paragraphs) paragraphs, page \(width) wide in \(spent) ms: the line at \(now), then \(after), the page at \(clip.bounds.minY) of \(page.text.frame.height), the column \(page.text.textContainer?.size.width ?? 0)")
            XCTAssertEqual(now, start, accuracy: 2, "\(width): the line being read stays, at once")
            XCTAssertEqual(after, start, accuracy: 2, "\(width): and once the page has settled")
            try expectWhole(page, "\(width)")
        }
        NotificationCenter.default.removeObserver(watch)
        XCTAssertGreaterThan(ends.count, 2, "the lines above did wrap again")
        XCTAssertGreaterThan(highest, scrolled / 2, "never by the top of the page")
        if laidOut { XCTAssertEqual(clip.bounds.minY, scrolled, accuracy: 4, "back where it began") }

        // The reader scrolls: the page goes where it is taken, and stays there.
        let before = try place(line, on: page)
        scroll(page, to: clip.bounds.minY - 400)
        page.text.needsLayout = true
        wait(0.4)
        XCTAssertEqual(try place(line, on: page), before + 400, accuracy: 2, "the reader moves the page")

        try expectWholeDown(page, "\(paragraphs) paragraphs")
    }

    /// Down to the end, a screen at a time.
    private func expectWholeDown(_ page: Page, _ name: String) throws {
        let clip = page.clip
        var steps = 0
        let faults = testRun?.failureCount
        while clip.bounds.maxY < page.text.frame.height - 1, steps < 400 {
            scroll(page, to: clip.bounds.minY + 500)
            wait(0.03)
            steps += 1
            try expectWhole(page, "\(steps) screens on, at \(clip.bounds.minY) of \(page.text.frame.height)")
            guard testRun?.failureCount == faults else { break }
        }
        print("[e2e] \(name), \(steps) screens to the end: the page at \(clip.bounds.minY) of \(page.text.frame.height)")
        try expectEnd(page, "scrolled to the end")
    }

    /// The page's end: the last line drawn, the backlinks under it, nothing cut.
    private func expectEnd(_ page: Page, _ step: String) throws {
        wait(0.4)
        try expectWhole(page, step)
        let footer = try XCTUnwrap(page.text.footer)
        XCTAssertLessThan(footer.frame.minY, page.clip.bounds.maxY, "\(step): the backlinks are in sight")
        XCTAssertGreaterThanOrEqual(page.text.frame.height, footer.frame.maxY - 1, "\(step): whole")
    }

    /// The window's edge in the hand, narrower and back: in a live resize
    /// AppKit moves the page by itself, after the lines have wrapped again.
    func testTheLineStaysWhileTheWindowsEdgeIsPulled() throws {
        for step in [7.0, 40] {
            let page = try page(paragraphs: 160)
            _ = pull(page, to: 900)
            wait(0.4)
            let line = try readHalfway(page, paragraphs: 160), start = try place(line, on: page)
            page.window.perform(NSSelectorFromString("_startLiveResize"))
            XCTAssertTrue(page.text.inLiveResize, "the edge is in the hand")
            var moved: [String] = []
            for width in Array(stride(from: 900, through: 480, by: -step)) + Array(stride(from: 480, through: 900, by: step)) {
                _ = pull(page, to: width)
                page.window.displayIfNeeded()
                let away = try place(line, on: page) - start
                if abs(away) > 2 { moved.append("\(width): \(away)") }
            }
            page.window.perform(NSSelectorFromString("_endLiveResize"))
            XCTAssertEqual(moved, [], "\(step) points a step: the line being read stays")
            wait(0.4)
            XCTAssertEqual(try place(line, on: page), start, accuracy: 2, "\(step) points a step: and once the edge is let go")
            try expectWhole(page, "the edge let go")
        }
    }

    func testALongNoteKeepsItsPlaceWhateverThePageIsWide() throws {
        try expectPlaceKept(paragraphs: 160, laidOut: true)
    }

    /// Reached by a link or a search: TextKit has only guessed what is above.
    func testANoteReachedInItsMiddleKeepsItsPlace() throws {
        try expectPlaceKept(paragraphs: 160, laidOut: false)
    }

    /// Into a block and out again: the note is where it was read, not near its
    /// top or some lines away once TextKit has laid it out again.
    func testTheWayOutOfAZoomIsWhereTheNoteWasRead() throws {
        for paragraphs in [160, 1_600] {
            let page = try page(paragraphs: paragraphs), session = try XCTUnwrap(page.text.session)
            let line = try readHalfway(page, paragraphs: paragraphs), start = try place(line, on: page)
            let block = (page.text.string as NSString).lineRange(for: line)
            session.zoom(into: block)
            wait(1)
            XCTAssertLessThan(page.clip.bounds.minY, 100, "\(paragraphs) paragraphs: the block is its own page")
            let began = CFAbsoluteTimeGetCurrent()
            session.zoom(into: nil)
            let spent = (CFAbsoluteTimeGetCurrent() - began) * 1000, now = try place(line, on: page)
            wait(1)
            let after = try place(line, on: page)
            print("[e2e] out of a zoom, \(paragraphs) paragraphs, in \(spent) ms: the line at \(start), then \(now), then \(after)")
            XCTAssertEqual(now, start, accuracy: 2, "\(paragraphs) paragraphs: at once")
            XCTAssertEqual(after, start, accuracy: 2, "\(paragraphs) paragraphs: and once the page has settled")
            try expectWhole(page, "\(paragraphs) paragraphs, out of the zoom")

            // Near its top the header is in sight, and no line is held.
            scroll(page, to: 120)
            wait(0.4)
            let near = page.clip.bounds.minY
            session.zoom(into: block)
            wait(0.4)
            session.zoom(into: nil)
            wait(1)
            XCTAssertEqual(page.clip.bounds.minY, near, accuracy: 2, "\(paragraphs) paragraphs: near the top")
        }
    }

    /// Words written in the block move the lines after it, not the page.
    func testWordsWrittenInAZoomLeaveTheNoteWhereItWasRead() throws {
        let page = try page(paragraphs: 160), session = try XCTUnwrap(page.text.session)
        let line = try readHalfway(page, paragraphs: 160), start = try place(line, on: page)
        let text = page.text.string as NSString, above = text.range(of: "Line 79 "), words = "Now "
        session.zoom(into: text.lineRange(for: above))
        wait(0.4)
        page.text.insertText(words, replacementRange: NSRange(location: NSMaxRange(above), length: 0))
        wait(0.4)
        session.zoom(into: nil)
        wait(1)
        let moved = NSRange(location: line.location + (words as NSString).length, length: line.length)
        XCTAssertEqual((page.text.string as NSString).substring(with: moved), "Line 80 ", "the words are in")
        XCTAssertEqual(try place(moved, on: page), start, accuracy: 2, "the line being read is where it was")
    }

    /// The heading over the first line in sight gets its arrow as that line
    /// goes in under it, and loses it as it comes out: nothing in sight moves.
    func testAnArrowOverTheWindowLeavesThePageWhereItIs() throws {
        let page = try page(paragraphs: 160, halfway: "- Pier\n\n  ## Tides"), storage = try XCTUnwrap(page.text.textStorage)
        let line = try readHalfway(page, paragraphs: 160)
        page.text.setSelectedRange(NSRange(location: NSMaxRange(line), length: 0))
        wait(0.4)
        let start = try place(line, on: page), heading = (page.text.string as NSString).range(of: "## Tides")
        XCTAssertLessThan(try place(heading, on: page), 0, "the heading is over the window")
        func hasArrow() -> Bool { storage.attribute(.macFold, at: heading.location, effectiveRange: nil) != nil }
        XCTAssertFalse(hasArrow(), "it holds nothing yet")
        for (from, typed, moved) in [(0, "  ", 2), (2, "", 0)] {
            page.text.insertText(typed, replacementRange: NSRange(location: line.location, length: from))
            let now = NSRange(location: line.location + moved, length: line.length)
            XCTAssertEqual((page.text.string as NSString).substring(with: now), "Line 80 ")
            XCTAssertEqual(hasArrow(), moved > 0)
            XCTAssertEqual(try place(now, on: page), start, accuracy: 0.5, "\(moved) in: at once")
            wait(0.4)
            XCTAssertEqual(try place(now, on: page), start, accuracy: 0.5, "\(moved) in: and once the page has settled")
        }
    }

    /// Some 20 pages of text, the longest that is held.
    func testTheLongestHeldNoteKeepsItsPlace() throws {
        try expectPlaceKept(paragraphs: 400, laidOut: false)
    }

    /// Some 80 pages of text: too long to be laid out whole at each step of a
    /// window's edge. It may show other lines, and is whole wherever it is.
    func testAVeryLongNoteIsWholeWhateverThePageIsWide() throws {
        let page = try page(paragraphs: 1_600)
        XCTAssertGreaterThan(page.text.string.utf16.count, MacNoteTextView.heldLength, "a note that is not held")
        let line = try readHalfway(page, paragraphs: 1_600)
        let start = try place(line, on: page)
        for width in [900.0, 1_101, 1_000] {
            _ = pull(page, to: width)
            wait(0.4)
            XCTAssertEqual(try place(line, on: page), start, accuracy: 2, "\(width): a column as wide as it was, the line stays")
        }
        for width in [560.0, 480, 640, 1_000] {
            let spent = pull(page, to: width)
            wait(0.4)
            print("[e2e] 1600 paragraphs, page \(width) wide in \(spent) ms, not held")
            try expectWhole(page, "\(width)")
        }
        try expectWholeDown(page, "1600 paragraphs")
    }

    /// The scroller dragged to its end, or ⌘↓, right after the lines wrapped again.
    func testTheEndIsWholeRightAfterTheLinesWrapAgain() throws {
        for byKey in [true, false] {
            for width in [560.0, 1_000] {
                let page = try page(paragraphs: 160)
                _ = try readHalfway(page, paragraphs: 160)
                for step in [480, 640, width] { _ = pull(page, to: step); wait(0.1) }
                let height = page.text.frame.height
                if byKey { page.text.scrollToEndOfDocument(nil) } else { scroll(page, to: .infinity) }
                wait(0.05)
                print("[e2e] the end, \(width) wide, \(byKey ? "by key" : "dragged"): the page at \(page.clip.bounds.minY) of \(page.text.frame.height), \(height) before")
                try expectWhole(page, "\(width), \(byKey ? "by key" : "dragged")")
                // Dragged to a page that was measured short, the reader goes on down.
                for _ in 0..<20 where page.clip.bounds.maxY < page.text.frame.height - 1 {
                    scroll(page, to: page.clip.bounds.minY + 500)
                    wait(0.03)
                }
                try expectEnd(page, "\(width), \(byKey ? "by key" : "dragged")")
            }
        }
    }

    /// Read from its middle to its end, screen after screen, each one goes on
    /// from the last: no line is jumped over.
    func testNoLineIsJumpedOverOnTheWayDown() throws {
        for paragraphs in [160, 400, 430, 1_600] { // 400 is the longest that is held
            for pulled in [false, true] {
                let page = try page(paragraphs: paragraphs), text = page.text.string as NSString
                _ = try readHalfway(page, paragraphs: paragraphs)
                if pulled { for width in [560.0, 480, 640, 1_000] { _ = pull(page, to: width); wait(0.3) } }
                /// The paragraphs in sight, by number.
                func shown() -> ClosedRange<Int>? {
                    guard let drawn = page.layout.textViewportLayoutController.viewportRange else { return nil }
                    let top = page.clip.bounds.minY - page.text.textContainerOrigin.y, start = page.layout.documentRange.location
                    var numbers: [Int] = []
                    page.layout.enumerateTextLayoutFragments(from: drawn.location, options: []) { fragment in
                        let frame = fragment.layoutFragmentFrame
                        guard frame.minY < top + page.clip.bounds.height else { return false }
                        let at = page.layout.offset(from: start, to: fragment.rangeInElement.location)
                        if frame.maxY > top, at < text.length, let number = Int(text.substring(from: at).prefix(12).dropFirst(5).prefix { $0.isNumber }) { numbers.append(number) }
                        return true
                    }
                    guard let first = numbers.first, let last = numbers.last, first <= last else { return nil }
                    return first...last
                }
                var last = shown(), steps = 0, jumps: [String] = []
                let began = page.clip.bounds.minY
                while page.clip.bounds.maxY < page.text.frame.height - 1, steps < 400 {
                    scroll(page, to: page.clip.bounds.minY + 300)
                    wait(0.02)
                    steps += 1
                    guard let now = shown() else { continue }
                    if let last, now.lowerBound > last.upperBound + 1 { jumps.append("step \(steps): from \(last) to \(now), the page at \(page.clip.bounds.minY) of \(page.text.frame.height)") }
                    last = now
                }
                print("[e2e] down \(paragraphs) paragraphs, pulled \(pulled): from \(began), \(steps) steps, last in sight \(String(describing: last)), \(jumps.count) jumps: \(jumps.prefix(6))")
                XCTAssertEqual(jumps, [], "\(paragraphs) paragraphs, pulled \(pulled): no line is jumped over")
                XCTAssertEqual(last?.upperBound, paragraphs, "\(paragraphs) paragraphs, pulled \(pulled): to the last")
                page.window.close()
            }
        }
    }
}
