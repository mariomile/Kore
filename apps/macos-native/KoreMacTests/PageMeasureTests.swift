import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// A page answers for its own size and place: nothing walks the views in the
/// sections over and under its text to find them out.
@MainActor final class PageMeasureTests: XCTestCase {
    /// Counts how often the window looks for a point in the foot.
    private final class Probe: NSView {
        static var asked = 0
        override func hitTest(_ point: NSPoint) -> NSView? { Self.asked += 1; return super.hitTest(point) }
    }

    private struct ProbeRow: NSViewRepresentable {
        func makeNSView(context: Context) -> Probe { Probe() }
        func updateNSView(_ view: Probe, context: Context) {}
    }

    private let vault = Vault(root: FileManager.default.temporaryDirectory.appendingPathComponent("kore-measure-\(UUID().uuidString)"))

    override func tearDown() async throws { try? FileManager.default.removeItem(at: vault.root) }

    private func page(_ paragraphs: Int, foot: some View) async throws -> MacNoteTextView {
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
        let lines = (1...paragraphs).map { ($0 % 10 == 1 ? "## Part \($0)\n\n" : "") + "Line \($0) of the harbour log" + String(repeating: ", tide after tide", count: $0 % 7) + "." }
        try ("# Harbour log\n\n" + lines.joined(separator: "\n\n")).write(to: vault.url(for: "Made up.md"), atomically: true, encoding: .utf8)
        let editor = MacEditor(path: "Made up.md", vault: vault, header: Text("Over the text").padding(9.5), footer: AnyView(foot),
                               titleAccessory: AnyView(Text("status: active").frame(height: 41)))
        let window = LiveWindow.make(editor, size: NSSize(width: 900, height: 600), in: self)
        try await LiveWindow.live(0.8)
        return try XCTUnwrap(window.contentView.flatMap(Self.find))
    }

    private static func find(_ view: NSView) -> MacNoteTextView? { (view as? MacNoteTextView) ?? view.subviews.lazy.compactMap(find).first }

    /// A short note's editor under its outline, which reads `note`.
    private func outlined(_ note: PageText) async throws -> (window: NSWindow, view: MacNoteTextView) {
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
        let path = "Harbour.md", handle = EditorHandle()
        try "# Harbour\n\nBoats".write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let editor = MacEditor(path: path, vault: vault, header: EmptyView(), handle: handle)
            .overlay { OutlineFromText(note: note, path: path, title: "Harbour", handle: handle) }
        let window = LiveWindow.make(editor, size: NSSize(width: 900, height: 600), in: self)
        try await LiveWindow.live(0.3)
        return (window, try XCTUnwrap(window.contentView.flatMap(Self.find)))
    }

    func testOnlyAMovingOutlineAsksForReadingOffsets() async throws {
        let note = PageText(), view = try await outlined(note).view
        XCTAssertNil(view.onReadingOffset)
        note.read("# Harbour\n\n## Tide\n\n## Weather")
        try await LiveWindow.live(0.4)
        XCTAssertNotNil(view.onReadingOffset)
        note.read("# Harbour\n\n## Weather")
        try await LiveWindow.live(0.6)
        XCTAssertNil(view.onReadingOffset)
    }

    func testOutlineFollowsItsEditorAndRevealsOnlyInItsPane() async throws {
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
        let path = "Harbour.md", text = "# Harbour\n\n## Tide\n\n## Weather"
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let left = EditorHandle(), right = EditorHandle()
        var readings: [Int] = []
        left.onReadingOffset = { readings.append($0) }
        let panes = HStack {
            MacEditor(path: path, vault: vault, header: EmptyView(), handle: left)
            MacEditor(path: path, vault: vault, header: EmptyView(), handle: right)
        }
        let window = LiveWindow.make(panes, size: NSSize(width: 900, height: 600), in: self)
        try await LiveWindow.live(0.3)
        let editor = try XCTUnwrap(left.session?.textView)
        let other = try XCTUnwrap(right.session?.textView)
        XCTAssertTrue(editor.window === window)
        XCTAssertFalse(readings.isEmpty)
        XCTAssertNil(other.onReadingOffset)
        let previous = other.selectedRange()
        let heading = (text as NSString).range(of: "## Weather")
        left.reveal(heading.location)
        XCTAssertTrue(NSLocationInRange(editor.selectedRange().location, heading))
        XCTAssertEqual(other.selectedRange(), previous)
        left.onReadingOffset = nil
        XCTAssertNil(editor.onReadingOffset)
    }

    /// Another tab and back: the page's view leaves the window and returns.
    func testAKeptPagesOutlineStillFollowsWhenItReturns() async throws {
        let note = PageText(), (window, view) = try await outlined(note)
        note.read("# Harbour\n\n## Tide\n\n## Weather")
        try await LiveWindow.live(0.4)
        let scroll = try XCTUnwrap(view.enclosingScrollView)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        XCTAssertTrue(view.scrollingPage)
        let page = window.contentView
        window.contentView = NSView()
        XCTAssertFalse(view.scrollingPage, "a detached page does not wait for the gesture to end")
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        try await LiveWindow.live(0.3)
        XCTAssertNil(view.onReadingOffset, "a page out of sight reads no place")
        window.contentView = page
        try await LiveWindow.live(0.3)
        XCTAssertNotNil(view.onReadingOffset)
    }

    func testOutlineDoesNotLayOutAJumpDuringLiveScrollAndCatchesUpOnRelease() async throws {
        let text = try await page(600, foot: Color.clear.frame(height: 84))
        let scroll = try XCTUnwrap(text.enclosingScrollView), clip = scroll.contentView
        var readings: [Int] = []
        text.onReadingOffset = { readings.append($0) }
        try await LiveWindow.live(0.1)
        let first = try XCTUnwrap(readings.last)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        clip.setBoundsOrigin(NSPoint(x: 0, y: (text.frame.height - clip.bounds.height) * 0.6))
        let viewport = text.embedRange
        let reading = text.readingOffset
        XCTAssertEqual(text.embedRange, viewport, "asking for the outline must not advance TextKit's viewport")
        if let reading {
            XCTAssertGreaterThan(reading, first)
            XCTAssertLessThan(reading, text.string.utf16.count, "a missing paragraph is not the end of the note")
        }
        await Task.yield()
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        try await LiveWindow.live(0.15)
        let settled = try XCTUnwrap(readings.last)
        XCTAssertGreaterThan(settled, first)
        XCTAssertLessThan(settled, text.string.utf16.count)
        XCTAssertEqual(settled, text.readingOffset)
    }

    func testGripFollowsTheHoveredParagraphAcrossItsWidth() async throws {
        let view = try await page(12, foot: EmptyView())
        let window = try XCTUnwrap(view.window)
        let text = try XCTUnwrap(view.textStorage?.mutableString)
        for number in [1, 2, 1] {
            let line = text.lineRange(for: text.range(of: "Line \(number) of"))
            let frame = try XCTUnwrap(view.firstLineFrame(line))
            for horizontal in [view.bounds.midX, view.bounds.maxX - 40] {
                let point = view.convert(NSPoint(x: horizontal, y: frame.midY), to: nil)
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
                view.mouseMoved(with: event)
                XCTAssertFalse(view.grip.isHidden)
                XCTAssertEqual(view.grip.line, line)
                XCTAssertNil(view.pointerInsertion, "a later drag or edit gets a fresh hit test")
            }
        }
    }

    func testASectionIsAsTallAsAutoLayoutWouldMakeIt() async throws {
        let words = String(repeating: "The boats went out before the light came up. ", count: 12)
        let text = try await page(3, foot: VStack(alignment: .leading) { Text(words).lineSpacing(3.3); ProbeRow().frame(height: 21) })
        for (name, section) in [("header", text.header), ("properties", text.titleAccessory), ("foot", text.footer)] {
            let section = try XCTUnwrap(section, name)
            XCTAssertGreaterThan(section.sectionHeight, 10, name)
            XCTAssertEqual(section.sectionHeight, section.fittingSize.height, accuracy: 0.5, name)
            XCTAssertEqual(section.frame.height, section.sectionHeight, accuracy: 0.5, "\(name): laid out at that height")
        }
    }

    /// The height is there before any layout, for a section that is hidden too.
    func testASectionKnowsItsNewHeightAtOnce() throws {
        let window = NSWindow(contentRect: NSRect(x: 80, y: 200, width: 400, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { @MainActor in window.close() }
        let column = ColumnWidth()
        func rows(_ count: Int) -> ColumnFrame<AnyView> {
            ColumnFrame(column: column, content: AnyView(VStack(spacing: 0) { ForEach(0..<count, id: \.self) { _ in Color.clear.frame(height: 30) } }))
        }
        for hidden in [false, true] {
            let section = ColumnHost(rootView: rows(1))
            section.sizingOptions = [.intrinsicContentSize]
            section.frame = NSRect(x: 0, y: 0, width: 400, height: 30)
            window.contentView?.addSubview(section)
            section.layoutSubtreeIfNeeded()
            section.isHidden = hidden
            for count in [4, 0, 2] {
                section.rootView = rows(count)
                XCTAssertEqual(section.sectionHeight, CGFloat(count) * 30, accuracy: 0.5, "\(count) rows, hidden: \(hidden)")
                XCTAssertEqual(section.sectionHeight, section.fittingSize.height, accuracy: 0.5, "\(count) rows, hidden: \(hidden)")
            }
            section.removeFromSuperview()
        }
    }

    func testAPageFillsItsPlace() async throws {
        let text = try await page(60, foot: Color.clear.frame(height: 84)), window = try XCTUnwrap(text.window)
        for size in [NSSize(width: 900, height: 600), NSSize(width: 640, height: 420), NSSize(width: 1_100, height: 700)] {
            window.setContentSize(size)
            try await LiveWindow.live(0.3)
            XCTAssertEqual(text.enclosingScrollView?.frame.size, window.contentView?.bounds.size, "asked for \(size)")
        }
    }

    /// The outline's section, all the way down: the paragraph AppKit finds at
    /// the same height, without the foot being asked where the point is.
    func testThePlaceBeingReadIsFoundInTheText() async throws {
        let text = try await page(120, foot: VStack { ForEach(0..<40) { _ in ProbeRow().frame(height: 20) } })
        let clip = try XCTUnwrap(text.enclosingScrollView).contentView, words = text.string as NSString
        text.textLayoutManager.map { $0.ensureLayout(for: $0.documentRange) }
        var told: [Int] = []
        text.onReadingOffset = { told.append($0) }
        let end = text.frame.height - clip.bounds.height
        for step in 0...8 {
            clip.setBoundsOrigin(NSPoint(x: 0, y: end * CGFloat(step) / 8))
            await Task.yield()
            try await Task.sleep(for: .milliseconds(40))
            Probe.asked = 0
            let offset = try XCTUnwrap(text.readingOffset), shown = text.visibleRect
            XCTAssertEqual(Probe.asked, 0, "step \(step): the foot was not hit-tested")
            let found = text.characterIndexForInsertion(at: NSPoint(x: shown.midX, y: shown.minY + shown.height / 3))
            if offset < words.length {
                XCTAssertEqual(offset, words.paragraphRange(for: NSRange(location: min(found, words.length - 1), length: 0)).location, "step \(step)")
            } else {
                XCTAssertEqual(found, words.length, "step \(step): past the text")
            }
        }
        XCTAssertGreaterThan(Set(told).count, 5, "the outline followed the page")
    }

    /// The scroller dragged far down a long note: the text there was never laid
    /// out, and it is not taken for the note's end.
    func testAJumpIntoTextNotLaidOutIsNotTheEnd() async throws {
        let text = try await page(600, foot: Color.clear.frame(height: 84))
        let clip = try XCTUnwrap(text.enclosingScrollView).contentView
        for part in [0.5, 0.2, 0.7] {
            clip.setBoundsOrigin(NSPoint(x: 0, y: (text.frame.height - clip.bounds.height) * part))
            let offset = try XCTUnwrap(text.readingOffset)
            XCTAssertGreaterThan(offset, 0, "at \(part)")
            XCTAssertLessThan(offset, text.string.utf16.count, "at \(part)")
        }
    }

    /// A note that ends right about where the page is read, and gets shorter:
    /// the place is a paragraph of the text there is now, or its end.
    func testThePlaceBeingReadFollowsANoteThatGetsShorter() async throws {
        let text = try await page(14, foot: Color.clear.frame(height: 40)), window = try XCTUnwrap(text.window)
        for height in [600.0, 1_200, 2_000] {
            window.setContentSize(NSSize(width: 900, height: height))
            try await LiveWindow.live(0.2)
            let whole = text.string.utf16.count
            while text.string.utf16.count > 40 {
                let words = text.string as NSString
                let last = words.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: words.length - 1)).location
                text.insertText("", replacementRange: NSRange(location: last, length: words.length - last))
                let now = text.string as NSString, offset = try XCTUnwrap(text.readingOffset)
                XCTAssertTrue(offset == now.length || now.paragraphRange(for: NSRange(location: offset, length: 0)).location == offset, "\(offset) of \(now.length), window \(height)")
                await Task.yield()
            }
            // In the smallest window the title's room holds the last line there.
            if height > 600 { XCTAssertEqual(text.readingOffset, text.string.utf16.count, "the text ends above it, window \(height)") }
            while let undo = text.undoManager, undo.canUndo { undo.undo() }
            XCTAssertEqual(text.string.utf16.count, whole, "window \(height)")
        }
    }
}
