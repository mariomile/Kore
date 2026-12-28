import SwiftUI
import XCTest
@testable import Kore_Native

@MainActor final class CardDrawingTests: XCTestCase {
    private func look(_ note: String) -> NoteLook {
        NoteLook(preview: CardPreview.make(note), picture: nil, avatars: [:], isSettled: true)
    }

    private func content(_ note: String, title: String = "Harbor plan", pinned: Bool = false, tags: [String] = []) -> CardContent {
        CardContent(title: title, isPinned: pinned, chips: [], look: look(note), tags: tags, day: "2 days ago", inks: 0)
    }

    /// The cards kept their looks when AppKit took their words over from
    /// SwiftUI: a line wraps where it did and is as tall.
    func testWordsAreAsTallAsSwiftUIDrewThem() {
        let long = "The ferry leaves the north pier at seven, and **every other boat** waits for the tide before it follows it out."
        for text in ["Short line", long, "See [the map](https://example.com) and `ferry.md` before *Friday*, then call the pier again."] {
            for width in [180, 240, 301, 420] as [CGFloat] {
                let host = NSHostingView(rootView: Text(CardWords.shared.styled(text)).font(MacTokens.font(MacTokens.textXs)).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true).frame(width: width))
                let drawn = CardDrawing.height(of: CardDrawing.line(text), width: width)
                XCTAssertEqual(drawn, host.fittingSize.height, accuracy: 1, "\(text.prefix(20)) at \(width)")
            }
        }
    }

    func testTheStartOfALongNoteIsCutAndAShortOneIsNot() {
        let short = CardDrawing.card(content("One line."), width: 260).height
        let long = CardDrawing.card(content((1...12).map { "Paragraph \($0) of the harbor plan." }.joined(separator: "\n\n")), width: 260).height
        let bare = CardDrawing.card(content(""), width: 260).height
        XCTAssertGreaterThan(short, bare)
        XCTAssertLessThanOrEqual(long, bare + 10 + CardDrawing.wordsLimit)
        XCTAssertGreaterThan(long, short + 100)
    }

    func testACardIsMeasuredAgainForNewWordsAndANewWidth() {
        let view = CardFaceView()
        let words = "A sentence long enough to wrap onto more lines when its column gets narrow."
        let wide = view.height(of: content(words), at: 400), narrow = view.height(of: content(words), at: 200)
        XCTAssertGreaterThan(narrow, wide)
        XCTAssertGreaterThan(view.height(of: content(words + "\n\nAnd one more."), at: 400), wide)
        XCTAssertEqual(view.height(of: content(words), at: 400), wide)
    }

    func testVoiceOverReadsTheWholeCard() {
        let card = content("- [x] Book the pier\n- Call Ada", pinned: true, tags: ["type/trip"])
        let said = card.spoken(card.drawing(width: 260))
        for words in ["Harbor plan", "Book the pier", "Call Ada", "trip", "2 days ago"] { XCTAssertTrue(said.contains(words), "\(words) in \(said)") }
        XCTAssertFalse(said.contains("•"))
    }

    func testLongTagsShareTheRoomTheDayLeaves() {
        XCTAssertEqual(CardDrawing.shared(100, among: [30, 40]), [30, 40])
        XCTAssertEqual(CardDrawing.shared(100, among: [200, 30]), [70, 30])
        XCTAssertEqual(CardDrawing.shared(100, among: [200, 200]), [50, 50])
        XCTAssertEqual(CardDrawing.shared(100, among: []), [])
    }

    /// A press opens the note, one that turned into a scroll away from it doesn't.
    func testAClickOpensAndAReleaseOutsideDoesNot() throws {
        var opened = 0
        let view = CardFaceView(frame: NSRect(x: 0, y: 0, width: 240, height: 120))
        let window = LiveWindow.make(Color.clear, size: NSSize(width: 400, height: 300), in: self)
        window.contentView?.addSubview(view)
        view.open = { opened += 1 }
        view.show(content("One line."))
        func send(_ type: NSEvent.EventType, _ point: NSPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            type == .leftMouseDown ? view.mouseDown(with: event) : view.mouseUp(with: event)
        }
        try send(.leftMouseDown, NSPoint(x: 20, y: 20)); try send(.leftMouseUp, NSPoint(x: 20, y: 20))
        XCTAssertEqual(opened, 1)
        try send(.leftMouseDown, NSPoint(x: 20, y: 20)); try send(.leftMouseUp, NSPoint(x: 390, y: 20))
        XCTAssertEqual(opened, 1)
    }
}
