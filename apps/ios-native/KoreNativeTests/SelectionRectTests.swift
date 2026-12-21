import XCTest
@testable import Kore_Native

/// A selection's highlight on each line starts at that line's first letter,
/// never over a bullet, a checkbox or a quote bar (Craft's selection; Mario,
/// 2026-12-20: "start exactly at first letter, nothing spilling out").
@MainActor
final class SelectionRectTests: XCTestCase {
    func testEachLineIsLitFromItsFirstLetter() {
        let notes = [
            ("SEL-01", "Intro words\n- one item\n- two item\n  - nested item\nAfter", "Intro", "Aft"),
            ("SEL-02", "Words\n- [ ] first task\n- [x] done task\nEnd", "Words", "End"),
            ("SEL-03", "Words\n> A quote line\n> second quote\nEnd", "Words", "End"),
            ("SEL-04", "Words\n1. first\n2. second\nEnd", "Words", "End"),
        ]
        for (id, raw, from, to) in notes {
            let ns = raw as NSString
            let start = ns.range(of: from).location, end = NSMaxRange(ns.range(of: to))
            let h = EditorHarness(raw: raw, selection: NSRange(location: start, length: end - start))
            defer { h.tearDown() }
            EditorHarness.spin(0.1)
            let view = h.view
            guard let a = view.position(from: view.beginningOfDocument, offset: start),
                  let b = view.position(from: view.beginningOfDocument, offset: end),
                  let range = view.textRange(from: a, to: b) else { XCTFail(id); continue }
            let rects = view.selectionRects(for: range).map(\.rect).filter { $0.width > 0.5 && $0.height > 0.5 }
            XCTAssertFalse(rects.isEmpty, id)
            // The first line holds plain words: lit from the page's edge.
            XCTAssertEqual(rects.first?.minX ?? 0, view.textContainerInset.left + view.textContainer.lineFragmentPadding, accuracy: 1, "\(id): the first line's own words")
            for rect in rects {
                guard let words = view.wordsStart(onLineAt: rect.midY) else { continue }
                XCTAssertEqual(rect.minX, words, accuracy: 1, "\(id): the line at y \(rect.midY) is lit from \(rect.minX), its words start at \(words)")
            }
        }
    }
}
