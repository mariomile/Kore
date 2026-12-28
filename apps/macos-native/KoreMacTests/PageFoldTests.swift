import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// Folding a section of the page (Mario 2026-12-22: the properties showed
/// over the text for a frame, and On this day dropped the page when it
/// closed): the page is right in the turn of the click, and only layers move.
@MainActor final class PageFoldTests: XCTestCase {
    @Observable final class Section {
        var rows = 1
        var top: CGFloat = 0
    }

    private struct Rows: View {
        let section: Section
        var body: some View {
            VStack(spacing: 0) {
                ForEach(0..<section.rows, id: \.self) { _ in Color.clear.frame(height: 30) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { section.top = $0 }
        }
    }

    private struct Page {
        let window: NSWindow
        let scroll: NSScrollView
        let text: MacNoteTextView
        let styler: MacMarkdownStyler
        let properties: Section
        let foot: Section
    }

    override func setUp() async throws { UserDefaults.standard.set(true, forKey: "KoreFullMotion") }
    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: "KoreFullMotion") }

    private func wait(_ seconds: TimeInterval = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// A note with a title, its properties under it and a section at its end.
    /// The title is a heading in the text or, for a note named by its file, in
    /// the `header` over it.
    private func page(lines: Int, header named: AnyView? = nil, footer content: AnyView? = nil) -> Page {
        let styler = MacMarkdownStyler()
        let text = MacNoteTextView(usingTextLayoutManager: true)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let scroll = PageScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        scroll.contentView = PageClipView()
        scroll.documentView = text
        text.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        text.textStorage?.delegate = styler
        text.string = (named == nil ? "# Title\n" : "") + (1...lines).map { "Line \($0)." }.joined(separator: "\n\n") + "\n"
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        text.onTitleGap = { [weak text] gap in
            guard let text, let storage = text.textStorage else { return }
            styler.titleGap = gap
            styler.restyleTitle(storage)
            text.placeEmbedsSoon()
        }
        let column = ColumnWidth(), properties = Section(), foot = Section()
        func host(_ content: AnyView) -> ColumnHost<ColumnFrame<AnyView>> {
            let host = ColumnHost(rootView: ColumnFrame(column: column, content: content))
            host.sizingOptions = [.intrinsicContentSize]
            host.landsFold = { [weak text] in text?.landFold() ?? false }
            return host
        }
        let footer = host(content ?? AnyView(Rows(section: foot)))
        if let named {
            let header = host(named)
            header.onResize = { [weak text] in text?.layoutColumn() }
            text.header = header
        } else {
            let accessory = host(AnyView(Rows(section: properties)))
            accessory.onResize = { [weak text] in text?.placeEmbedsSoon() }
            text.titleAccessory = accessory
        }
        footer.onResize = { [weak text] in text?.layoutColumn() }
        text.footer = footer
        window.orderFrontRegardless()
        wait(0.6)
        return Page(window: window, scroll: scroll, text: text, styler: styler, properties: properties, foot: foot)
    }

    private func top(of words: String, in text: MacNoteTextView) throws -> CGFloat {
        try XCTUnwrap(text.glyphRect(for: (text.string as NSString).range(of: words))).minY
    }

    private func moving(_ layer: CALayer?) -> Int {
        guard let layer else { return 0 }
        return (layer.isSettling ? 1 : 0) + (layer.sublayers ?? []).reduce(0) { $0 + moving($1) }
    }

    func testTheTextMakesRoomInTheTurnOfTheClick() throws {
        let page = page(lines: 60), text = page.text
        defer { page.window.close() }
        let accessory = try XCTUnwrap(text.titleAccessory)
        XCTAssertEqual(accessory.frame.height, 30, accuracy: 0.5)
        let before = try top(of: "Line 1.", in: text), height = text.frame.height

        PageFold.perform { page.properties.rows = 10 }
        XCTAssertEqual(accessory.frame.height, 300, accuracy: 0.5, "the rows have their room at once")
        XCTAssertEqual(try top(of: "Line 1.", in: text), before + 270, accuracy: 1, "the text is under them at once")
        XCTAssertGreaterThan(moving(text.layer), 3, "the lines travel there on their layers")
        XCTAssertNotNil(accessory.layer?.mask, "the rows show down to the travelling text")
        // The lines on their way out of the window are still drawn.
        let drawn = try XCTUnwrap(text.embedRange), last = NSMaxRange(drawn)
        let foot = try XCTUnwrap(text.glyphRect(for: NSRange(location: max(0, last - 2), length: 1))).maxY
        XCTAssertGreaterThanOrEqual(foot, text.visibleRect.maxY + 200)

        // A second click mid-flight.
        PageFold.perform { page.properties.rows = 1 }
        XCTAssertEqual(accessory.frame.height, 30, accuracy: 0.5)
        XCTAssertEqual(try top(of: "Line 1.", in: text), before, accuracy: 1)
        wait(1.5)
        XCTAssertNil(accessory.layer?.mask, "at rest nothing is masked")
        XCTAssertEqual(moving(text.layer), 0, "at rest nothing moves")
        XCTAssertEqual(text.frame.height, height, accuracy: 2, "the page is as long as it was")
    }

    /// The title over the properties is the one thing a fold leaves alone:
    /// drawn again and again on the way, it never changes. The note's own
    /// head, since what moved the title was how its lines share their room.
    func testTheTitleStaysStillInEveryFrame() throws {
        let path = "Fold \(UUID().uuidString).md", prefs = PropertyPanelPrefs.shared, note = PageText()
        note.read("---\nowner: Lina\nlanguage: it\nrelated:\n---\nBody.\n")
        let head = NoteHeader(path: path, title: "Harbour plan", note: note, handle: EditorHandle())
        let page = page(lines: 60, header: AnyView(head.environment(MacSession.current ?? MacSession()).environment(emptyStore()))), text = page.text
        defer {
            page.window.close()
            if prefs.isFolded(path) { prefs.toggleFold(path) }
        }
        let header = try XCTUnwrap(text.header), open = header.frame.height
        func title() throws -> [UInt8] {
            let place = NSRect(x: header.frame.minX, y: header.frame.minY, width: 200, height: 76)
            let map = try XCTUnwrap(text.bitmapImageRepForCachingDisplay(in: place))
            text.cacheDisplay(in: place, to: map)
            return Array(UnsafeBufferPointer(start: try XCTUnwrap(map.bitmapData), count: map.bytesPerRow * map.pixelsHigh))
        }
        let rest = try title()
        XCTAssertGreaterThan(Set(rest).count, 8, "the title is drawn")

        for (step, clicks) in [("close", 1), ("open", 1), ("quick", 3)] {
            for click in 1...clicks {
                PageFold.perform { prefs.toggleFold(path) }
                if prefs.isFolded(path) {
                    XCTAssertLessThan(header.frame.height, open - 60, "\(step): the page has its new height at once")
                } else {
                    XCTAssertEqual(header.frame.height, open, accuracy: 0.5, "\(step): the page has its new height at once")
                }
                let end = Date().addingTimeInterval(click == clicks ? 0.8 : 0.1)
                var frame = 0
                while Date() < end {
                    // Some pixels are drawn one level off from time to time; a point's move changes them whole.
                    let moved = zip(try title(), rest).count { abs(Int($0) - Int($1)) > 40 }
                    XCTAssertEqual(moved, 0, "\(step), frame \(frame): the title is as it was")
                    wait(0.008)
                    frame += 1
                }
            }
        }
    }

    /// Hidden from the foot of a long panel scrolled past its top, the line
    /// that opens it again is still on screen.
    func testClosingAPanelScrolledPastItsTopKeepsItsLineInSight() throws {
        let page = page(lines: 60), text = page.text, clip = page.scroll.contentView
        defer { page.window.close() }
        let accessory = try XCTUnwrap(text.titleAccessory)
        PageFold.perform { page.properties.rows = 16 }
        wait(1)
        clip.setBoundsOrigin(NSPoint(x: 0, y: accessory.frame.maxY - 60))
        page.scroll.reflectScrolledClipView(clip)
        wait()
        PageFold.perform { page.properties.rows = 1 }
        XCTAssertTrue(clip.bounds.contains(accessory.frame.insetBy(dx: 0, dy: 1)), "\(accessory.frame) in \(clip.bounds)")
    }

    /// Closed while its rows are still coming up, the page stops there.
    func testClosingAtThePagesEndMidwayStopsThePage() throws {
        let page = page(lines: 40), text = page.text, clip = page.scroll.contentView
        defer { page.window.close() }
        let footer = try XCTUnwrap(text.footer)
        clip.setBoundsOrigin(NSPoint(x: 0, y: text.frame.height - clip.bounds.height))
        page.scroll.reflectScrolledClipView(clip)
        wait()
        PageFold.perform(.foot) { page.foot.rows = 12 }
        wait(0.1)
        PageFold.perform(.foot) { page.foot.rows = 1 }
        let place = footer.frame.minY - clip.bounds.minY
        wait(0.6)
        XCTAssertEqual(footer.frame.minY - clip.bounds.minY, place, accuracy: 1)
    }

    /// The rows ask it only for the look of a note: no file is read.
    private func emptyStore() -> VaultStore {
        VaultStore(vault: Vault(root: FileManager.default.temporaryDirectory.appending(path: "fold-\(UUID().uuidString)")), id: UUID().uuidString)
    }

    /// Incoming backlinks (it dropped in two movements, and
    /// its titles stayed when it closed): one click is one new height, and
    /// folded only its header line is left.
    func testTheBacklinksOpenAndCloseInOneStep() throws {
        let session = MacSession.current ?? MacSession(), wasOpen = session.backlinksOpen
        defer { session.backlinksOpen = wasOpen }
        session.backlinksOpen = false
        let links = (1...3).map { number in
            Backlink(note: NoteSummary(path: "Berth \(number).md", title: "Berth \(number)", preview: "", modified: Date(), folder: ""),
                     quotes: [SourceQuote(offset: 0, pieces: [.words("Moored beside "), .here("Harbour plan"), .words(" all week")])], date: Date(timeIntervalSince1970: Double(number)))
        }
        let page = page(lines: 5, footer: AnyView(IncomingBacklinks(page: "Harbour plan.md", links: links).environment(session).environment(emptyStore())))
        defer { page.window.close() }
        let footer = try XCTUnwrap(page.text.footer), closed = footer.frame.height
        XCTAssertLessThan(closed, MacTokens.space8 + 40, "folded, the header line is all there is")
        func press() -> CGFloat {
            PageFold.perform(.foot) { session.backlinksOpen.toggle() }
            return footer.frame.height
        }
        let open = press()
        XCTAssertGreaterThan(open, closed + 90, "each source has its title and its line in the turn of the click")
        wait(1)
        XCTAssertEqual(footer.frame.height, open, accuracy: 0.5, "nothing comes in after it")
        XCTAssertEqual(press(), closed, accuracy: 0.5, "folded in the turn of the click")
        wait(1)
        XCTAssertEqual(footer.frame.height, closed, accuracy: 0.5)
        // Clicks one after the other, each before the last has settled.
        for turn in 1...6 {
            XCTAssertEqual(press(), turn % 2 == 1 ? open : closed, accuracy: 0.5, "click \(turn)")
            wait(0.08)
        }
        wait(1)
        XCTAssertEqual(footer.frame.height, closed, accuracy: 0.5)
    }

    /// Sources read from the vault that reach the page long after it opened,
    /// as on a busy Mac. Each brings its lines with it and no row reads any of
    /// its own, so the section opens whole and nothing moves after it.
    func testBacklinksThatComeLateOpenWhole() throws {
        let session = MacSession.current ?? MacSession(), wasOpen = session.backlinksOpen
        let root = FileManager.default.temporaryDirectory.appending(path: "fold-late-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            session.backlinksOpen = wasOpen
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        session.backlinksOpen = false
        let home = NoteSummary(path: "Harbour plan.md", title: "Harbour plan", preview: "", modified: Date(), folder: "")
        try "# Harbour plan\n".write(to: root.appending(path: home.path), atomically: true, encoding: .utf8)
        for number in 1...3 {
            let words = "# Berth \(number)\n\nMoored beside [[Harbour plan]] all week.\n\nNew ropes for [[Harbour plan]] on Friday.\n"
            try words.write(to: root.appending(path: "Berth \(number).md"), atomically: true, encoding: .utf8)
        }
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString), links = NoteLinks()
        let page = page(lines: 5, footer: AnyView(NoteFoot(path: home.path, links: links).environment(session).environment(store)))
        defer { page.window.close() }
        let footer = try XCTUnwrap(page.text.footer), clip = page.scroll.contentView

        wait(1.2)
        var isRead = false
        Task {
            await links.load(home, from: store, session: session)
            isRead = true
        }
        let deadline = Date().addingTimeInterval(10)
        while !isRead, Date() < deadline { wait(0.02) }
        XCTAssertEqual(links.incoming.map(\.quotes.count), [2, 2, 2])
        wait(0.6)
        let closed = footer.frame.height
        PageFold.perform(.foot) { session.backlinksOpen = true }
        let open = footer.frame.height, top = footer.frame.minY
        XCTAssertGreaterThan(open, closed + 90, "each source has its title and its lines in the turn of the click")
        for tenth in 1...12 {
            wait(0.1)
            XCTAssertEqual(footer.frame.height, open, accuracy: 0.5, "\(tenth) tenths later")
            XCTAssertEqual(footer.frame.minY, top, accuracy: 0.5, "\(tenth) tenths later")
        }
        XCTAssertGreaterThanOrEqual(clip.bounds.maxY, footer.frame.maxY, "the page came up to show all of it")
    }

    /// Another app writing for hours held the open page's links back for as
    /// long, and a mention linked meanwhile stayed on its spinner.
    func testLinksWaitForARunOfChangesButNotForLong() {
        XCTAssertFalse(NoteLinks.waits(sinceAsked: 60, sinceRead: 60, linking: false), "a change alone")
        XCTAssertTrue(NoteLinks.waits(sinceAsked: 1, sinceRead: 1, linking: false), "one in a run")
        XCTAssertFalse(NoteLinks.waits(sinceAsked: 1, sinceRead: 11, linking: false), "a run that never ends")
        XCTAssertFalse(NoteLinks.waits(sinceAsked: 1, sinceRead: 1, linking: true), "the person's own click")
    }

    /// Sixty sources of eight lines: the click builds what the window can
    /// show, the rest comes only as the page is scrolled to it.
    func testALongListIsBuiltAsThePageIsScrolled() throws {
        let session = MacSession.current ?? MacSession(), wasOpen = session.backlinksOpen
        defer { session.backlinksOpen = wasOpen }
        session.backlinksOpen = false
        let links = (1...60).map { number in
            Backlink(note: NoteSummary(path: "Berth \(number).md", title: "Berth \(number)", preview: "", modified: Date(), folder: ""),
                     quotes: (0..<8).map { SourceQuote(offset: $0, pieces: [.words("Moored beside "), .here("Harbour plan")]) }, date: Date(timeIntervalSince1970: Double(number)))
        }
        let page = page(lines: 5, footer: AnyView(IncomingBacklinks(page: "Harbour plan.md", links: links).environment(session).environment(emptyStore())))
        defer { page.window.close() }
        let footer = try XCTUnwrap(page.text.footer), clip = page.scroll.contentView
        PageFold.perform(.foot) { session.backlinksOpen = true }
        XCTAssertGreaterThan(footer.frame.maxY, clip.bounds.height, "the click fills the window")
        wait(2)
        let rest = footer.frame.height
        wait(1)
        XCTAssertEqual(footer.frame.height, rest, accuracy: 0.5, "nothing is built out of reach")
        func scrollToEnd() {
            clip.setBoundsOrigin(NSPoint(x: 0, y: max(0, page.text.frame.height - clip.bounds.height)))
            page.scroll.reflectScrolledClipView(clip)
        }
        scrollToEnd()
        wait(1)
        XCTAssertGreaterThan(footer.frame.height, rest + clip.bounds.height / 2, "more comes before the page's end does")
        for _ in 0..<60 { scrollToEnd(); wait(0.1) }
        let whole = footer.frame.height
        scrollToEnd()
        wait(0.5)
        XCTAssertEqual(footer.frame.height, whole, accuracy: 0.5, "the whole list is there in the end")
        XCTAssertGreaterThan(whole, 60 * 8 * 20, "with every line")
    }

    /// One source folded, at the end of a page scrolled all the way down: its
    /// lines go, and its row stays under the pointer.
    func testFoldingOneSourceLeavesItsRowInPlace() throws {
        let session = MacSession.current ?? MacSession(), wasOpen = session.backlinksOpen, home = "Fold flow.md"
        session.backlinksOpen = true
        let links = (1...12).map { number in
            Backlink(note: NoteSummary(path: "Berth \(number).md", title: "Berth \(number)", preview: "", modified: Date(), folder: ""),
                     quotes: [SourceQuote(offset: 0, pieces: [.words("Moored beside "), .here("Harbour plan")])], date: Date(timeIntervalSince1970: Double(number)))
        }
        defer {
            session.fold(links.map(\.id), on: home, false)
            session.backlinksOpen = wasOpen
        }
        let page = page(lines: 40, footer: AnyView(IncomingBacklinks(page: home, links: links).environment(session).environment(emptyStore())))
        defer { page.window.close() }
        let footer = try XCTUnwrap(page.text.footer), clip = page.scroll.contentView, full = footer.frame.height
        clip.setBoundsOrigin(NSPoint(x: 0, y: max(0, page.text.frame.height - clip.bounds.height)))
        page.scroll.reflectScrolledClipView(clip)
        wait()
        let place = footer.frame.minY - clip.bounds.minY
        session.fold([links[11].id], on: home, true)
        XCTAssertLessThan(footer.frame.height, full - 20, "its lines go in the turn of the click")
        XCTAssertEqual(footer.frame.minY - clip.bounds.minY, place, accuracy: 1, "the page stays still")
        wait(0.6)
        XCTAssertEqual(footer.frame.minY - clip.bounds.minY, place, accuracy: 1)
        session.fold([links[11].id], on: home, false)
        XCTAssertEqual(footer.frame.height, full, accuracy: 0.5)
        wait(0.6)
        XCTAssertEqual(footer.frame.minY - clip.bounds.minY, place, accuracy: 1, "nor does it move when they come back")
    }

    /// Content taller than its host hangs from the host's top.
    func testARowMoreNeverRisesOverWhatIsAbove() throws {
        let section = Section()
        let host = ColumnHost(rootView: ColumnFrame(column: ColumnWidth(), content: Rows(section: section)))
        host.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 30), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 30))
        window.contentView = holder
        host.frame = holder.bounds
        holder.addSubview(host)
        window.orderFrontRegardless()
        wait()
        let top = section.top
        section.rows = 10
        wait()
        XCTAssertEqual(host.fittingSize.height, 300, accuracy: 0.5, "the host still asks for its content's height")
        XCTAssertEqual(section.top, top, accuracy: 0.5)
    }

    func testClosingAtThePagesEndLeavesTheLineUnderThePointer() throws {
        let page = page(lines: 40), text = page.text, clip = page.scroll.contentView
        defer { page.window.close() }
        let footer = try XCTUnwrap(text.footer)
        func place() -> CGFloat { footer.frame.minY - clip.bounds.minY }
        func toEnd() {
            clip.setBoundsOrigin(NSPoint(x: 0, y: text.frame.height - clip.bounds.height))
            page.scroll.reflectScrolledClipView(clip)
            wait()
        }
        toEnd()
        let closed = text.frame.height, resting = place()
        PageFold.perform(.foot) { page.foot.rows = 12 }
        XCTAssertEqual(footer.frame.height, 360, accuracy: 0.5)
        wait(0.6)
        XCTAssertLessThan(place(), resting - 100, "the opened rows come up into view")
        toEnd()
        let before = place()
        PageFold.perform(.foot) { page.foot.rows = 1 }
        XCTAssertEqual(place(), before, accuracy: 1, "the line that was clicked stays where it was")
        wait()
        XCTAssertEqual(place(), before, accuracy: 1)
        // Scrolling up gives the room back.
        clip.setBoundsOrigin(NSPoint(x: 0, y: 40))
        page.scroll.reflectScrolledClipView(clip)
        wait()
        XCTAssertEqual(text.frame.height, closed, accuracy: 2)
    }
}
