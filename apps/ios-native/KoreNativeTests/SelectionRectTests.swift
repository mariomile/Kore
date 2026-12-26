import XCTest
@testable import Kore_Native

/// A selection's highlight on each line starts at that line's first letter,
/// never over a bullet, a checkbox or a quote's indent (Craft's selection; Mario,
/// 2026-12-20: "start exactly at first letter, nothing spilling out").
@MainActor
final class SelectionRectTests: XCTestCase {
    /// `|` marks where each line's words start: the caret there says where
    /// the line is lit from. The whole note is selected, from the first `|`.
    func testEachLineIsLitFromItsFirstLetter() {
        let notes = [
            ("SEL-01", "|Intro words\n- |one item\n- |two item\n  - |nested item\n|After"),
            ("SEL-02", "|Words\n- [ ] |first task\n- [x] |done task\n|End"),
            ("SEL-03", "|Words\n> |A quote line\n> |second quote\n|End"),
            ("SEL-04", "|Words\n1. |first\n2. |second\n|End"),
            ("SEL-05 items with no words", "|Words\n- |\n- [ ] |\n> |\n|End"),
            ("SEL-06 emoji first", "|Words\n- |🎉 party\n- |👩‍👧 family\n|End"),
            ("SEL-07 two digits", "|Words\n9. |ninth\n10. |tenth\n11. |eleventh\n|End"),
            ("SEL-08 a heading", "|Words\n## |Plan\n- |one\n|End"),
        ]
        for (id, marked) in notes {
            let (raw, starts) = Self.unmarked(marked)
            let (h, rects) = lit(raw, from: starts[0], to: (raw as NSString).length)
            defer { h.tearDown() }
            XCTAssertEqual(rects.count, starts.count, "\(id): one rect a line: \(rects)")
            for (index, (rect, start)) in zip(rects, starts).enumerated() {
                let caret = Self.caret(h.view, start)
                XCTAssertTrue(caret.midY >= rect.minY && caret.midY <= rect.maxY, "\(id): \(rect) is not on the line of \(caret)")
                if index == 0 {
                    // The start handle's line: up to a bar and its clearance
                    // before the letter, so the bar keeps off its ink
                    // (SelectionHandleTests).
                    XCTAssertTrue(rect.minX <= caret.midX + 0.5 && rect.minX >= caret.midX - 3, "\(id): the start line \(rect) against \(caret)")
                    continue
                }
                // With no word to stand before, the caret is 2 pt off its column.
                let accuracy = id.hasPrefix("SEL-05") ? 3 : 1.5
                XCTAssertEqual(rect.minX, caret.midX, accuracy: accuracy, "\(id): the line at y \(rect.midY)")
            }
        }
    }

    /// A long item's later lines are lit from the same column as its first.
    func testAWrappedItemIsLitFromItsColumn() {
        let words = String(repeating: "several words to wrap ", count: 8)
        let (h, rects) = lit("Words\n- \(words)\nEnd", from: 0, to: 8 + (words as NSString).length + 4)
        defer { h.tearDown() }
        XCTAssertGreaterThan(rects.count, 4, "the item wraps")
        let column = Self.caret(h.view, 8).midX
        for rect in rects.dropFirst().dropLast() { XCTAssertEqual(rect.minX, column, accuracy: 1.5, "SEL-09: \(rect)") }
    }

    /// Right to left words stay lit whole: only the column's width goes.
    func testRightToLeftWordsStayLit() {
        let raw = "Intro\nשלום עולם\nEnd"
        let (h, rects) = lit(raw, from: 0, to: (raw as NSString).length)
        defer { h.tearDown() }
        // UIKit lights that line in two pieces: the words and the space beside them.
        let y = Self.caret(h.view, 8).midY
        let line = rects.filter { $0.minY <= y && y <= $0.maxY }
        let page = h.view.textContainerInset.left + h.view.textContainer.lineFragmentPadding
        XCTAssertEqual(line.map(\.minX).min() ?? 0, page, accuracy: 1.5, "SEL-10: \(rects)")
        XCTAssertGreaterThan(line.map(\.width).reduce(0, +), 300, "SEL-10: \(rects)")
    }

    /// From before a number, which is text: lit from the caret there.
    func testASelectionFromBeforeANumberLightsIt() {
        let (h, rects) = lit("10. tenth\n11. eleventh", from: 0, to: 21)
        defer { h.tearDown() }
        // The start handle's line: up to a bar and its clearance before the number.
        let start = Self.caret(h.view, 0).midX, first = rects.first?.minX ?? 0
        XCTAssertTrue(first <= start + 0.5 && first >= start - 3, "SEL-11: \(rects)")
        XCTAssertEqual(rects.last?.minX ?? 0, Self.caret(h.view, 14).midX, accuracy: 1.5, "SEL-11: \(rects)")
    }

    /// The lines of a selection make one tint: each on whole pixels, down to
    /// the next, with no bright hairline between two.
    func testLinesAreLitWithNoSeam() throws {
        let raw = "Morning notes for the day.\n\nParagraph 1: the day goes on, with a line long enough to wrap on a phone.\n\n- item 1\n  - under item 1\n- [ ] task 1\n\nThe end"
        let h = EditorHarness(raw: raw, selection: NSRange(location: 0, length: (raw as NSString).length))
        defer { h.tearDown() }
        EditorHarness.spin(0.1)
        let view = h.view, scale = view.traitCollection.displayScale
        let all = try XCTUnwrap(view.selectedTextRange)
        let part = try XCTUnwrap(view.position(from: all.end, offset: -3).flatMap { view.textRange(from: all.start, to: $0) })
        for (name, range) in [("all", all), ("a part UIKit asks for", part)] {
            let rects = view.selectionRects(for: range).map(\.rect).filter { $0.width > 1.5 && $0.height > 0.5 }.sorted { $0.minY < $1.minY }
            XCTAssertGreaterThan(rects.count, 5, "SEL-31, \(name): \(rects)")
            for (line, next) in zip(rects, rects.dropFirst()) {
                XCTAssertEqual(line.maxY, next.minY, accuracy: 0.01, "SEL-31, \(name): \(line) and \(next)")
                XCTAssertEqual(next.minY * scale, (next.minY * scale).rounded(), accuracy: 0.01, "SEL-31, \(name): \(next) is off the pixels")
            }
        }
    }

    /// Far down a long selection UIKit asks for the paragraphs about on screen
    /// alone, sometimes from the second one: it draws the whole selection from
    /// the answer, so its handles stay on the ends and lines past the screen are
    /// lit before a scroll brings them in. A found word or an agent's line
    /// inside it still has rects of its own.
    func testThePartUIKitAsksForStandsForTheWholeSelection() throws {
        let raw = (1...120).map { "Paragraph \($0): the day goes on, with a line long enough to wrap on a phone.\n\n- item \($0)\n" }.joined(separator: "\n")
        let h = EditorHarness(raw: raw, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let view = h.view, whole = NSRange(location: 0, length: view.textStorage.length)
        h.select(whole)
        view.setContentOffset(CGPoint(x: 0, y: 3000), animated: false)
        EditorHarness.spin(0.3)
        func rects(_ range: NSRange) throws -> [UITextSelectionRect] {
            let from = try XCTUnwrap(view.position(from: view.beginningOfDocument, offset: range.location))
            return try view.selectionRects(for: XCTUnwrap(view.position(from: from, offset: range.length).flatMap { view.textRange(from: from, to: $0) }))
        }
        let shown = try XCTUnwrap(view.textOnScreen(around: 0))
        XCTAssertTrue(shown.location > 0 && NSMaxRange(shown) < whole.length, "SEL-32: the screen shows a part, \(shown)")
        _ = try rects(whole)
        let part = try rects(shown), lines = part.map(\.rect).filter { $0.width > 1 }
        XCTAssertEqual(part.map(\.rect), try rects(whole).map(\.rect), "SEL-32: the answer is the whole selection's")
        let first = NSMaxRange((h.text as NSString).paragraphRange(for: NSRange(location: shown.location, length: 0)))
        let fromSecond = NSRange(location: first, length: NSMaxRange(shown) - first)
        XCTAssertEqual(try rects(fromSecond).map(\.rect), part.map(\.rect), "SEL-32: from the screen's second paragraph too")
        XCTAssertLessThan(lines.map(\.minY).min() ?? .infinity, view.contentOffset.y - 100, "SEL-32: lit above the screen")
        XCTAssertGreaterThan(lines.map(\.maxY).max() ?? 0, view.contentOffset.y + view.bounds.height + 100, "SEL-32: and below it")
        XCTAssertEqual(part.filter(\.containsStart).map(\.rect.minY), [view.caretRect(for: view.beginningOfDocument).minY], "SEL-32: one start, the selection's")
        let word = (h.text as NSString).range(of: "goes", options: [], range: shown)
        XCTAssertEqual(try rects(word).filter { $0.rect.width > 1 }.count, 1, "SEL-32: a word in it has its own rect")
        let item = (h.text as NSString).range(of: "- item", options: [], range: shown)
        var line = (h.text as NSString).lineRange(for: item)
        line.length -= 1
        XCTAssertEqual(try rects(line).filter { $0.rect.width > 1 }.count, 1, "SEL-32: and so has a line without its break")
    }

    /// Up to just before an item's first letter: its bullet is not lit.
    func testASelectionThatEndsBeforeAnItemsWordsLeavesItsBullet() {
        let (h, rects) = lit("Intro\n- one", from: 0, to: 8)
        defer { h.tearDown() }
        XCTAssertEqual(rects.count, 1, "SEL-12: \(rects)")
    }

    /// A long selection reads its lines in one walk down the page: each is lit
    /// from where it is lit alone, in whatever order the lines come.
    func testManyLinesAreLitAsEachIsAlone() throws {
        let block = "Words that go on for long enough to wrap on a phone, so a second line follows\n- one item\n  - nested item\n12. a number\n> a quote\n> [!note] A callout\n> its words\n\n"
        let h = EditorHarness(raw: String(repeating: block, count: 6) + "End", selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        EditorHarness.spin(0.1)
        let view = h.view, edge = view.textContainerInset.left + view.textContainer.lineFragmentPadding
        let all = try XCTUnwrap(view.textRange(from: view.beginningOfDocument, to: view.endOfDocument))
        let lines = view.selectionRects(for: all).map(\.rect).filter { $0.height > 1 }
            .map { EdgeRect(CGRect(x: edge, y: $0.minY, width: 300, height: $0.height)) }.shuffled()
        XCTAssertGreaterThan(lines.count, 40)
        let together = view.fromFirstLetters(lines, start: .null).map(\.rect)
        XCTAssertEqual(together, lines.map { view.fromFirstLetters([$0], start: .null)[0].rect })
        XCTAssertGreaterThan(Set(together.map(\.minX)).count, 2, "the lines have columns of their own")
    }

    /// Dragging a handle asks for all the rects again on each move.
    func testALongSelectionIsQuick() throws {
        let words = "a plain sentence that goes on for much longer than a phone is wide, so it has to wrap"
        let h = EditorHarness(raw: (0..<600).map { "- item \($0) \(words)\n" }.joined(), selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let all = try XCTUnwrap(h.view.textRange(from: h.view.beginningOfDocument, to: h.view.endOfDocument))
        _ = h.view.selectionRects(for: all)
        var times: [Double] = []
        for _ in 0..<5 {
            let began = DispatchTime.now().uptimeNanoseconds
            _ = h.view.selectionRects(for: all)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6)
        }
        let median = times.sorted()[2]
        print("long_selection_ms \(median)")
        XCTAssertLessThan(median, 50)
    }

    private final class EdgeRect: UITextSelectionRect {
        private let frame: CGRect
        init(_ frame: CGRect) { self.frame = frame; super.init() }
        override var rect: CGRect { frame }
    }

    private func lit(_ raw: String, from: Int, to: Int) -> (EditorHarness, [CGRect]) {
        let h = EditorHarness(raw: raw, selection: NSRange(location: from, length: to - from))
        EditorHarness.spin(0.1)
        let view = h.view
        guard let a = view.position(from: view.beginningOfDocument, offset: from), let b = view.position(from: view.beginningOfDocument, offset: to),
              let range = view.textRange(from: a, to: b) else { return (h, []) }
        return (h, view.selectionRects(for: range).map(\.rect).filter { $0.width > 1.5 && $0.height > 0.5 }.sorted { $0.minY < $1.minY })
    }

    private static func caret(_ view: NoteTextView, _ offset: Int) -> CGRect {
        view.position(from: view.beginningOfDocument, offset: offset).map { view.caretRect(for: $0) } ?? .null
    }

    private static func unmarked(_ marked: String) -> (String, [Int]) {
        var raw = "", starts: [Int] = []
        for part in marked.components(separatedBy: "|").enumerated() {
            if part.offset > 0 { starts.append((raw as NSString).length) }
            raw += part.element
        }
        return (raw, starts)
    }
}
