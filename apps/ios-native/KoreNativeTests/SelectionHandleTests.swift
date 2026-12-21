import XCTest
@testable import Kore_Native

/// A selection's handles stand clear of the letters they hold, as in Craft:
/// the start bar ends before the first selected letter's ink, the end bar
/// starts after the last one's (Mario, 2026-12-21: "la selezione taglia
/// sempre la prima lettera"). Measured on the bars UIKit draws.
@MainActor
final class SelectionHandleTests: XCTestCase {
    func testTheHandleBarsKeepOffTheSelectedLetters() {
        // (note, first selected text, last selected text)
        let cases = [
            ("SEL-20 plain words", "First paragraph of plain words.\n\nThird line.", "paragraph", "Thi"),
            ("SEL-21 a heading and a list", "## Plan\nSome words.\n- one item\n  - nested item", "Plan", "nested"),
            ("SEL-22 a task", "- [ ] first task\n- [ ] third task", "first", "third"),
            ("SEL-23 bold", "Words with **bold** here.\nNext with `code`.", "bold", "Next"),
            ("SEL-24 a quote", "> Guarda questa riga\n> second", "Guarda", "second"),
        ]
        for (id, raw, from, to) in cases {
            let ns = raw as NSString
            let start = ns.range(of: from).location, end = NSMaxRange(ns.range(of: to))
            let h = EditorHarness(raw: raw, selection: NSRange(location: start, length: 0))
            defer { h.tearDown() }
            h.select(NSRange(location: start, length: end - start))
            EditorHarness.spin(0.3)
            h.view.layoutIfNeeded()
            let view = h.view
            guard let display = GlyphInk.selectionDisplay(in: view) else { return XCTFail("\(id): no selection display") }
            // Each handle's bar: its thin, full-height part.
            var bars: [CGRect] = []
            for handle in display.handleViews {
                for part in handle.subviews {
                    let frame: CGRect = part.convert(part.bounds, to: view)
                    if frame.width <= 3, frame.height > 10 { bars.append(frame); break }
                }
            }
            bars.sort { $0.minY < $1.minY }
            guard bars.count == 2, let first = GlyphInk.rect(view, at: start), let last = GlyphInk.rect(view, at: end - 1) else {
                return XCTFail("\(id): bars \(bars)")
            }
            XCTAssertLessThanOrEqual(bars[0].maxX, first.minX - 0.25, "\(id): the start bar \(bars[0]) on '\(from)' ink \(first)")
            XCTAssertGreaterThanOrEqual(bars[1].minX, last.maxX + 0.25, "\(id): the end bar \(bars[1]) on '\(to)' ink \(last)")
        }
    }
}
