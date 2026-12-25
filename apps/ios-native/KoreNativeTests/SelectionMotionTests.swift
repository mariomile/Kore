import SwiftUI
import XCTest
@testable import Kore_Native

/// What the screen shows, frame by frame, as a block gets selected and Done
/// lets it go: the bar's middle changes in place, and the text goes to its
/// new width without a jump.
@MainActor
final class SelectionMotionTests: XCTestCase {
    private var window: UIWindow!

    override func tearDown() async throws {
        BlockSelectionModel.shared.owner?.clear()
        EditorHarness.spin(0.1)
        window?.isHidden = true
        window = nil
    }

    // MARK: The page

    /// So many lines that a column 20 points narrower always adds some.
    private static let long = Array(repeating: "Some words that fill the line and run on to the next one.", count: 14).joined(separator: " ")
    private static let short = Array(repeating: "Short line", count: 8)

    /// The note page itself, on screen, a long way down a note: one short
    /// block, a paragraph that gets taller under it, and lines under that.
    private func openPage(named name: String = "Garden plan") throws -> (view: NoteTextView, selector: BlockSelector, held: Int) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-motion-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Projects"), withIntermediateDirectories: true)
        let around = Array(repeating: Self.long, count: 3) + Self.short, path = "Projects/\(name).md"
        try (["# \(name)"] + around + ["Held block", Self.long] + Self.short + around).joined(separator: "\n\n").write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: "selection-motion")
        let note = NoteSummary(path: path, title: name, preview: "", modified: Date(), folder: "Projects")
        show(NavigationStack { NoteEditorScreen(note: note, leaving: .constant(false)) }
            .environment(store).environment(KoreCloudSync(store: store)).environment(GitHubSync(store: store)))
        EditorHarness.spin(1)
        let view = try XCTUnwrap(EditorHarness.find(in: window)), selector = try XCTUnwrap((view.delegate as? NoteEditor.Coordinator)?.blockSelector)
        let held = (view.text as NSString).range(of: "Held block").location
        view.contentOffset.y = caret(held, in: view).minY - 150
        EditorHarness.spin(1)
        return (view, selector, held)
    }

    private func show(_ page: some View) {
        window = (try? EditorHarness.scene()).map { UIWindow(windowScene: $0) }
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: page)
        window.makeKeyAndVisible()
    }

    private func caret(_ offset: Int, in view: NoteTextView) -> CGRect {
        view.caretRect(for: view.position(from: view.beginningOfDocument, offset: offset)!)
    }

    // MARK: The film

    /// One frame of the window, a pixel a point.
    private struct Frame {
        let width: Int
        let height: Int
        let light: [UInt8]

        /// The columns of `area` with dark ink in them, or its rows.
        func ink(in area: CGRect, rows: Bool = false) -> IndexSet {
            var found = IndexSet()
            for row in Int(area.minY)..<min(height, Int(area.maxY)) {
                for column in Int(area.minX)..<min(width, Int(area.maxX)) where light[row * width + column] < 170 { found.insert(rows ? row : column) }
            }
            return found
        }
    }

    private func frame(_ image: UIImage) throws -> Frame {
        let drawn = try XCTUnwrap(image.cgImage)
        let context = try XCTUnwrap(CGContext(data: nil, width: drawn.width, height: drawn.height, bitsPerComponent: 8, bytesPerRow: drawn.width,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(drawn, in: CGRect(x: 0, y: 0, width: drawn.width, height: drawn.height))
        let light = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return Frame(width: drawn.width, height: drawn.height, light: Array(UnsafeBufferPointer(start: light, count: drawn.width * drawn.height)))
    }

    private func picture() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
    }

    /// What is on screen before `act`, then every frame until all is at rest.
    /// `each` runs after every one of them. With `KoreShotsDir` set, the
    /// pictures are kept there as `name`.
    @discardableResult
    private func film(_ name: String, _ act: () -> Void, each: () -> Void = {}) throws -> [Frame] {
        var pictures = [picture()]
        act()
        let end = Date().addingTimeInterval(1)
        while Date() < end {
            EditorHarness.spin(0.008)
            pictures.append(picture())
            each()
        }
        if let dir = ProcessInfo.processInfo.environment["KoreShotsDir"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for (index, picture) in pictures.enumerated() where index < 12 || index == pictures.count - 1 {
                try? picture.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(String(format: "motion-%@-%02d.png", name, index)))
            }
        }
        XCTAssertGreaterThan(pictures.count, 8, "\(name): enough frames to see it move")
        return try pictures.map(frame)
    }

    // MARK: The bar

    /// The bar between its way back and the middle of the screen.
    private var leftOfTheBar: CGRect {
        let top = window.safeAreaInsets.top
        return CGRect(x: 72, y: top + 4, width: window.bounds.midX - 72, height: 36)
    }

    /// The columns where a frame has words and the bar at rest, before and
    /// after, has none: words on their way across.
    private func strays(_ frames: [Frame]) -> [Int] {
        let rest = [frames[0], frames[frames.count - 1]].map { $0.ink(in: leftOfTheBar) }
        var home = IndexSet()
        for column in rest[0].union(rest[1]) { home.insert(integersIn: max(0, column - 6)...column + 6) }
        return frames.map { $0.ink(in: leftOfTheBar).subtracting(home).count }
    }

    /// Two toolbar items trading places, as the bar's middle once did.
    private struct TradedBar: View {
        @State private var blocks = BlockSelectionModel.shared

        var body: some View {
            NavigationStack {
                Color.white.toolbar {
                    if blocks.active {
                        ToolbarItem(placement: .principal) { BlockSelectionCount() }
                    } else {
                        ToolbarItem(placement: .principal) { Text("Garden plan").font(.kore(.headline)) }
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    /// The film sees what it is there to catch.
    func testTheFilmCatchesATitleThatSlidesIn() throws {
        let (_, selector, _) = try openPage()
        window.isHidden = true
        show(TradedBar())
        EditorHarness.spin(0.5)
        let frames = try film("traded") { BlockSelectionModel.shared.publish(.init(count: 1), from: selector) }
        XCTAssertGreaterThan(strays(frames).max() ?? 0, 0, "words cross the bar: \(strays(frames))")
        BlockSelectionModel.shared.release(selector)
    }

    func testTheBarsMiddleChangesInPlace() throws {
        var whole: Int?
        for name in ["Garden plan", "A garden plan with a name far longer than the bar can ever hold"] {
            let (_, selector, held) = try openPage(named: name)
            let short = name == "Garden plan"
            let selecting = try film(short ? "bar-select" : "bar-select-long") { selector.select(held) }
            XCTAssertEqual(strays(selecting), selecting.map { _ in 0 }, "\(name): the count comes in at the middle")
            // The count alone, around the middle of the screen.
            let top = window.safeAreaInsets.top + 4, middle = window.bounds.midX
            let count = selecting[selecting.count - 1].ink(in: CGRect(x: middle - 90, y: top, width: 180, height: 36))
            XCTAssertEqual(CGFloat((count.first ?? 0) + (count.last ?? 0)) / 2, middle, accuracy: 2, "\(name): centred on the screen")
            let width = (count.last ?? 0) - (count.first ?? 0)
            XCTAssertEqual(width, whole ?? width, accuracy: 1, "\(name): the count is never cut")
            whole = width
            let done = try film(short ? "bar-done" : "bar-done-long") { selector.clear() }
            XCTAssertEqual(strays(done), done.map { _ in 0 }, "\(name): the title comes back at the middle")
            window.isHidden = true
        }
    }

    // MARK: The text

    /// The selected block stays under the finger in every frame, and the page
    /// lands in its new layout in the turn of the tap.
    func testTheTextGoesToItsNewWidthWithoutAJump() throws {
        XCTAssertFalse(UIAccessibility.isReduceMotionEnabled, "with Reduce Motion on, nothing travels")
        let (view, selector, held) = try openPage()
        let place = { view.convert(self.caret(held, in: view), to: nil).minY }
        let text = view.text as NSString, next = text.range(of: "Short line", range: NSRange(location: held, length: text.length - held)).location
        let after = { view.convert(self.caret(next, in: view), to: nil).minY }
        let start = place()
        var last = after()
        let line = CGRect(x: 0, y: start, width: 120, height: caret(held, in: view).height)

        for (name, act) in [("select", { selector.select(held) }), ("done", { selector.clear() })] {
            var landed: CGFloat = 0
            let frames = try film("text-\(name)") {
                act()
                landed = after()
                XCTAssertEqual(place(), start, accuracy: 1, "\(name): the block holds its place at once")
                XCTAssertGreaterThan(abs(landed - last), 10, "\(name): the paragraph above them wrapped anew")
                XCTAssertGreaterThan(self.moving(view.layer), 0, "\(name): the lines travel")
                last = landed
            }
            XCTAssertEqual(after(), landed, accuracy: 1, "\(name): nothing moves the page afterwards")
            let rows = frames.map { $0.ink(in: line, rows: true) }
            for (index, row) in rows.enumerated() {
                XCTAssertEqual(row.first ?? 0, rows[0].first ?? -9, accuracy: 1, "\(name), frame \(index): the block's words stay where they are")
                XCTAssertEqual(row.last ?? 0, rows[0].last ?? -9, accuracy: 1, "\(name), frame \(index): and are there once")
            }
            XCTAssertEqual(moving(view.layer), 0, "\(name): at rest")
            XCTAssertNil(view.foldTail)
        }
    }

    /// Scrolled away from the selection, Done keeps what is read in its place.
    func testDoneFarFromTheSelectionKeepsThePage() throws {
        let (view, selector, held) = try openPage()
        selector.select(held)
        EditorHarness.spin(1)
        view.contentOffset.y = -view.adjustedContentInset.top + 40
        EditorHarness.spin(0.5)
        let read = try XCTUnwrap(view.place())
        selector.clear()
        EditorHarness.spin(0.5)
        let now = try XCTUnwrap(view.place())
        XCTAssertEqual(now.offset, read.offset)
        XCTAssertEqual(now.y, read.y, accuracy: 1)
    }

    /// Taps faster than the lines travel: each one turns them around, and
    /// nothing of the runs cut short stays on the page.
    func testQuickTapsLeaveNothingBehind() throws {
        let (view, selector, held) = try openPage()
        let place = { view.convert(self.caret(held, in: view), to: nil).minY }
        let start = place()
        for round in 1...3 {
            selector.select(held)
            EditorHarness.spin(0.1)
            XCTAssertEqual(place(), start, accuracy: 1, "tap \(round)")
            selector.clear()
            EditorHarness.spin(0.1)
            XCTAssertEqual(place(), start, accuracy: 1, "Done \(round)")
        }
        EditorHarness.spin(1.2)
        XCTAssertEqual(moving(view.layer), 0)
        XCTAssertEqual(masks(view.layer), 0, "no paragraph stays cut")
        XCTAssertNil(view.foldTail)
    }

    /// Done while the keyboard is still on its way down: the block stays where
    /// the finger found it.
    func testDoneWhileTheKeyboardLeavesKeepsTheBlock() throws {
        let (view, selector, held) = try openPage()
        view.becomeFirstResponder()
        view.selectedRange = NSRange(location: held, length: 0)
        EditorHarness.spin(1)
        let place = { view.convert(self.caret(held, in: view), to: nil).minY }
        let start = place()
        selector.select(held)
        EditorHarness.spin(0.05)
        selector.clear()
        XCTAssertEqual(place(), start, accuracy: 1, "at once")
        EditorHarness.spin(1.2)
        XCTAssertEqual(place(), start, accuracy: 1, "and at rest")
    }

    /// Done, and at once another block: that one stays under the finger, not
    /// the one let go.
    func testANewBlockRightAfterDoneIsTheOneThatStays() throws {
        let (view, selector, held) = try openPage()
        let text = view.text as NSString, next = text.range(of: "Short line", range: NSRange(location: held, length: text.length - held)).location
        let place = { view.convert(self.caret(next, in: view), to: nil).minY }
        selector.select(held)
        EditorHarness.spin(1.2)
        selector.clear()
        EditorHarness.spin(0.1)
        let start = place()
        selector.select(next)
        XCTAssertEqual(place(), start, accuracy: 1, "at once")
        EditorHarness.spin(1.2)
        XCTAssertEqual(place(), start, accuracy: 1, "and at rest")
    }

    /// The note's last block, picked while writing in it: the room it needed
    /// under it goes with the selection, and the page is at its end at once:
    /// it does not find a second end while it is on its way there.
    func testDoneOnTheLastBlockGivesTheRoomBack() throws {
        let (view, selector, _) = try openPage()
        let end = (view.text as NSString).length, last = (view.text as NSString).range(of: "Short line", options: .backwards).location
        let place = { view.convert(self.caret(last, in: view), to: nil).minY }
        let foot = { view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height }
        // A keyboard of the test's own, the system's put away: a simulator
        // with a Mac's keyboard shows none, and the block then needs no room.
        let keyboard: CGFloat = 300
        view.inputView = UIView()
        view.contentInset.bottom += keyboard
        view.becomeFirstResponder()
        view.selectedRange = NSRange(location: end, length: 0)
        EditorHarness.spin(1)
        view.contentOffset.y = foot()
        EditorHarness.spin(0.5)
        let written = place()
        selector.select(last)
        view.contentInset.bottom -= keyboard
        EditorHarness.spin(1.2)
        XCTAssertEqual(place(), written, accuracy: 1, "the block stays as the keyboard goes")
        XCTAssertGreaterThan(view.contentInset.bottom, 100, "with room of its own under it")
        // What the page's end is made of, each time one of them changes.
        var ends = [String]()
        func note() {
            let end = String(format: "line %.0f offset %.0f size %.0f height %.0f inset %.0f+%.0f under the text %.0f keyboard %d", place(), view.contentOffset.y,
                             view.contentSize.height, view.bounds.height, view.contentInset.bottom, view.adjustedContentInset.bottom - view.contentInset.bottom,
                             view.textContainerInset.bottom, view.isFirstResponder ? 1 : 0)
            if end != ends.last { ends.append(end) }
        }
        var landed: CGFloat = 0, seen: [CGFloat] = []
        note()
        try film("last-done", {
            selector.clear()
            landed = place()
            note()
            XCTAssertLessThanOrEqual(view.contentOffset.y, foot() + 1, "inside the page at once")
        }, each: {
            seen.append(place())
            note()
        })
        XCTAssertLessThanOrEqual(seen.map { abs($0 - landed) }.max() ?? 0, 1, "the last line stays where it landed:\n" + ends.joined(separator: "\n"))
        XCTAssertLessThanOrEqual(view.contentOffset.y, foot() + 1, "and the page ends there")
        XCTAssertEqual(moving(view.layer), 0)
        XCTAssertNil(view.foldTail)
    }

    private func masks(_ layer: CALayer) -> Int {
        (layer.mask?.name == RewrapMotion.maskName ? 1 : 0) + (layer.sublayers ?? []).reduce(0) { $0 + masks($1) }
    }

    private func moving(_ layer: CALayer) -> Int {
        (layer.isSettling ? 1 : 0) + (layer.sublayers ?? []).reduce(0) { $0 + moving($1) }
    }
}
