import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// The rows of a note's properties, measured on what they draw: one height
/// for every kind of value, the value on its name's line, one grey for
/// "Empty". Every field here is *named* "Empty", so a name and its empty
/// value are the same word and must land on the same pixels.
@MainActor final class PropertyRowsTests: XCTestCase {
    private static let kinds = ["text", "number", "email", "phone", "url", "select", "status", "multiselect", "date", "relation", "relations", "person"]
    /// The kinds drawn as a glyph, whose empty value says no word.
    private static let glyphs = ["checkbox", "rating"]
    private static let width: CGFloat = 672
    /// Where the value column starts, and a row's pitch: its height and the gap.
    private static let column: CGFloat = 136
    private static let pitch = PropertyRowMetrics.height + 2
    /// An unfolded panel with nothing filled in: tags, the checkbox (an answer
    /// even unticked), the line that opens the rest, then the empty fields and
    /// last the note's own.
    private static let firstEmptyRow = 3
    private static func emptyRow(_ kind: String) -> Int { firstEmptyRow + (kinds.firstIndex(of: kind) ?? 0) }

    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tags"), withIntermediateDirectories: true)
        let fields = (Self.kinds + Self.glyphs).map { "  - key: a_\($0)\n    name: Empty\n    type: \($0)\n    options: [Empty, Moored]\n" }.joined()
        try "---\nkore: tag\nproperties:\n\(fields)---\n# quay\n".write(to: root.appendingPathComponent("tags/quay.md"), atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    // MARK: What is drawn

    /// Two pixels a point on any screen: on a test Mac with one, a thin "+"
    /// fades below what is counted as ink, and the words fall on whole points.
    private final class SharpWindow: NSWindow {
        override var backingScaleFactor: CGFloat { 2 }
    }

    /// The panel as its window draws it, in points from its top: at any other
    /// scale the words SwiftUI keeps as pictures would be drawn enlarged.
    private struct Drawing {
        let map: NSBitmapImageRep
        let scale: CGFloat

        private func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let at = map.bitmapData! + y * map.bytesPerRow + x * map.samplesPerPixel
            return (Int(at[0]), Int(at[1]), Int(at[2]))
        }

        /// How far each pixel of the box stands out from the panel's ground.
        private func ink(_ box: CGRect) -> [[Int]] {
            let ground = pixel(map.pixelsWide - 2, 1)
            return (Int(box.minY * scale)..<min(Int(box.maxY * scale), map.pixelsHigh)).map { y in
                (Int(box.minX * scale)..<Int(box.maxX * scale)).map { x in
                    let one = pixel(x, y)
                    return abs(one.0 - ground.0) + abs(one.1 - ground.1) + abs(one.2 - ground.2)
                }
            }
        }

        /// The rows, from the box's top, where at least half the ink of its
        /// darkest pixel is drawn: the same for a word in any colour.
        func span(_ box: CGRect) -> ClosedRange<CGFloat>? {
            let ink = ink(box), full = ink.joined().max() ?? 0
            guard full > 12 else { return nil }
            let rows = ink.indices.filter { ink[$0].contains { $0 * 2 >= full } }
            return CGFloat(rows.first!) / scale...CGFloat(rows.last! + 1) / scale
        }

        func pixels(_ box: CGRect) -> [[Int]] { ink(box) }

        /// How far from the box's left edge its first word or glyph starts.
        func start(_ box: CGRect) -> CGFloat? {
            let ink = ink(box), full = ink.joined().max() ?? 0
            guard full > 12 else { return nil }
            return ink.compactMap { row in row.firstIndex { $0 * 2 >= full } }.min().map { CGFloat($0) / scale }
        }

        /// How strong its strongest pixel is: a word's colour in one number.
        func strength(_ box: CGRect) -> Int { ink(box).joined().max() ?? 0 }
    }

    private func draw(_ frontmatter: String, dark: Bool, unfolded: Bool = true) async throws -> Drawing {
        try await drawing(of: panel(frontmatter, dark: dark, unfolded: unfolded))
    }

    /// The panel in a window of its own, which the test closes.
    private func panel(_ frontmatter: String, tags: String = "tags: [quay]\n", dark: Bool, unfolded: Bool = true) async throws -> NSView {
        try "---\n\(tags)\(frontmatter)---\n# Log\n".write(to: root.appendingPathComponent("Log.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadOrganization()
        if !tags.isEmpty {
            XCTAssertEqual(store.types(of: "Log.md").first?.properties.count, (Self.kinds + Self.glyphs).count, "the note has its type's fields")
        }
        let session = MacSession.current ?? MacSession()
        let panel = NoteProperties(path: "Log.md", text: "---\n\(tags)\(frontmatter)---\n", unfolded: unfolded)
            .frame(width: Self.width, alignment: .topLeading)
            .background(MacTokens.surface)
            .environment(store).environment(session)
        return try await show(panel, width: Self.width, dark: dark)
    }

    private func show(_ view: some View, width: CGFloat, dark: Bool) async throws -> NSView {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: NSSize(width: width, height: host.fittingSize.height))
        let window = SharpWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        try await Task.sleep(for: .milliseconds(400))
        return host
    }

    private func drawing(of host: NSView) throws -> Drawing {
        let scale = try XCTUnwrap(host.window).backingScaleFactor
        let map = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * scale), pixelsHigh: Int(host.bounds.height * scale),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        map.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: map)
        return Drawing(map: map, scale: scale)
    }

    /// Row `index` (0 is Tags), its name's words and its value.
    private func name(_ index: Int) -> CGRect { CGRect(x: 26, y: CGFloat(index) * Self.pitch, width: 100, height: PropertyRowMetrics.height) }
    private func value(_ index: Int, width: CGFloat = 60) -> CGRect {
        CGRect(x: Self.column, y: CGFloat(index) * Self.pitch, width: width, height: PropertyRowMetrics.height)
    }

    // MARK: The rows

    func testEveryEmptyValueIsOnItsNamesLineInOneGrey() async throws {
        for dark in [false, true] {
            let drawing = try await draw("Empty:\n", dark: dark)
            let first = drawing.pixels(value(Self.firstEmptyRow))
            for (index, kind) in (Self.kinds + ["rating", "loose"]).enumerated() where !Self.glyphs.contains(kind) {
                let row = Self.firstEmptyRow + index
                let names = try XCTUnwrap(drawing.span(name(row)), "\(kind): its name is where the pitch puts it")
                let words = try XCTUnwrap(drawing.span(value(row)), "\(kind): its value is where the pitch puts it")
                print("Executed rows \(dark ? "dark" : "light") \(kind): name \(names) value \(words) strength \(drawing.strength(value(row)))")
                XCTAssertEqual(words.lowerBound, names.lowerBound, accuracy: 0.01, "\(kind): the value starts on its name's line")
                XCTAssertEqual(words.upperBound, names.upperBound, accuracy: 0.01, "\(kind): the value ends on its name's line")
                XCTAssertTrue(drawing.pixels(value(row)) == first, "\(kind): “Empty” is drawn as in every other row")
            }
        }
    }

    func testFilledRowsKeepTheHeightOfEmptyOnes() async throws {
        let filled = """
        a_text: Empty
        a_number: 12
        a_email: Empty
        a_phone: Empty
        a_url: Empty
        a_select: Moored
        a_status: Moored
        a_multiselect: [Empty, Moored]
        a_date: 2031-03-04
        a_relation: "[[Tide table]]"
        a_relations: ["[[Tide table]]", "[[Crane rota]]"]
        a_person: "[[Harbour master]]"
        a_checkbox: true
        a_rating: 3

        """
        let drawing = try await draw(filled, dark: false)
        let line = try XCTUnwrap(drawing.span(name(1)))
        for (index, kind) in (Self.kinds + Self.glyphs).enumerated() {
            XCTAssertEqual(drawing.span(name(index + 1)), line, "\(kind): the row before it is as tall as an empty one")
            let ink = try XCTUnwrap(drawing.span(value(index + 1, width: 200)), "\(kind): it shows its value")
            if ["select", "status", "multiselect", "relation", "relations", "person"].contains(kind) {
                XCTAssertGreaterThanOrEqual(ink.lowerBound, PropertyRowMetrics.chipInset - 0.5, "\(kind): the chip is inside the row")
                XCTAssertEqual((ink.lowerBound + ink.upperBound) / 2, PropertyRowMetrics.height / 2, accuracy: 1, "\(kind): its chip is in the row's middle")
            } else if Self.glyphs.contains(kind) {
                print("Executed rows light \(kind): value \(ink)")
                XCTAssertEqual((ink.lowerBound + ink.upperBound) / 2, PropertyRowMetrics.height / 2, accuracy: 1, "\(kind): its glyph is in the row's middle")
            } else if kind != "number", kind != "date" {
                XCTAssertEqual(ink, line, "\(kind): its words are on its name's line")
            }
        }
        // The tag and the "+" beside it.
        let tags = try XCTUnwrap(drawing.span(value(0, width: 120)))
        XCTAssertEqual((tags.lowerBound + tags.upperBound) / 2, PropertyRowMetrics.height / 2, accuracy: 1)
    }

    func testAWrappedValueStartsOnItsNamesLine() async throws {
        let long = Array(repeating: "Empty", count: 40).joined(separator: " ")
        let drawing = try await draw("a_text: \(long)\n", dark: false, unfolded: false)
        XCTAssertEqual(drawing.span(value(1)).map(\.lowerBound), drawing.span(name(1)).map(\.lowerBound), "the first line is beside the name")
        XCTAssertNotNil(drawing.span(CGRect(x: Self.column, y: Self.pitch + PropertyRowMetrics.height, width: 60, height: 12)), "the text goes on under it")
    }

    func testAddTagStartsWhereTheValuesStart() async throws {
        for dark in [false, true] {
            let drawing = try drawing(of: await panel("Empty: Empty\n", tags: "", dark: dark))
            func start(_ row: Int) -> CGFloat? {
                drawing.start(CGRect(x: Self.column - 6, y: CGFloat(row) * Self.pitch, width: 60, height: PropertyRowMetrics.height)).map { $0 - 6 }
            }
            let plus = try XCTUnwrap(start(0)), words = try XCTUnwrap(start(1))
            print("Executed rows add tag \(dark ? "dark" : "light"): plus \(plus) words \(words)")
            XCTAssertEqual(plus, words, accuracy: 1, "the plus is on the values' edge")
        }
    }

    func testALongNameEndsBeforeItsValue() async throws {
        let drawing = try drawing(of: await panel("Empty: Empty\nthe_harbour_master_on_duty_tonight: Empty\n", tags: "", dark: false))
        let row = 2 // under Tags and the short name, in a note with no type
        XCTAssertNotNil(drawing.span(name(row)), "the name is drawn")
        XCTAssertNil(drawing.span(CGRect(x: Self.column - 13, y: CGFloat(row) * Self.pitch, width: 13, height: PropertyRowMetrics.height)), "nothing of it reaches its value")
        XCTAssertTrue(drawing.pixels(value(row)) == drawing.pixels(value(1)), "the value is drawn as beside a short name")
    }

    func testADateKoreCannotReadShowsAsWritten() async throws {
        let empty = try await draw("", dark: false), written = try await draw("a_date: Empty\n", dark: false)
        // Filled, it stands under Tags; empty, among the others under the line that opens them.
        let row = Self.emptyRow("date")
        XCTAssertGreaterThan(written.strength(value(1)), empty.strength(value(row)) + 100, "in the text's ink, not in the grey of nothing")
    }

    /// A card that opens above its value has its arrow under the list.
    func testAPickersListStaysOutOfItsArrow() async throws {
        let arrow: CGFloat = 13, width: CGFloat = 256
        let options = (1...16).map { "Berth \($0)" }
        let picker = ChoicePicker(prompt: "Pick options…", empty: "",
                                  rows: { PickerChoice.options($0, all: options, picked: options, colors: [:], multi: true) { _ in } }, close: {}, width: width)
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: arrow) }
            .background(MacTokens.surface)
        let host = try await show(picker, width: width, dark: false), drawing = try self.drawing(of: host)
        let bottom = host.bounds.height - arrow
        print("Executed rows picker: height \(host.bounds.height), over the arrow \(drawing.strength(CGRect(x: 0, y: bottom - 20, width: width, height: 20))), in it \(drawing.strength(CGRect(x: 0, y: bottom, width: width, height: arrow)))")
        XCTAssertNotNil(drawing.span(CGRect(x: 0, y: bottom - 20, width: width, height: 20)), "the list goes on to the card's edge")
        XCTAssertNil(drawing.span(CGRect(x: 0, y: bottom, width: width, height: arrow)), "none of it is in the arrow")
    }

    // MARK: The keyboard

    func testTheKeyboardMovesNoWord() async throws {
        let host = try await panel("a_text: Empty\na_number: 12\n", dark: false)
        let field = try XCTUnwrap(MacSession.propertyFields(in: host).first), window = try XCTUnwrap(host.window)
        // The caret waits past the words.
        let words = CGRect(x: Self.column, y: Self.pitch, width: 30, height: PropertyRowMetrics.height)
        let resting = try drawing(of: host)
        XCTAssertTrue(window.makeFirstResponder(field))
        field.setSelectedRange(NSRange(location: 5, length: 0))
        try await Task.sleep(for: .milliseconds(300))
        let held = try drawing(of: host)
        print("Executed rows keyboard: resting \(String(describing: resting.span(words))) held \(String(describing: held.span(words))) name \(String(describing: held.span(name(1))))")
        XCTAssertNotNil(held.span(words), "the words are drawn")
        XCTAssertTrue(held.pixels(words) == resting.pixels(words), "the words stay where they were")
        XCTAssertEqual(held.span(words)?.upperBound, held.span(name(1))?.upperBound, "on their name's line")

        // A pasted break is a space, and a longer text takes the lines it needs.
        field.insertText("\n" + Array(repeating: "Moored", count: 40).joined(separator: " "), replacementRange: field.selectedRange())
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(field.string.hasPrefix("Empty Moored Moored"))
        XCTAssertEqual(field.frame.height, field.height(width: field.frame.width), accuracy: 0.5, "every line is shown")
        XCTAssertGreaterThan(field.frame.height, 2 * PropertyRowMetrics.textLine)
        window.makeFirstResponder(nil)
    }

    /// On the real page: a value typed until it takes more lines pushes the
    /// text and the backlinks down, and takes them back up as it is emptied.
    func testAValueThatWrapsMovesThePageUnderIt() async throws {
        let text = "---\ntags: [quay]\na_text: Empty\n---\n# Log\n\nThe berth is ready.\n"
        try text.write(to: root.appendingPathComponent("Log.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadOrganization()
        let session = MacSession.current ?? MacSession()
        let editor = MacEditor(path: "Log.md", vault: store.vault, header: Color.clear.frame(height: 24),
                               footer: AnyView(Color.clear.frame(height: 60)),
                               titleAccessory: AnyView(NoteProperties(path: "Log.md", text: text).environment(store).environment(session)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: editor)
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        try await Task.sleep(for: .milliseconds(700))
        let page = try XCTUnwrap(MacSession.textView(in: window.contentView) as? MacNoteTextView)
        let panel = try XCTUnwrap(page.titleAccessory), footer = try XCTUnwrap(page.footer)
        let field = try XCTUnwrap(MacSession.propertyFields(in: panel).first)
        let body = (page.string as NSString).range(of: "The berth")
        let resting = (panel: panel.frame.height, footer: footer.frame.minY)

        func check(_ step: String) throws {
            let line = try XCTUnwrap(page.firstRectForLine(body))
            print("Executed rows page \(step): field \(field.frame.height) panel \(panel.frame) text \(line.minY) backlinks \(footer.frame.minY)")
            XCTAssertEqual(field.frame.height, field.height(width: field.frame.width), accuracy: 0.5, "\(step): the value shows every line")
            XCTAssertEqual(panel.frame.height - resting.panel, field.frame.height - PropertyRowMetrics.height, accuracy: 1, "\(step): the panel grew by its lines")
            XCTAssertGreaterThanOrEqual(line.minY, panel.frame.maxY - 1, "\(step): the text is under the properties")
            XCTAssertGreaterThanOrEqual(footer.frame.minY, line.maxY - 1, "\(step): the backlinks are under the text")
        }
        XCTAssertTrue(window.makeFirstResponder(field))
        field.setSelectedRange(NSRange(location: 5, length: 0))
        try check("at rest")
        var heights: Set<CGFloat> = [field.frame.height]
        for word in 1...40 {
            field.insertText(" Moored", replacementRange: field.selectedRange())
            try await Task.sleep(for: .milliseconds(30))
            // Read only as a line comes, to keep the log short.
            guard heights.insert(field.frame.height).inserted else { continue }
            // The panel takes the value's new height on SwiftUI's next turn.
            for _ in 0..<20 where abs(panel.frame.height - resting.panel - (field.frame.height - PropertyRowMetrics.height)) > 1 {
                try await Task.sleep(for: .milliseconds(20))
            }
            try check("word \(word)")
        }
        XCTAssertGreaterThanOrEqual(heights.count, 3, "it took more lines")
        field.insertText("Empty", replacementRange: NSRange(location: 0, length: (field.string as NSString).length))
        try await Task.sleep(for: .milliseconds(200))
        try check("back to a word")
        XCTAssertEqual(footer.frame.minY, resting.footer, accuracy: 1, "the page is where it was")
        window.makeFirstResponder(nil)
    }

    /// As a card closes, the row that comes under the pointer hears it, though
    /// nobody moved it: the ring stays the only mark.
    func testAPointerAtRestLightsNoRowBesideTheRing() async throws {
        let ringed = Self.emptyRow("select"), under = Self.emptyRow("date")
        for keys in [false, true] {
            let host = try await panel("", dark: false), window = try XCTUnwrap(host.window)
            func views<Kind: NSView>(_ kind: Kind.Type, _ row: Int) -> [Kind] {
                MacSession.descendants(of: host).compactMap { $0 as? Kind }.filter { view in
                    let frame = view.convert(view.bounds, to: host), middle = (CGFloat(row) + 0.5) * Self.pitch
                    return frame.minX > 100 && (host.isFlipped ? frame : NSRect(x: frame.minX, y: host.bounds.height - frame.maxY, width: frame.width, height: frame.height)).insetBy(dx: 0, dy: 1).contains(NSPoint(x: Self.column + 20, y: middle))
                }
            }
            if keys {
                let value = try XCTUnwrap(views(PropertyValueKeys.Catcher.self, ringed).first)
                XCTAssertTrue(window.makeFirstResponder(value))
                value.keyDown(with: try XCTUnwrap(LiveWindow.events(LiveWindow.right, in: window).first))
                try await Task.sleep(for: .milliseconds(300))
                XCTAssertEqual(value.hold, .keys)
            }
            let resting = try drawing(of: host).pixels(value(under))
            let place = host.convert(NSPoint(x: Self.column + 20, y: (CGFloat(under) + 0.5) * Self.pitch), to: nil)
            let move = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            let sensors = views(PointerSense.Sensor.self, under)
            XCTAssertFalse(sensors.isEmpty, "the row hears the pointer")
            for sensor in sensors { sensor.mouseMoved(with: move) }
            try await Task.sleep(for: .milliseconds(300))
            let lit = try drawing(of: host).pixels(value(under)) != resting
            print("Executed rows at rest: keys \(keys) lit \(lit)")
            XCTAssertEqual(lit, !keys, keys ? "beside a ring it lights nothing" : "without one the row lights")
        }
    }

    func testTheKeyboardWalksTheValuesAndGoesBackToTheNote() {
        let order = ["tags", "owner", "due"]
        XCTAssertEqual(PropertyCursor.step(.next, from: "tags", in: order), .value("owner"))
        XCTAssertEqual(PropertyCursor.step(.previous, from: "due", in: order), .value("owner"))
        XCTAssertEqual(PropertyCursor.step(.previous, from: "tags", in: order), .stay)
        XCTAssertEqual(PropertyCursor.step(.next, from: "due", in: order), .note)
        XCTAssertEqual(PropertyCursor.step(.leave, from: "owner", in: order), .note)
        XCTAssertEqual(PropertyCursor.step(.next, from: "gone", in: order), .note)
    }

    func testADraftWritesOnlyWhatChangedAndFits() {
        XCTAssertEqual(InlineField.outcome(of: "Quay", over: "Quay", numeric: false), .keep)
        XCTAssertEqual(InlineField.outcome(of: " Quay ", over: "Quay", numeric: false), .keep)
        XCTAssertEqual(InlineField.outcome(of: "North\nquay", over: "Quay", numeric: false), .write(.string("North quay")))
        XCTAssertEqual(InlineField.outcome(of: "", over: "Quay", numeric: false), .write(nil))
        XCTAssertEqual(InlineField.outcome(of: "12", over: "", numeric: true), .write(.number(12)))
        XCTAssertEqual(InlineField.outcome(of: "twelve", over: "7", numeric: true), .keep, "a typo never costs the number")
    }

    func testARelationsPickerListsLinkedNotesFirstAndCreatesNewOnes() async throws {
        for title in ["Tide table", "Crane rota"] {
            try "# \(title)\n".write(to: root.appendingPathComponent("\(title).md"), atomically: true, encoding: .utf8)
        }
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        var written: [String] = []
        func rows(_ query: String, many: Bool = true) -> [PickerChoice] {
            PickerChoice.notes(query, type: nil, links: ["[[Tide table]]"], many: many, store: store) { written = $0 }
        }
        let resting = rows("")
        XCTAssertEqual(resting.first?.title, "Tide table")
        XCTAssertEqual(resting.first?.picked, true)
        XCTAssertEqual(resting.filter { $0.title == "Tide table" }.count, 1)
        XCTAssertEqual(resting.last?.title, "Clear")
        try XCTUnwrap(resting.first { $0.title == "Crane rota" }).run()
        XCTAssertEqual(written, ["[[Tide table]]", "[[Crane rota]]"])
        rows("crane", many: false).first?.run()
        XCTAssertEqual(written, ["[[Crane rota]]"], "one link takes the other's place")
        XCTAssertEqual(rows("Winch list").map(\.title), ["Create note “Winch list”"])
        XCTAssertFalse(rows("crane rota").contains { $0.title.hasPrefix("Create") })
    }
}
