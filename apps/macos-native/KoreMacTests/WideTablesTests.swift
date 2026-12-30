import AppKit
import XCTest
@testable import Kore_Native

/// A table with more columns than the page scrolls sideways: its words, a
/// click and the caret find each other wherever it is scrolled.
@MainActor
final class WideTablesTests: XCTestCase {
    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    private static let note = "Over it.\n\n| Bed | " + months.joined(separator: " | ") + " |\n|---|" + String(repeating: "---|", count: 12) + "\n"
        + (1...4).map { bed in "| bed \(bed) | " + months.indices.map { "b\(bed)m\($0)" }.joined(separator: " | ") + " |\n" }.joined() + "\nUnder it.\n"

    private var view: MacNoteTextView!
    private var styler: MacMarkdownStyler!
    private var layout: MacEditorLayout!
    /// The page has a part on screen only in a window.
    private var window: NSWindow!
    private var text: NSString { view.string as NSString }

    override func setUp() async throws { try open() }

    private func open() throws {
        styler = MacMarkdownStyler()
        layout = MacEditorLayout()
        styler.titleFromFirstHeading = false
        view = MacNoteTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: 0, y: 0, width: 360, height: 900)
        view.textContainer?.lineFragmentPadding = 0
        view.textLayoutManager?.delegate = layout
        layout.host = view
        view.textStorage?.delegate = styler
        styler.setColumnWidth(360, in: try XCTUnwrap(view.textStorage))
        view.string = Self.note
        window?.close()
        window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let page = try XCTUnwrap(view.textLayoutManager)
        page.ensureLayout(for: page.documentRange)
        page.textViewportLayoutController.layoutViewport()
        view.placeWideTables()
    }

    override func tearDown() async throws {
        window?.close()
        (view, styler, layout, window) = (nil, nil, nil, nil)
    }

    private func row(_ words: String) throws -> MacTableRow { try XCTUnwrap(view.tableRow(at: text.range(of: words).location)) }
    private func scroll() throws -> TableScroll { try XCTUnwrap(row("bed 1").scroll) }
    private func rect(_ words: String) -> CGRect? { view.cellBoxes(for: text.range(of: words))?.first { $0.width > 1 } }

    func testItsWordsMoveTogetherAndLeaveAtThePagesEdge() throws {
        let scroll = try scroll()
        XCTAssertGreaterThan(scroll.farthest, 100)
        XCTAssertNil(rect("December"), "off the page")
        let march = try XCTUnwrap(rect("March"))
        scroll.move(to: 40)
        XCTAssertEqual(try XCTUnwrap(rect("March")).minX, march.minX - 40, accuracy: 0.5)
        scroll.move(to: scroll.farthest)
        XCTAssertNotNil(rect("December"))
        XCTAssertNil(rect("bed 1"), "off the page on the other side")
    }

    /// Header and rows but the dashes, drawn and in place.
    func testEachRowIsLaidOverItsLine() throws {
        let laid = try XCTUnwrap(view.wideTables).stage.room.subviews.filter { $0.frame.height > 1 }.sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertEqual(laid.count, 5)
        for (above, under) in zip(laid, laid.dropFirst()) { XCTAssertEqual(above.frame.maxY, under.frame.minY, accuracy: 1.1, "a gap between two rows") }
        let first = try XCTUnwrap(rect("bed 1"))
        XCTAssertTrue(laid.contains { $0.frame.contains(CGPoint(x: first.midX, y: first.midY)) })
        try scroll().move(to: 60)
        XCTAssertTrue(laid.allSatisfy { abs(($0.layer?.sublayers?.first?.frame.minX ?? 0) + 60) < 0.51 }, "every row moves by the same")
    }

    func testAClickFindsTheWordsUnderIt() throws {
        let scroll = try scroll()
        scroll.move(to: scroll.farthest)
        let words = text.range(of: "b2m11"), frame = try XCTUnwrap(rect("b2m11"))
        let point = NSPoint(x: frame.midX, y: frame.midY), index = view.characterIndexForInsertion(at: point)
        XCTAssertTrue(index > words.location && index < NSMaxRange(words), "\(index) outside \(words)")
        XCTAssertTrue(view.wideTable(at: point) === scroll, "two fingers there move the table")
        XCTAssertNil(view.wideTable(at: NSPoint(x: point.x, y: 2)))
    }

    /// The caret's row stays a row of the table, which follows the caret to
    /// its column.
    func testTheTableFollowsTheCaret() throws {
        let scroll = try scroll(), storage = try XCTUnwrap(view.textStorage)
        let december = NSRange(location: text.range(of: "b2m11").location + 1, length: 0)
        view.setSelectedRange(december)
        styler.moveCaret(to: december.location, in: storage)
        XCTAssertEqual(scroll.offset, scroll.farthest, accuracy: 1, "its last column shows")
        XCTAssertNotNil(try row("b2m11").cells)
        XCTAssertTrue(try row("b2m11").scroll === scroll)
        let caret = try XCTUnwrap(view.caretInCells()), words = try XCTUnwrap(rect("b2m11"))
        XCTAssertTrue(caret.height > 14 && caret.minX > words.minX && caret.minX < words.maxX, "\(caret) in \(words)")
        scroll.move(to: 0)
        XCTAssertEqual(view.caretInCells()?.height, 0, "off the page with its column")
        scroll.move(to: scroll.farthest)
        view.setSelectedRange(NSRange(location: text.range(of: "bed 3").location, length: 0))
        XCTAssertEqual(scroll.offset, 0, accuracy: 1)
    }

    /// A table that grew too wide while its header was over the window: the
    /// rows in sight say how far it is scrolled, also to the header that waits.
    func testAHeaderOverTheWindowScrollsWithItsRows() throws {
        let styler = MacMarkdownStyler(), storage = NSTextStorage()
        storage.delegate = styler
        styler.setColumnWidth(360, in: storage)
        let table = "| Bed | One | Two | Six |\n|---|---|---|---|\n" + (1...3).map { "| bed \($0) | potatoes | potatoes | potatoes |\n" }.joined()
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "Over it.\n\n\(table)\n| A | B |\n|---|---|\n| mint | sage |\n\nUnder it.\n")
        func at(_ words: String) -> Int { (storage.string as NSString).range(of: words).location }
        func scroll(_ words: String) -> TableScroll? { MacMarkdownStyler.tableRow(at: at(words), in: storage)?.scroll }
        XCTAssertNotNil(MacMarkdownStyler.tableRow(at: at("| Bed"), in: storage))
        styler.moveCaret(to: at("bed 2") + 5, in: storage)
        storage.replaceCharacters(in: NSRange(location: at("bed 2") + 5, length: 0), with: " strawberries-and-raspberries")
        XCTAssertNil(scroll("| bed 2"), "not under the caret")
        styler.windowStart = { at("| bed 2") }
        styler.moveCaret(to: at("Under"), in: storage)
        let shared = try XCTUnwrap(scroll("| bed 2"))
        XCTAssertTrue(scroll("| bed 3") === shared)
        XCTAssertNil(scroll("| Bed"), "over the window it waits")
        // Another table is styled in between: this one is read again.
        styler.moveCaret(to: at("mint"), in: storage)
        styler.moveCaret(to: at("bed 3"), in: storage)
        XCTAssertTrue(scroll("| bed 3") === shared)
        styler.moveCaret(to: at("mint"), in: storage)
        XCTAssertTrue(scroll("| bed 3") === shared)
        styler.styleUnseenLines(in: NSRange(location: 0, length: storage.length), of: storage)
        for row in ["| Bed", "| bed 1", "| bed 2", "| bed 3"] { XCTAssertTrue(scroll(row) === shared, row) }
    }

    /// As Find and the outline do, wherever the caret is.
    func testAskedToShowAPlaceItGoesToItsColumn() throws {
        let scroll = try scroll()
        view.scrollRangeToVisible(text.range(of: "December"))
        XCTAssertEqual(scroll.offset, scroll.farthest, accuracy: 1)
        view.scrollRangeToVisible(text.range(of: "January"))
        XCTAssertLessThan(scroll.offset, 100)
        XCTAssertNotNil(rect("January"))
    }

    /// The bar stands under the table, not at the window's foot, with the caret in its last row.
    func testTheBarStaysUnderTheTable() throws {
        let last = text.range(of: "b4m0")
        view.setSelectedRange(NSRange(location: last.location, length: 0))
        styler.moveCaret(to: last.location, in: try XCTUnwrap(view.textStorage))
        let page = try XCTUnwrap(view.textLayoutManager)
        page.ensureLayout(for: page.documentRange)
        page.textViewportLayoutController.layoutViewport()
        view.placeWideTables()
        let under = try XCTUnwrap(view.glyphRect(for: text.range(of: "Under it")))
        let stage = try XCTUnwrap(view.wideTables).stage
        stage.showBar(of: try scroll())
        let bars = stage.pressable
        XCTAssertFalse(bars.isEmpty)
        for bar in bars { XCTAssertLessThan(bar.frame.minY, under.minY) }
    }

    /// With the Markdown shown everywhere nothing is laid over it, and
    /// two fingers are the page's.
    func testShownMarkdownDoesNotScroll() throws {
        let before = UserDefaults.standard.object(forKey: MacAppearance.marksKey)
        UserDefaults.standard.set(MarkdownMarks.show.rawValue, forKey: MacAppearance.marksKey)
        defer { UserDefaults.standard.set(before, forKey: MacAppearance.marksKey) }
        try open()
        let storage = try XCTUnwrap(view.textStorage)
        styler.moveCaret(to: text.range(of: "bed 1").location, in: storage)
        styler.moveCaret(to: 0, in: storage)
        XCTAssertNil(try row("bed 1").scroll)
        XCTAssertNil(try row("bed 1").cells)
    }

    /// A picture of a line, as an agent's writing glows on it, has its words:
    /// nothing is laid over a picture.
    func testAPictureOfARowHasItsWords() throws {
        let layout = try XCTUnwrap(view.textLayoutManager), content = try XCTUnwrap(layout.textContentManager)
        let start = try XCTUnwrap(content.location(content.documentRange.location, offsetBy: text.range(of: "| bed 2").location))
        let line = try XCTUnwrap(layout.textLayoutFragment(for: start) as? MacMarkerFragment)
        let ink = { (isPicture: Bool) throws -> Int in
            let size = CGSize(width: 360, height: 60)
            let context = try XCTUnwrap(CGContext(data: nil, width: 360, height: 60, bitsPerComponent: 8, bytesPerRow: 1440, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            line.isPicture = isPicture
            line.draw(at: .zero, in: context)
            line.isPicture = false
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            return (0..<Int(size.width * size.height)).filter { bytes[$0 * 4 + 3] > 40 }.count
        }
        XCTAssertGreaterThan(try ink(true), 100)
        XCTAssertLessThan(try ink(false), 20, "drawn twice, once under the moving words")
    }

    /// Moving a table draws none of its words again: a frame of it is a small
    /// part of 8.3 ms. As views, whose frames moved, it took 4 to 5 ms.
    func testAScrollKeepsUp() throws {
        let scroll = try scroll()
        var frames: [Double] = []
        for step in 1...120 {
            let began = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            scroll.move(to: scroll.farthest * CGFloat(step) / 120)
            window.displayIfNeeded()
            CATransaction.flush()
            frames.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - began) / 1e6)
        }
        frames.sort()
        let told = "wide_table_scroll_ms median \(frames[60]) p95 \(frames[114]) max \(frames[119])"
        print(told)
        XCTAssertLessThan(frames[60], 2, told)
    }

    /// Whole words show where a click finds them, wherever the table is
    /// scrolled, and stand there in the picture of a dragged block too.
    func testTheWordsShowWhereTheyMoved() throws {
        window.appearance = NSAppearance(named: .aqua)
        let scroll = try scroll(), words = ["bed 2"] + Self.months.indices.map { "b2m\($0)" }
        for offset in [0, 41.3, 300.7, scroll.farthest] {
            scroll.move(to: offset)
            window.displayIfNeeded()
            CATransaction.flush()
            let found = words.compactMap(rect), middle = try XCTUnwrap(found.first).midY
            let row = try XCTUnwrap(view.wideTables?.stage.room.subviews.first { $0.frame.minY < middle && middle < $0.frame.maxY })
            // The drawings start at the row's own edge; words cut by the page's are left out.
            let places = found.map { $0.offsetBy(dx: -row.frame.minX, dy: 0) }.filter { $0.minX > 2 && $0.maxX < row.frame.width - 8 }
            XCTAssertGreaterThan(places.count, 1)
            let layer = try XCTUnwrap(row.layer), picture = try XCTUnwrap(view.picture(of: row.frame))
            for (shown, ink) in [
                ("on screen", try ink(row.frame.size) { layer.render(in: $0.cgContext) }),
                ("in a picture", try ink(row.frame.size) { _ in picture.draw(in: NSRect(origin: .zero, size: row.frame.size)) }),
            ] {
                for place in places {
                    let (left, right) = (Int(place.minX), Int(place.maxX))
                    XCTAssertGreaterThan(ink[(left - 1)...(left + 5)].reduce(0, +), 0, "no first letter at \(left), \(shown), scrolled \(offset)")
                    XCTAssertGreaterThan(ink[(right - 5)...(right + 1)].reduce(0, +), 0, "no last letter at \(right), \(shown), scrolled \(offset)")
                    XCTAssertEqual(ink[(right + 2)...(right + 5)].reduce(0, +), 0, "ink past the word at \(right), \(shown), scrolled \(offset)")
                }
            }
        }
    }

    /// How many dark points each point across a drawing has.
    private func ink(_ size: CGSize, _ draw: (NSGraphicsContext) -> Void) throws -> [Int] {
        let (width, height) = (Int(size.width), Int(size.height))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = graphics
        draw(graphics)
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return (0..<width).map { across in (0..<height).filter { bytes[($0 * width + across) * 4] < 170 }.count }
    }
}
