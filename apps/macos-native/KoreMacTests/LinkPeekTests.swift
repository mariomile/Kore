import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// The card of a `[[link]]` or a footnote comes up each time the pointer rests
/// on it, not only the first.
@MainActor final class LinkPeekTests: XCTestCase {
    private struct Page: NSViewRepresentable {
        let scroll: NSScrollView
        func makeNSView(context: Context) -> NSScrollView { scroll }
        func updateNSView(_ view: NSScrollView, context: Context) {}
    }

    /// A delegate the text storage does not keep by itself.
    private var styler: MacMarkdownStyler?

    override func tearDown() async throws { LinkPeek.shared.close() }

    /// `note` in a window built as the app's: the editor inside a hosting view.
    private func editor(_ note: String, width: CGFloat = 700) async throws -> MacNoteTextView {
        let styler = MacMarkdownStyler()
        self.styler = styler
        let text = MacNoteTextView(usingTextLayoutManager: true)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 400))
        scroll.documentView = text
        text.frame = scroll.bounds
        text.textStorage?.delegate = styler
        text.string = note
        _ = LiveWindow.make(Page(scroll: scroll), size: scroll.frame.size, in: self)
        try await LiveWindow.live(0.4)
        return text
    }

    /// The middle of the `count`th `words` of the note.
    private func middle(of words: String, _ count: Int = 1, in text: MacNoteTextView) throws -> NSPoint {
        let note = text.string as NSString
        var range = NSRange(location: 0, length: 0)
        for _ in 0..<count {
            let from = NSMaxRange(range)
            range = note.range(of: words, range: NSRange(location: from, length: note.length - from))
        }
        let box = try XCTUnwrap(text.glyphRect(for: range))
        return NSPoint(x: box.midX, y: box.midY)
    }

    private func moved(to point: NSPoint, in text: MacNoteTextView) throws -> NSEvent {
        let window = try XCTUnwrap(text.window)
        return try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: text.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    }

    private func move(to point: NSPoint, in text: MacNoteTextView) throws { text.mouseMoved(with: try moved(to: point, in: text)) }

    /// Rests the pointer on the middle of `words` three times, away in
    /// between: a card each time, and the place still belongs to the note.
    private func restThreeTimes(on words: String, in note: String) async throws {
        let text = try await editor(note)
        var cards = 0
        text.onHover = { [weak text] _, glyphs in
            guard let text else { return }
            cards += 1
            // Any real card will do: what matters is where it points.
            LinkPeek.shared.show(footnote: "1", at: glyphs, in: text)
        }
        let place = try middle(of: words, in: text), away = try middle(of: "Plain", in: text)
        for round in 1...3 {
            try move(to: place, in: text)
            try await LiveWindow.live(0.7)
            XCTAssertEqual(cards, round, "the pointer rests on “\(words)”, time \(round)")
            try move(to: away, in: text)
            try await LiveWindow.live(0.4)
        }
        XCTAssertTrue(text.pointerLandsHere(try moved(to: place, in: text)), "a click on “\(words)” reaches the note")
    }

    /// The stand-in the first card pointed at stayed over the link and took
    /// the pointer: no second card, and no click on what was under it.
    func testALinksCardComesBackEachTimeThePointerDoes() async throws {
        try await restThreeTimes(on: "Target", in: "Plain words\n\nSee [[Target]] today.\n\n[^1]: On the call.\n")
    }

    func testAFootnotesCardComesBackEachTimeThePointerDoes() async throws {
        try await restThreeTimes(on: "1", in: "Plain words\n\nDecided here[^1] and there.\n\n[^1]: On the call.\n")
    }

    /// Its marks are hidden, and take none of its first and last letters.
    func testALinkAnswersAcrossItsWholeWidth() async throws {
        let text = try await editor("Plain words\n\nSee [[Target]] and[^1] today.\n\n[^1]: On the call.\n")
        for (words, key) in [("Target", NSAttributedString.Key.macLink), ("1", .macFootnote)] {
            let box = try XCTUnwrap(text.glyphRect(for: (text.string as NSString).range(of: words)))
            let missed = stride(from: box.minX + 0.5, to: box.maxX, by: 1).filter { text.attribute(key, at: NSPoint(x: $0, y: box.midY)) == nil }
            XCTAssertEqual(missed.map { $0 - box.minX }, [], "“\(words)” is \(box.width) wide")
        }
    }

    /// The card closes once the pointer is on no row of its link.
    func testALinkThatWrapsIsOneLinkOnEachOfItsRows() async throws {
        let label = "the long name of a note that goes on well past the end of its first row and on to the next"
        let text = try await editor("Plain words\n\nSee [[Target|\(label)]] today.\n", width: 420)
        for words in ["the long", "to the next"] {
            let point = try middle(of: words, in: text), glyphs = text.linkGlyphs(at: point)
            XCTAssertGreaterThan(glyphs.rows.count, 1, "the link wraps")
            XCTAssertTrue(glyphs.pointed.contains(point), "the card points at the row under the pointer, on “\(words)”")
            XCTAssertTrue(glyphs.rows.contains { $0.contains(point) }, "and stays up there")
        }
    }

    func testTwoLinksToOneNoteSideBySideEachHaveTheirCard() async throws {
        let text = try await editor("Plain words\n\n[[Target]] [[Target]]\n")
        var cards: [NSRect] = []
        text.onHover = { _, glyphs in cards.append(glyphs.pointed) }
        for count in 1...2 {
            try move(to: middle(of: "Target", count, in: text), in: text)
            try await LiveWindow.live(0.7)
        }
        XCTAssertEqual(cards.count, 2)
        XCTAssertNotEqual(cards.first?.minX, cards.last?.minX)
    }
}
