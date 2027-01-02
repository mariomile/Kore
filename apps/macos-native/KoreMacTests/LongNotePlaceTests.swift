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
    /// The caret is at the note's end, far from what is read.
    private func page(paragraphs: Int) throws -> Page {
        try page(log(paragraphs))
    }

    private func log(_ paragraphs: Int) -> [String] {
        (1...paragraphs).map { "Line \($0) of the harbour log" + String(repeating: ", tide after tide past the old sea wall", count: $0 % 7) + "." }
    }

    private func page(_ paragraphs: [String], size: NSSize = NSSize(width: 1000, height: 600)) throws -> Page {
        let text = "---\nstatus: active\n---\n# Harbour log\n" + paragraphs.joined(separator: "\n\n")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-place-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let vault = Vault(root: root)
        try text.write(to: vault.url(for: "Made up.md"), atomically: true, encoding: .utf8)
        let editor = MacEditor(path: "Made up.md", vault: vault, header: Color.clear.frame(height: 24),
                               footer: AnyView(Color.clear.frame(height: 84)), titleAccessory: AnyView(Color.clear.frame(height: 252)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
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

    /// Two blocks that start with the same words: the one that is open stays
    /// open while the note changes elsewhere, until it is taken out itself.
    func testAnOpenBlockStaysTheOneOfTwoAlike() throws {
        let page = try page(["- Call\n\t- the pilot\n- Call\n\t- the harbour", "Last words."]), session = try XCTUnwrap(page.text.session)
        func shown() -> String? { session.styler.zoom.map { (page.text.string as NSString).substring(with: $0).trimmingCharacters(in: .newlines) } }
        func write(_ old: String, _ new: String) throws {
            try writeElsewhere(page.text.string.replacingOccurrences(of: old, with: new), on: page)
            wait(0.3)
        }
        let text = page.text.string as NSString
        session.zoom(into: text.range(of: "- Call\n\t- the harbour\n"))
        wait(0.3)
        XCTAssertEqual(shown(), "- Call\n\t- the harbour")
        try write("Last words.", "Last words of all.")
        XCTAssertEqual(shown(), "- Call\n\t- the harbour", "a line under it changed elsewhere")
        session.rewrite { $0.replacingOccurrences(of: "status: active", with: "status: active\nseason: winter") }
        wait(0.3)
        XCTAssertEqual(shown(), "- Call\n\t- the harbour", "a property changed")
        try write("- Call\n\t- the harbour", "- Call them\n\t- the harbour")
        XCTAssertEqual(shown(), "- Call them\n\t- the harbour", "its own first line changed")
        try write("- Call them\n\t- the harbour\n", "")
        XCTAssertNil(shown(), "taken out, the whole note shows")
        XCTAssertNil(page.text.zoomBar)
    }

    /// The heading over the first line in sight gets its arrow as that line
    /// goes in under it, and loses it as it comes out: nothing in sight moves.
    func testAnArrowOverTheWindowLeavesThePageWhereItIs() throws {
        var paragraphs = log(160)
        paragraphs.insert(contentsOf: ["- Pier", "  ## Tides"], at: 79)
        let page = try page(paragraphs), storage = try XCTUnwrap(page.text.textStorage)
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

    // MARK: The caret

    /// A log whose items grow from a few words to half a page: what TextKit
    /// guesses for the lines out of sight is wrong by whole screens.
    private var growingLog: [String] {
        var lines: [String] = []
        for section in 1...24 {
            lines.append("## Watch \(section)")
            for item in 1...8 {
                let tides = String(repeating: ", tide after tide past the old sea wall", count: section * item % 19)
                lines.append("- Item \(section).\(item) of the harbour log\(tides).")
            }
        }
        return lines
    }

    /// Scrolls there as a hand does, a bit at a time.
    private func glide(_ page: Page, to part: CGFloat) {
        let end = part * (page.text.frame.height - page.clip.bounds.height), step: CGFloat = end > page.clip.bounds.minY ? 180 : -180
        for offset in stride(from: page.clip.bounds.minY, to: end, by: step) {
            scroll(page, to: offset)
            wait(0.01)
        }
        wait(0.4)
    }

    /// The row the letter at `index` stands in, from the window's top.
    private func height(of index: Int, on page: Page) throws -> CGFloat {
        try XCTUnwrap(page.text.glyphRect(for: NSRange(location: index, length: 1)), "the letter slid out of sight").midY - page.clip.bounds.minY
    }

    /// A letter of an item, somewhat under the middle of the window.
    private func letter(on page: Page) throws -> Int {
        let text = page.text.string as NSString
        for down in stride(from: CGFloat(300), to: 560, by: 12) {
            let point = NSPoint(x: page.text.textContainerOrigin.x + 160, y: page.clip.bounds.minY + down)
            let index = page.text.characterIndexForInsertion(at: point), line = text.lineRange(for: NSRange(location: index, length: 0))
            if text.substring(with: line).hasPrefix("- Item"), index < NSMaxRange(line) - 2, abs(try height(of: index, on: page) - down) < 6 { return index }
        }
        return try XCTUnwrap(nil, "a letter in sight")
    }

    private func putCaret(at index: Int, on page: Page) {
        page.text.setSelectedRange(NSRange(location: index, length: 0))
        wait(0.4)
    }

    /// The caret put low in a long note, far from the line it was on: the page
    /// stays, and the caret and the words typed are where it was put. The text
    /// went elsewhere by a screen, and the caret stood in the middle of nothing.
    func testTheCaretLeavesALongNoteWhereItIs() throws {
        let page = try page(growingLog)
        putCaret(at: (page.text.string as NSString).range(of: "Item 1.2").location, on: page)
        for part in [0.35, 0.6, 0.85, 0.5, 0.7, 0.2] {
            glide(page, to: part)
            let index = try letter(on: page), down = try height(of: index, on: page), scrolled = page.clip.bounds.minY
            putCaret(at: index, on: page)
            for moment in ["put there", "a letter typed"] {
                if moment != "put there" { page.text.insertText("d", replacementRange: page.text.selectedRange()); wait(0.4) }
                let letter = try height(of: index, on: page), caret = try XCTUnwrap(page.text.caretRect()).midY - page.clip.bounds.minY
                print("[e2e] the caret at \(part), \(moment): \(down) down the window, its letter now \(letter), the caret \(caret), the page at \(page.clip.bounds.minY) from \(scrolled)")
                XCTAssertEqual(letter, down, accuracy: 2, "\(part), \(moment): the words stay")
                XCTAssertEqual(caret, down, accuracy: 8, "\(part), \(moment): the caret is by them")
                XCTAssertEqual(page.clip.bounds.minY, scrolled, accuracy: 2, "\(part), \(moment): the page is not scrolled")
            }
            try expectWhole(page, "\(part)")
        }
    }

    /// The keys go elsewhere (the chat, a search) while the caret is far above.
    func testTheKeysLeaveALongNoteWhereItIs() throws {
        let page = try page(growingLog)
        putCaret(at: (page.text.string as NSString).range(of: "Item 1.2").location, on: page)
        glide(page, to: 0.6)
        let index = try letter(on: page), down = try height(of: index, on: page)
        page.window.makeFirstResponder(nil)
        wait(0.4)
        XCTAssertEqual(try height(of: index, on: page), down, accuracy: 2, "the words stay")
    }

    /// All of the note is selected (⌘A) while its middle is being read: the
    /// selection starts at the first line, far above.
    func testAllOfALongNoteSelectedLeavesItWhereItIs() throws {
        let page = try page(growingLog)
        glide(page, to: 0.5)
        putCaret(at: try letter(on: page), on: page)
        let index = try letter(on: page), down = try height(of: index, on: page), scrolled = page.clip.bounds.minY
        page.text.setSelectedRange(NSRange(location: 0, length: (page.text.string as NSString).length))
        wait(0.4)
        XCTAssertEqual(try height(of: index, on: page), down, accuracy: 2, "the words stay")
        XCTAssertEqual(page.clip.bounds.minY, scrolled, accuracy: 2, "the page is not scrolled")
    }

    /// The growing log with a line that takes more rows with its Markdown, and
    /// the caret in it.
    private func pageWithMarks() throws -> (page: Page, marks: NSRange, hidden: CGFloat) {
        UserDefaults.standard.set(MarkdownMarks.hybrid.rawValue, forKey: MacAppearance.marksKey)
        addTeardownBlock { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        var lines = growingLog
        lines.insert("- Marks" + String(repeating: ", **tide** after tide", count: 40) + ".", at: 100)
        let page = try page(lines), marks = (page.text.string as NSString).range(of: "- Marks")
        page.text.scrollRangeToVisible(marks)
        wait(0.4)
        let hidden = try frame(of: marks, on: page).height
        putCaret(at: marks.location + 4, on: page)
        XCTAssertGreaterThan(try frame(of: marks, on: page).height, hidden + 10, "the caret's line shows its Markdown")
        return (page, marks, hidden)
    }

    private func frame(of line: NSRange, on page: Page) throws -> NSRect {
        let start = try XCTUnwrap(page.layout.location(page.layout.documentRange.location, offsetBy: line.location))
        page.layout.ensureLayout(for: NSTextRange(location: start))
        return try XCTUnwrap(page.layout.textLayoutFragment(for: start)).layoutFragmentFrame.offsetBy(dx: 0, dy: page.text.textContainerOrigin.y)
    }

    /// A line the caret left out of sight hides its Markdown by the time it is
    /// back in sight, and the words being read stay as it takes fewer rows.
    func testALineLeftOutOfSightHidesItsMarkdownOnceItIsBack() throws {
        let (page, marks, hidden) = try pageWithMarks()
        glide(page, to: 0.9)
        putCaret(at: try letter(on: page), on: page)
        page.layout.ensureLayout(for: page.layout.documentRange)
        wait(0.2)
        var moved: [String] = [], late: [String] = [], steps = 0
        while steps < 400, try frame(of: marks, on: page).minY < page.clip.bounds.minY + 100 {
            steps += 1
            let index = page.text.characterIndexForInsertion(at: NSPoint(x: page.text.textContainerOrigin.x + 160, y: page.clip.bounds.midY))
            let before = try height(of: index, on: page)
            scroll(page, to: page.clip.bounds.minY - 60)
            wait(0.03)
            let step = try height(of: index, on: page) - before, line = try frame(of: marks, on: page)
            if abs(step - 60) > 2 { moved.append("\(step) at \(page.clip.bounds.minY)") }
            if line.maxY > page.clip.bounds.minY, abs(line.height - hidden) > 1 { late.append("\(line) at \(page.clip.bounds.minY)") }
        }
        XCTAssertEqual(try frame(of: marks, on: page).height, hidden, accuracy: 1, "its Markdown is hidden again")
        XCTAssertEqual(late, [], "hidden as soon as it is in sight")
        XCTAssertEqual(moved, [], "the words follow the scroll and nothing else")
        try expectWhole(page, "back at the line")
    }

    /// The same line reached in one jump, as from the outline.
    func testALineLeftOutOfSightHidesItsMarkdownAfterAJump() throws {
        let (page, marks, hidden) = try pageWithMarks()
        glide(page, to: 0.9)
        putCaret(at: try letter(on: page), on: page)
        scroll(page, to: try frame(of: marks, on: page).minY - 200)
        wait(0.3)
        XCTAssertEqual(try frame(of: marks, on: page).height, hidden, accuracy: 1, "its Markdown is hidden")
        try expectWhole(page, "after the jump")
    }

    /// The line the caret leaves is just over the window's top: it takes
    /// fewer rows before it can be seen, and what is read stays.
    func testALineJustOverTheWindowLeavesThePageWhereItIs() throws {
        let (page, marks, hidden) = try pageWithMarks()
        scroll(page, to: try frame(of: marks, on: page).maxY + 6)
        wait(0.4)
        let index = try letter(on: page), down = try height(of: index, on: page)
        putCaret(at: index, on: page)
        let caret = try XCTUnwrap(page.text.caretRect()).midY - page.clip.bounds.minY
        XCTAssertEqual(try frame(of: marks, on: page).height, hidden, accuracy: 1, "its Markdown is hidden")
        XCTAssertEqual(try height(of: index, on: page), down, accuracy: 2, "the words stay")
        XCTAssertEqual(caret, down, accuracy: 8, "the caret is by them")
    }

    /// What waits over the window follows the edits, and only what comes in
    /// sight takes its look.
    func testALineOverTheWindowWaitsForItsLook() {
        let styler = MacMarkdownStyler(), storage = NSTextStorage()
        storage.delegate = styler
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "# C\n\nZero.\n\nOne %%secret%% tide.\n\nMore.\n\nTwo.\n\nThree.\n\nFour.\n")
        wait(0.3)
        func at(_ words: String) -> Int { (storage.string as NSString).range(of: words).location }
        func isHidden() -> Bool { storage.attribute(.foregroundColor, at: at("secret"), effectiveRange: nil) as? NSColor == .clear }
        XCTAssertTrue(isHidden())
        styler.moveCaret(to: at("secret"), in: storage)
        XCTAssertFalse(isHidden(), "the caret's line shows it")
        styler.windowStart = { at("Three") }
        styler.moveCaret(to: at("Four"), in: storage)
        XCTAssertFalse(isHidden(), "over the window it waits")
        storage.replaceCharacters(in: NSRange(location: at("# C") + 3, length: 0), with: "lean tides")
        XCTAssertFalse(isHidden(), "an edit over it")
        storage.replaceCharacters(in: NSRange(location: at("Two."), length: 0), with: "And ")
        XCTAssertFalse(isHidden(), "an edit under it")
        styler.styleUnseenLines(in: NSRange(location: at("And Two."), length: 8), of: storage)
        XCTAssertFalse(isHidden(), "another line in sight")
        XCTAssertTrue(styler.hasUnseenLines(in: NSRange(location: at("tide."), length: 5)), "it moved with the edits")
        styler.styleUnseenLines(in: NSRange(location: at("tide."), length: 5), of: storage)
        XCTAssertTrue(isHidden(), "in sight it hides it")
        XCTAssertFalse(styler.hasUnseenLines)
    }

    // MARK: Written elsewhere

    /// What an agent writes to prepare a meeting: quotes, tables, tasks and
    /// long answers. TextKit's first guess of its height is wrong by screens.
    private var briefing: [String] {
        let tide = ", tide after tide past the old sea wall"
        var lines = ["> **Meeting at the harbour.** The pilot answered" + String(repeating: tide, count: 3) + "."]
        for part in 1...7 {
            lines.append("## \(part). Part of the briefing")
            lines.append("Words of part \(part)" + String(repeating: tide, count: 4 + part) + ".")
            lines.append((1...5).map { "- **Point \($0)** of part \(part)" + String(repeating: tide, count: $0 % 4) + "." }.joined(separator: "\n"))
            for question in 1...3 {
                lines.append("**\(part).\(question). What does the tide do?**\n> The answer" + String(repeating: tide, count: 9) + ".\n>\n> And then" + String(repeating: tide, count: 6) + ".")
            }
            if part.isMultiple(of: 2) {
                lines.append("| Pier | Tide |\n| --- | --- |\n" + (1...6).map { "| Pier \($0) | High at \($0)" + String(repeating: tide, count: $0 % 3) + " |" }.joined(separator: "\n"))
            }
        }
        lines.append("## The last part")
        lines.append((1...12).map { "- [ ] Task \($0) before the meeting" }.joined(separator: "\n") + "\n")
        return lines
    }

    private static let narrow = NSSize(width: 704, height: 897)

    /// Words are drawn in the window, not only laid out somewhere.
    private func expectWords(_ page: Page, _ step: String, line: UInt = #line) {
        let shown = page.clip.bounds.offsetBy(dx: 0, dy: -page.text.textContainerOrigin.y)
        var rows = 0
        if let drawn = page.layout.textViewportLayoutController.viewportRange {
            page.layout.enumerateTextLayoutFragments(from: drawn.location, options: []) { fragment in
                guard fragment.rangeInElement.location.compare(drawn.endLocation) == .orderedAscending else { return false }
                rows += fragment.textLineFragments.filter {
                    let row = $0.typographicBounds.offsetBy(dx: 0, dy: fragment.layoutFragmentFrame.minY)
                    return row.height > 2 && row.maxY > shown.minY && row.minY < shown.maxY
                }.count
                return true
            }
        }
        XCTAssertGreaterThan(rows, 3, "\(step): words are in sight, the page at \(page.clip.bounds.minY) of \(page.text.frame.height)", line: line)
    }

    /// The note's end, as reached by the outline, the keys or the scroller.
    private func goToTheEnd(_ page: Page, by way: String) throws {
        switch way {
        case "outline": try XCTUnwrap(page.text.session).reveal((page.text.string as NSString).range(of: "## The last part").location)
        case "keys": page.text.scrollToEndOfDocument(nil)
        default: for _ in 0..<12 { scroll(page, to: .infinity); wait(0.03) }
        }
        wait(0.5)
    }

    /// Another writer's text lands in the file, and the vault's watcher says so.
    private func writeElsewhere(_ new: String, on page: Page) throws {
        try new.write(to: page.root.appendingPathComponent("Made up.md"), atomically: true, encoding: .utf8)
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: "Made up.md")
    }

    private enum Change: CaseIterable { case word, partLess, partMore, everyPart, justAbove, aboveAndBelow }

    private func changed(_ old: String, _ change: Change) -> String {
        let text = old as NSString, from = text.range(of: "## 2.").location
        let part = text.substring(with: NSRange(location: from, length: text.range(of: "## 3.").location - from))
        return switch change {
        case .word: old.replacingOccurrences(of: "Words of part 1", with: "More words of part 1")
        case .partLess: old.replacingOccurrences(of: part, with: "")
        case .partMore: old.replacingOccurrences(of: part, with: part + part)
        case .justAbove: old.replacingOccurrences(of: "## 5.", with: "Words written right over the title.\n\n## 5.")
        case .aboveAndBelow: old.replacingOccurrences(of: "status: active", with: "status: active\nseason: winter") + "\nWords under it all."
        case .everyPart: old.replacingOccurrences(of: "Words of part", with: "Other and more words of part")
        }
    }

    /// The note is written elsewhere (sync, an agent) while its end is read:
    /// the page stood under the text it had just got, blank.
    func testAWriteFromElsewhereLeavesTheEndInSight() throws {
        for way in ["outline", "keys", "scroller"] {
            for change in way == "outline" ? Change.allCases : [.partLess] {
                let page = try page(briefing, size: Self.narrow), step = "\(way), \(change)"
                try goToTheEnd(page, by: way)
                let task = (page.text.string as NSString).range(of: "Task 1 before"), start = try place(task, on: page)
                let new = changed(page.text.string, change)
                try writeElsewhere(new, on: page)
                XCTAssertEqual(page.text.string, new, "the page took it")
                let moved = (new as NSString).range(of: "Task 1 before")
                XCTAssertEqual(try place(moved, on: page), start, accuracy: 2, "\(step): the line stays at once")
                wait(0.8)
                XCTAssertEqual(try place(moved, on: page), start, accuracy: 2, "\(step): and once it settled")
                expectWords(page, step)
                try expectWhole(page, step)
                scroll(page, to: page.clip.bounds.minY - 300)
                wait(0.3)
                expectWords(page, "\(step), scrolled up a little")
            }
        }
    }

    /// Longer than a note held whole, its height is a guess: its end stays too.
    func testAWriteFromElsewhereLeavesAVeryLongNotesEndInSight() throws {
        var long = briefing
        for _ in 0..<3 { long = briefing.dropLast(8) + long }
        for change in Change.allCases {
            let page = try page(long, size: Self.narrow)
            XCTAssertGreaterThan((page.text.string as NSString).length, MacNoteTextView.heldLength)
            try goToTheEnd(page, by: "keys")
            let start = try place((page.text.string as NSString).range(of: "Task 1 before"), on: page)
            let new = changed(page.text.string, change)
            try writeElsewhere(new, on: page)
            wait(0.8)
            XCTAssertEqual(try place((new as NSString).range(of: "Task 1 before"), on: page), start, accuracy: 2, "\(change): the line stays")
            expectWords(page, "very long, \(change)")
        }
    }

    /// Halfway down the line being read stays, with the caret in it. At the
    /// top the page stays at the top.
    func testAWriteFromElsewhereLeavesTheLineBeingRead() throws {
        for change in Change.allCases {
            let page = try page(briefing, size: Self.narrow), old = page.text.string as NSString
            let title = old.range(of: "## 5.")
            page.text.scrollRangeToVisible(title)
            wait(0.4)
            scroll(page, to: try XCTUnwrap(page.text.firstRectForLine(title)).minY - 8)
            let word = old.range(of: "5.1. What does")
            page.text.setSelectedRange(NSRange(location: word.location + 9, length: 0))
            wait(0.4)
            let start = try place(title, on: page), new = changed(old as String, change)
            try writeElsewhere(new, on: page)
            wait(0.6)
            XCTAssertEqual(try place((new as NSString).range(of: "## 5."), on: page), start, accuracy: 2, "\(change): the line stays")
            let line = (new as NSString).lineRange(for: (new as NSString).range(of: "5.1. What does"))
            XCTAssertTrue(NSLocationInRange(page.text.selectedRange().location, line), "\(change): the caret stays in its line")
            try expectWhole(page, "\(change), halfway")

            scroll(page, to: 0)
            wait(0.3)
            try writeElsewhere(new + "One more line.\n", on: page)
            wait(0.4)
            XCTAssertEqual(page.clip.bounds.minY, 0, "\(change): the top stays the top")
            expectWords(page, "\(change), at the top")
        }
    }

    /// The lines being read are taken out with all those under them: the page
    /// stops at the end of what is left.
    func testTheLinesBeingReadAreTakenOutElsewhere() throws {
        for title in ["## 5.", "## 1."] {
            let page = try page(briefing, size: Self.narrow), old = page.text.string as NSString, from = old.range(of: title)
            page.text.scrollRangeToVisible(from)
            wait(0.4)
            scroll(page, to: try XCTUnwrap(page.text.firstRectForLine(from)).minY - 8)
            wait(0.4)
            try writeElsewhere(old.substring(to: from.location), on: page)
            wait(0.6)
            XCTAssertTrue(page.clip.bounds.intersects(try XCTUnwrap(page.text.firstRectForLine(NSRange(location: from.location - 3, length: 0)))), "\(title): the last words left are in sight")
            XCTAssertEqual(page.clip.bounds.minY, page.clip.constrainBoundsRect(page.clip.bounds).minY, accuracy: 1, "\(title): no lower than the page goes")
            XCTAssertEqual(heights(of: page, during: { wait(0.5) }), [], "\(title): the page rests, though the line can't come back")
        }
    }

    /// Lines under the window are taken out: on the way down to the end every
    /// line stands under the one before, in a note held whole and a longer one.
    func testLinesUnderTheWindowAreTakenOutElsewhere() throws {
        var long = briefing
        for _ in 0..<3 { long = briefing.dropLast(8) + long }
        for (name, lines) in [("held whole", briefing), ("very long", long)] {
            let page = try page(lines, size: Self.narrow), old = page.text.string as NSString, title = old.range(of: "## 1.")
            try goToTheEnd(page, by: "keys")
            page.text.scrollRangeToVisible(title)
            wait(0.4)
            scroll(page, to: try XCTUnwrap(page.text.firstRectForLine(title)).minY - 8)
            wait(0.4)
            let start = try place(title, on: page), new = changed(old as String, .partLess)
            try writeElsewhere(new, on: page)
            wait(0.4)
            XCTAssertEqual(page.text.string, new)
            XCTAssertEqual(try place(title, on: page), start, accuracy: 2, "\(name): the line stays")
            try expectWholeDown(page, name)
        }
    }

    /// Each height the page takes during `body`.
    private func heights(of page: Page, during body: () throws -> Void) rethrows -> [CGFloat] {
        var heights: [CGFloat] = []
        let watch = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: page.text, queue: nil) { _ in
            MainActor.assumeIsolated { heights.append(page.text.frame.height) }
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        try body()
        return heights
    }

    /// A property changed in the app, then undone, while the note's end is
    /// read: the line stays both times, and so does the caret.
    func testAPropertyChangedLeavesTheLineBeingRead() throws {
        for (old, new) in [("status: active", "status: active\nseason: winter"), ("status: active", "status: on")] {
            let page = try page(briefing, size: Self.narrow), session = try XCTUnwrap(page.text.session), before = page.text.string
            try goToTheEnd(page, by: "keys")
            func task() -> NSRange { (page.text.string as NSString).range(of: "Task 1 before") }
            page.text.setSelectedRange(NSRange(location: task().location, length: 0))
            wait(0.2)
            let start = try place(task(), on: page)
            for isUndone in [false, true] {
                if isUndone { session.history.manager.undo() } else { session.rewrite { $0.replacingOccurrences(of: old, with: new) } }
                XCTAssertEqual(page.text.string == before, isUndone, "\(new): one step")
                for seconds in [0, 0.6] {
                    wait(seconds)
                    XCTAssertEqual(try place(task(), on: page), start, accuracy: 2, "\(new), undone \(isUndone): the line stays")
                }
                XCTAssertEqual(page.text.selectedRange(), NSRange(location: task().location, length: 0), "\(new), undone \(isUndone): the caret stays")
                expectWords(page, "\(new), undone \(isUndone)")
                try expectWhole(page, "\(new), undone \(isUndone)")
            }
        }
    }

    /// Another writer's lines land while words are being typed at the end:
    /// both are kept, the caret stays after the words, and they stay in sight.
    func testAWriteFromElsewhereWhileTyping() throws {
        func type(_ words: String) { for letter in words { page.text.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
        func typed(_ text: String) -> String { text.replacingOccurrences(of: "Task 12 before the meeting", with: "Task 12 before the meeting, Tide in") }
        let page = try page(briefing, size: Self.narrow), old = page.text.string
        try goToTheEnd(page, by: "keys")
        page.text.setSelectedRange(NSRange(location: NSMaxRange((old as NSString).range(of: "Task 12 before the meeting")), length: 0))
        // Once, before the page changes: a Release build reads `old` again as the page's live text.
        let theirs = changed(old, .partMore), both = typed(theirs)
        type(", Tide")
        try writeElsewhere(theirs, on: page)
        type(" in")
        wait(1.5)
        let odd = TextChange(from: both, to: page.text.string)
        XCTAssertTrue(page.text.string == both, "both are kept, but at \(odd.range): \(odd.string.debugDescription)")
        XCTAssertEqual(page.text.selectedRange().location, NSMaxRange((both as NSString).range(of: ", Tide in")), "the caret is after the words")
        expectWords(page, "while typing")
        let caret = try XCTUnwrap(page.text.caretRect())
        XCTAssertTrue(page.clip.bounds.contains(NSPoint(x: caret.midX, y: caret.midY)), "the caret is in sight")
    }

    /// Close to the longest note held whole (`heldLength`): another writer's
    /// words, then a key and a scrolled frame, each stay inside its time.
    func testAWriteFromElsewhereKeepsUpOnALongNote() throws {
        func time(_ work: () throws -> Void) rethrows -> Double {
            let began = DispatchTime.now().uptimeNanoseconds
            try work()
            return Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6
        }
        func median(_ times: [Double]) -> Double { times.sorted()[times.count / 2] }
        var long = briefing
        for _ in 0..<2 { long = briefing.dropLast(8) + long }
        let page = try page(long, size: Self.narrow)
        try goToTheEnd(page, by: "keys")
        page.text.setSelectedRange(NSRange(location: (page.text.string as NSString).length, length: 0))
        var writes: [Double] = [], keys: [Double] = [], frames: [Double] = []
        let old = page.text.string as NSString, words = old.range(of: "Words of part 4")
        for round in 0..<9 {
            let new = old.replacingCharacters(in: words, with: "Words \(round) of part 4")
            writes.append(try time { try writeElsewhere(new, on: page); page.window.displayIfNeeded() })
            wait(0.1)
        }
        for _ in 0..<30 {
            keys.append(time {
                page.text.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
                page.window.displayIfNeeded()
            })
            wait(0.02)
        }
        for step in 0..<30 {
            let from = page.clip.bounds.minY
            frames.append(time { scroll(page, to: from - (step < 15 ? 40 : -40)); page.window.displayIfNeeded() })
        }
        print("[e2e] \((page.text.string as NSString).length) characters: written elsewhere in \(median(writes)) ms, at most \(writes.max() ?? 0); a key \(median(keys)) ms, at most \(keys.max() ?? 0); a frame \(median(frames)) ms, at most \(frames.max() ?? 0)")
        // A property of the note, in the app and elsewhere, now longer, now shorter.
        let status = ["done for the winter", "on", "active and well", "off", "active"]
        var was = "active"
        page.text.session?.flush()
        wait(0.5)
        let properties = try status.enumerated().map { index, now in
            let new = page.text.string.replacingOccurrences(of: "status: \(was)\n", with: "status: \(now)\n")
            was = now
            defer { wait(0.3) }
            return try time {
                if index.isMultiple(of: 2) { try XCTUnwrap(page.text.session).rewrite { _ in new } } else { try writeElsewhere(new, on: page) }
                page.window.displayIfNeeded()
            }
        }
        print("[e2e] a property in \(properties) ms")
        XCTAssertTrue(page.text.string.contains("status: active\n"))
        // Words taken out, and what an agent does: a property and a line at the end.
        func elsewhere(_ change: (Int, NSString) -> String) throws -> [Double] {
            try (1...5).map { round in
                let new = change(round, page.text.string as NSString)
                defer { wait(0.3) }
                return try time { try writeElsewhere(new, on: page); page.window.displayIfNeeded() }
            }
        }
        let shorter = try elsewhere { round, text in text.replacingCharacters(in: text.range(of: "Words of part \(round), tide after tide"), with: "Words") }
        let apart = try elsewhere { round, text in
            text.replacingCharacters(in: text.range(of: "status: "), with: "status: \(round)") + "Line \(round)\n"
        }
        print("[e2e] shorter in \(shorter) ms, a property and the end in \(apart) ms")
        XCTAssertTrue(page.text.string.hasSuffix("Line 4\nLine 5\n"))
        XCTAssertLessThan(median(apart), 50)
        XCTAssertLessThan(median(properties), 50)
        XCTAssertLessThan(median(writes), 50)
        XCTAssertLessThan(median(keys), 16)
        XCTAssertLessThan(median(frames), 8.3)
    }

    /// The page leaves the window, is written elsewhere, and comes back.
    func testTheEndIsInSightWhenThePageComesBack() throws {
        for way in ["outline", "keys", "scroller"] {
            let changes: [Change?] = way == "outline" ? [nil, .word, .partLess] : [.word]
            for change in changes {
                let page = try page(briefing, size: Self.narrow), content = try XCTUnwrap(page.window.contentView)
                try goToTheEnd(page, by: way)
                let start = try place((page.text.string as NSString).range(of: "Task 1 before"), on: page)
                page.window.contentView = NSView()
                wait(0.3)
                if let change { try writeElsewhere(changed(page.text.string, change), on: page) }
                wait(0.3)
                let step = "\(way), away and back, \(change.map { "\($0)" } ?? "not written")"
                page.window.contentView = content
                wait(0.6)
                expectWords(page, step)
                let task = (page.text.string as NSString).range(of: "Task 1 before")
                XCTAssertEqual(try place(task, on: page), start, accuracy: 2, "\(step): the line stays")
            }
        }
    }

    /// The line is there as the page comes back, and the page is never taller
    /// than its text. TextKit can know less of the text's height than there is
    /// until its last lines are on screen, and keep some of them in their old
    /// places: a page cut short by either one stayed some lines lower.
    func testThePageComesBackToItsLineAtOnce() throws {
        for change in [.partLess, .everyPart] as [Change] {
            for knowsHalf in [false, true] {
                let page = try page(briefing, size: Self.narrow), content = try XCTUnwrap(page.window.contentView)
                try goToTheEnd(page, by: "outline")
                func task() throws -> CGFloat { try place((page.text.string as NSString).range(of: "Task 1 before"), on: page) }
                let start = try task(), step = "\(change)\(knowsHalf ? ", half the height known" : "")"
                page.window.contentView = NSView()
                wait(0.3)
                try writeElsewhere(changed(page.text.string, change), on: page)
                wait(0.3)
                let taken = try heights(of: page) {
                    let comeBack = { page.window.contentView = content }
                    if knowsHalf { try withHalfTheHeightKnown(comeBack) } else { comeBack() }
                    XCTAssertEqual(try task(), start, accuracy: 2, "\(step): the line is back at once")
                    wait(0.6)
                }
                XCTAssertEqual(try task(), start, accuracy: 2, "\(step): the line stays")
                // Room to scroll to the line may go past the end by a margin.
                XCTAssertLessThan(try XCTUnwrap(taken.max()), page.text.frame.height + 20, "\(step): no room under the text, of \(taken)")
            }
        }
    }

    /// The window's lower edge pulled down and up again near the note's end:
    /// with more in sight the page ends before the line is at its place, and
    /// rests there; with less, the line is back.
    func testALineNearTheEndComesBackWithTheWindowsHeight() throws {
        let page = try page(briefing, size: Self.narrow), content = try XCTUnwrap(page.window.contentView)
        try goToTheEnd(page, by: "outline")
        func task() throws -> CGFloat { try place((page.text.string as NSString).range(of: "Task 1 before"), on: page) }
        let start = try task()
        page.window.contentView = NSView()
        wait(0.3)
        page.window.contentView = content
        wait(0.6)
        page.window.perform(NSSelectorFromString("_startLiveResize"))
        page.window.setContentSize(NSSize(width: Self.narrow.width, height: Self.narrow.height + 200))
        wait(0.4)
        XCTAssertGreaterThan(try task(), start + 100, "taller: the page ends first")
        XCTAssertEqual(heights(of: page, during: { wait(0.5) }), [], "taller: the page rests")
        page.window.setContentSize(Self.narrow)
        wait(0.4)
        page.window.perform(NSSelectorFromString("_endLiveResize"))
        wait(0.4)
        XCTAssertEqual(try task(), start, accuracy: 2, "as tall as before: the line is back")
    }

    /// `body` while TextKit knows half of any text's height.
    private func withHalfTheHeightKnown(_ body: () -> Void) throws {
        let getter = #selector(getter: NSTextLayoutManager.usageBoundsForTextContainer)
        let method = try XCTUnwrap(class_getInstanceMethod(NSTextLayoutManager.self, getter))
        let whole = unsafeBitCast(method_getImplementation(method), to: (@convention(c) (AnyObject, Selector) -> CGRect).self)
        let half: @convention(block) (AnyObject) -> CGRect = { manager in
            var bounds = whole(manager, getter)
            bounds.size.height /= 2
            return bounds
        }
        let textKits = method_setImplementation(method, imp_implementationWithBlock(half))
        defer { imp_removeBlock(method_setImplementation(method, textKits)) }
        body()
    }

    /// A link to a heading opens it in a page that is away, and had come back
    /// to its line before.
    func testAHeadingOpenedWhileThePageIsAway() throws {
        let page = try page(briefing, size: Self.narrow), content = try XCTUnwrap(page.window.contentView)
        try goToTheEnd(page, by: "keys")
        let title = (page.text.string as NSString).range(of: "## 3.")
        for isOpened in [false, true] {
            page.window.contentView = NSView()
            wait(0.3)
            if isOpened { try XCTUnwrap(page.text.session).reveal(title.location) }
            page.window.contentView = content
            wait(0.6)
        }
        XCTAssertTrue(page.clip.bounds.intersects(try XCTUnwrap(page.text.firstRectForLine(title))), "the heading is in sight, the page at \(page.clip.bounds.minY)")
    }

    /// Whatever scrolled the page under its text's end, words come into sight.
    func testAPageUnderItsTextComesBackToIt() throws {
        for past in [6_000.0, 9_000, 20_000] {
            let page = try page(briefing, size: Self.narrow)
            page.clip.setBoundsOrigin(NSPoint(x: 0, y: past))
            page.text.enclosingScrollView?.reflectScrolledClipView(page.clip)
            wait(0.5)
            expectWords(page, "at \(past)")
        }
    }
}
