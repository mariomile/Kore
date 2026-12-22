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
            ("SEL-20 plain words", "First paragraph of plain words.\n\nThird line.", "paragraph", "Third"),
            ("SEL-21 a heading and a list", "## Plan\nSome words.\n- one item\n  - nested item", "Plan", "nested"),
            ("SEL-22 a task", "- [ ] first task\n- [ ] third task", "first", "third"),
            ("SEL-23 bold", "Words with **bold** here.\nNext with `code`.", "bold", "Next"),
            ("SEL-24 a quote", "> Guarda questa riga\n> second", "Guarda", "second"),
            // The selection's last characters are the hidden `**`: the bar stands off the "f".
            ("SEL-25 past hidden syntax", "Some first line.\n\nWords with **half** here.", "first", "half**"),
            ("SEL-29 between marks", "Say (hello) now.\n\nThen (world) too.", "hello", "world"),
            ("SEL-26 accents and emoji", "Un e\u{0301}lan qui.\n\nEnds with 🎉 here.", "e\u{0301}lan", "🎉"),
        ]
        for (id, raw, from, to) in cases {
            let ns = raw as NSString
            let start = ns.range(of: from).location, end = NSMaxRange(ns.range(of: to))
            // `**` draws nothing: its last letter is before it.
            let letters = to.replacingOccurrences(of: "*", with: "")
            let lastLetter = ns.rangeOfComposedCharacterSequence(at: ns.range(of: to).location + (letters as NSString).length - 1).location
            guard let (h, bars) = select(raw, from: start, to: end, id) else { continue }
            defer { h.tearDown() }
            guard let first = GlyphInk.rect(h.view, at: start), let last = GlyphInk.rect(h.view, at: lastLetter) else {
                XCTFail("\(id): no ink")
                continue
            }
            XCTAssertLessThanOrEqual(bars.start.maxX, first.minX - 0.25, "\(id): the start bar \(bars.start) on '\(from)' ink \(first)")
            XCTAssertGreaterThanOrEqual(bars.end.minX, last.maxX + 0.25, "\(id): the end bar \(bars.end) on '\(to)' ink \(last)")
        }
    }

    /// Inside a word there is no room for a bar: it stands midway between the
    /// two letters, on neither more than on the other.
    func testABarInsideAWordStandsBetweenItsLetters() {
        let raw = "Third line."
        guard let (h, bars) = select(raw, from: 2, to: 8, "SEL-27") else { return }
        defer { h.tearDown() }
        for (bar, left) in [(bars.start, 1), (bars.end, 7)] {
            guard let before = GlyphInk.rect(h.view, at: left), let after = GlyphInk.rect(h.view, at: left + 1) else { return XCTFail("SEL-27: no ink") }
            XCTAssertEqual(bar.midX, (before.maxX + after.minX) / 2, accuracy: 0.35, "SEL-27: \(bar) between \(before) and \(after)")
        }
    }

    /// The rects of words that are not the selection (a found word's wash, a
    /// held link's glow) stay on the words: they have no handles to clear.
    func testOnlyTheSelectionMakesRoomForHandles() {
        let raw = "First paragraph of plain words."
        let word = (raw as NSString).range(of: "paragraph")
        let h = EditorHarness(raw: raw, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        guard let from = h.view.position(from: h.view.beginningOfDocument, offset: word.location),
              let to = h.view.position(from: from, offset: word.length), let range = h.view.textRange(from: from, to: to) else { return XCTFail("SEL-28: no range") }
        let plain = h.view.selectionRects(for: range).map(\.rect).filter { $0.width > 1 }
        XCTAssertEqual(plain.first?.minX ?? 0, h.view.caretRect(for: from).minX, accuracy: 0.1, "SEL-28")
        XCTAssertEqual(plain.first?.maxX ?? 0, h.view.caretRect(for: to).minX, accuracy: 0.1, "SEL-28")
        h.select(word)
        let selected = h.view.selectionRects(for: range).map(\.rect).filter { $0.width > 1 }
        XCTAssertLessThan(selected.first?.minX ?? 0, plain.first?.minX ?? 0, "SEL-28: the selection does make room")
    }

    /// The two bars UIKit draws for a selection, first and last.
    private func select(_ raw: String, from: Int, to: Int, _ id: String) -> (EditorHarness, (start: CGRect, end: CGRect))? {
        let h = EditorHarness(raw: raw, selection: NSRange(location: from, length: 0))
        h.select(NSRange(location: from, length: to - from))
        EditorHarness.spin(0.3)
        h.view.layoutIfNeeded()
        let view = h.view
        var bars: [CGRect] = []
        for handle in GlyphInk.selectionDisplay(in: view)?.handleViews ?? [] {
            // Each handle's bar: its thin, full-height part.
            for part in handle.subviews {
                let frame: CGRect = part.convert(part.bounds, to: view)
                if frame.width <= 3, frame.height > 10 { bars.append(frame); break }
            }
        }
        bars.sort { abs($0.midY - $1.midY) > 4 ? $0.minY < $1.minY : $0.minX < $1.minX }
        guard bars.count == 2 else {
            XCTFail("\(id): bars \(bars)")
            h.tearDown()
            return nil
        }
        return (h, (bars[0], bars[1]))
    }
}
