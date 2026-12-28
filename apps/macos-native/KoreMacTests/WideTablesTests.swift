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
        let strips = laid.compactMap(\.subviews.first)
        try scroll().move(to: 60)
        XCTAssertTrue(strips.allSatisfy { $0.frame.minX == -60 }, "every row moves by the same")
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

    /// The caret's row shows its Markdown; the others stay where they are
    /// scrolled, and the table follows the caret to its column.
    func testTheTableFollowsTheCaret() throws {
        let scroll = try scroll(), storage = try XCTUnwrap(view.textStorage)
        let december = NSRange(location: text.range(of: "b2m11").location + 1, length: 0)
        view.setSelectedRange(december)
        styler.moveCaret(to: december.location, in: storage)
        XCTAssertEqual(scroll.offset, scroll.farthest, accuracy: 1, "its last column shows")
        XCTAssertNil(try row("b2m11").cells)
        XCTAssertNotNil(try row("b3m11").cells)
        XCTAssertTrue(try row("b3m11").scroll === scroll)
        view.setSelectedRange(NSRange(location: text.range(of: "bed 3").location, length: 0))
        XCTAssertEqual(scroll.offset, 0, accuracy: 1)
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

    /// Moving a table draws nothing again: a frame of it is far inside 8.3 ms.
    /// Counted is the main thread's own work: `flush` also waits for the
    /// window server, which draws in software on a virtual Mac and takes as
    /// long as the machine is busy, whatever the table does.
    func testAScrollKeepsUp() throws {
        let scroll = try scroll()
        var work: [Double] = [], whole: [Double] = []
        for step in 1...120 {
            let began = DispatchTime.now().uptimeNanoseconds, worked = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            scroll.move(to: scroll.farthest * CGFloat(step) / 120)
            window.displayIfNeeded()
            CATransaction.flush()
            work.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - worked) / 1e6)
            whole.append(Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6)
        }
        work.sort()
        whole.sort()
        let told = "wide_table_scroll_ms work \(work[60]) p95 \(work[114]), with the window server \(whole[60]) p95 \(whole[114])"
        print(told)
        XCTAssertLessThan(work[60], 8.3, told)
    }

    /// Probe, taken out again: who has the cells drawn again.
    func testProbeWhereAScrollGoes() throws {
        let scroll = try scroll(), stage = try XCTUnwrap(view.wideTables).stage
        let rows = stage.room.subviews, strips = rows.compactMap(\.subviews.first), cells = strips.flatMap(\.subviews)
        func cpu() -> UInt64 { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }
        func run(_ name: String, _ move: (CGFloat) -> Void) {
            var frames: [Double] = []
            for step in 0..<240 {
                let at = cpu()
                move(scroll.farthest * CGFloat(step % 120) / 120)
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                CATransaction.flush()
                frames.append(Double(cpu() - at) / 1e6)
            }
            frames.sort()
            print("wide_table_probe \(name): " + String(format: "median %.2f p95 %.2f", frames[120], frames[228]))
        }
        func ways() {
            for mode in 0...3 {
                StageProbe.mode = mode
                scroll.move(to: 0)
                CATransaction.flush()
                (StageProbe.counts, StageProbe.stacks) = ([:], [:])
                run("mode \(mode)") { scroll.move(to: $0) }
                let draws = StageProbe.counts.filter { $0.key.hasPrefix("draw") }
                print("wide_table_probe mode \(mode) draws \(draws.values.reduce(0, +)), others \(StageProbe.counts.filter { !$0.key.hasPrefix("draw") })")
                guard mode == 0 else { continue }
                for (name, count) in draws.sorted(by: { $0.value > $1.value }).prefix(8) { print("wide_table_probe   \(count) \(name)") }
                for (stack, count) in StageProbe.stacks.filter({ !$0.key.hasPrefix("draw") }).sorted(by: { $0.value > $1.value }).prefix(6) { print("wide_table_probe   asked \(count) \(stack)") }
            }
            StageProbe.mode = 0
        }
        print("wide_table_probe rows \(rows.count) columns \(scroll.edges) offset \(scroll.offset) width \(scroll.width)")
        _ = cells
        ways()
    }
}
