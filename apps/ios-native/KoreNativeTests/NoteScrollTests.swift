import XCTest
@testable import Kore_Native

/// Who may move a note's page, on the real editor: UIKit's asks to show the
/// caret, the app's own moves and the place a jump landed on.
@MainActor
final class NoteScrollTests: XCTestCase {
    private static let note = "# Note\n\n" + (1...120).map { "Paragraph \($0), long enough to wrap on the narrow page of a phone and keep it tall." }.joined(separator: "\n\n")

    private func open(caret: Int = 10) -> EditorHarness {
        let h = EditorHarness(raw: Self.note, selection: NSRange(location: caret, length: 0))
        h.fill()
        return h
    }

    /// The page scrolled away from the caret, to read: where it stands, as the
    /// lines above get their true heights.
    @discardableResult
    private func read(_ h: EditorHarness, at offset: CGFloat = 1500) -> CGFloat {
        h.view.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
        h.view.layoutIfNeeded()
        XCTAssertEqual(h.view.contentOffset.y, offset, accuracy: 20, "the page is away from the caret")
        return h.view.contentOffset.y
    }

    private func place(_ offset: Int, _ h: EditorHarness) -> UITextRange {
        let place = h.view.position(from: h.view.beginningOfDocument, offset: offset)!
        return h.view.textRange(from: place, to: place)!
    }

    private func caret(at offset: Int, _ h: EditorHarness) -> CGRect { h.view.caretRect(for: place(offset, h).start) }

    /// A finger on the first words of a paragraph halfway down the page, whose place in the text it returns.
    @discardableResult
    private func tap(_ h: EditorHarness) throws -> Int {
        h.view.layoutIfNeeded()
        let words = try XCTUnwrap((1...120).lazy.map { (Self.note as NSString).range(of: "Paragraph \($0),").location }
            .first { self.caret(at: $0, h).midY > h.view.bounds.midY })
        let line = caret(at: words, h)
        _ = h.view.hitTest(CGPoint(x: line.minX + 2, y: line.midY), with: TouchEvent())
        return words
    }

    private func leaveAndComeBack() {
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: UIApplication.shared)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
    }

    /// The tap that opens a note low on the page: UIKit then asks for the
    /// note's end, where it wanted the caret. The tapped line is shown instead.
    func testAnAskForTheNotesEndShowsTheTappedLine() throws {
        let h = open()
        defer { h.tearDown() }
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.1)
        read(h)
        let words = try tap(h)
        XCTAssertTrue(h.view.becomeFirstResponder())
        h.view.layoutIfNeeded()
        XCTAssertEqual(h.view.selectedRange.location, words)
        h.view.scrollRectToVisible(caret(at: h.view.textStorage.length, h), animated: false)
        let page = h.view.bounds
        XCTAssertTrue(page.contains(CGPoint(x: page.midX, y: h.caretRect.midY)), "the caret \(h.caretRect) is on the page \(page)")
    }

    /// Left right after that tap: nothing the keyboard asks as it comes back
    /// moves the page or the caret, until the next touch.
    func testLeavingWithATappedCaretKeepsThePageAndTheCaret() throws {
        let h = open()
        defer { h.tearDown() }
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.1)
        read(h)
        let words = try tap(h)
        XCTAssertTrue(h.view.becomeFirstResponder())
        h.view.layoutIfNeeded()
        let page = read(h, at: 3000)
        leaveAndComeBack()
        h.view.scrollRectToVisible(h.caretRect, animated: false)
        XCTAssertEqual(h.view.contentOffset.y, page, accuracy: 1, "the page stays")
        h.view.selectedTextRange = place(h.view.textStorage.length, h)
        XCTAssertEqual(h.view.selectedRange.location, words, "and so does the caret")

        try tap(h)
        h.view.selectedTextRange = place(words + 3, h)
        XCTAssertEqual(h.view.selectedRange.location, words + 3, "a touch lets the caret go")
        h.view.scrollRectToVisible(h.caretRect, animated: false)
        XCTAssertLessThan(h.view.contentOffset.y, 2900, "and the page")
    }

    /// A selection made again where the app was left is shown: a hardware key
    /// says the person is back, before the caret has moved.
    func testAHardwareKeyAfterComingBackShowsTheCaret() {
        let h = open()
        defer { h.tearDown() }
        read(h)
        leaveAndComeBack()
        h.view.scrollRectToVisible(h.caretRect, animated: false)
        XCTAssertEqual(h.view.contentOffset.y, 1500, accuracy: 1, "only the keyboard asks: the page stays")
        h.view.pressesBegan([], with: nil)
        h.view.scrollRectToVisible(h.caretRect, animated: false)
        XCTAssertLessThan(h.view.contentOffset.y, 400, "a key asks: the caret is shown")
    }

    /// Return in the title's first place can write nothing: once the editor is
    /// done with a key, text styled off the screen moves nothing again.
    func testAKeyThatWroteNothingLeavesThePageWhereItIsRead() {
        let h = open()
        defer { h.tearDown() }
        read(h)
        let caret = h.caretRect
        styled(h)
        h.view.scroll.keyComes()
        h.view.scroll.keyDone()
        h.view.scrollRectToVisible(caret, animated: false)
        XCTAssertEqual(h.view.contentOffset.y, 1500, accuracy: 1, "the key is over")
        h.view.scroll.keyComes()
        h.view.scrollRectToVisible(caret, animated: false)
        XCTAssertLessThan(h.view.contentOffset.y, 400, "a key at work shows its caret")
    }

    /// A key is over with the layout that follows what it wrote.
    func testTheLayoutAfterAKeyEndsIt() {
        let h = open()
        defer { h.tearDown() }
        h.key("x")
        h.view.layoutIfNeeded()
        read(h)
        let caret = h.caretRect
        styled(h)
        h.view.scrollRectToVisible(caret, animated: false)
        XCTAssertEqual(h.view.contentOffset.y, 1500, accuracy: 1)
        h.view.setNeedsLayout()
        h.view.layoutIfNeeded()
        h.view.scrollRectToVisible(caret, animated: false)
        XCTAssertLessThan(h.view.contentOffset.y, 400, "laid out: the ask counts")
    }

    /// While lines change in place, UIKit's ask for a caret that stands
    /// elsewhere for a moment is dropped, not kept for later.
    func testNoAskMovesAPageThatKeepsItsPlace() {
        let h = open()
        defer { h.tearDown() }
        read(h, at: 3000)
        h.view.keepingPlace { h.view.scrollRectToVisible(h.caretRect, animated: false) }
        XCTAssertEqual(h.view.contentOffset.y, 3000, accuracy: 1)
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.view.contentOffset.y, 3000, accuracy: 1, "nor a turn later")
        // Finding the caret styles its lines: an ask counts from the next layout on.
        let caret = h.caretRect
        h.view.setNeedsLayout()
        h.view.layoutIfNeeded()
        h.view.scrollRectToVisible(caret, animated: false)
        // Screens away: the page goes there on the next turn.
        EditorHarness.spin(0.1)
        XCTAssertLessThan(h.view.contentOffset.y, 400, "asked again, it is shown")
    }

    /// The place a jump landed on is held against moves nobody made, and let
    /// go by the app's own scroll, a finger and what is typed.
    func testWhereAJumpLandedIsHeldUntilSomebodyMovesOn() {
        let far = (Self.note as NSString).range(of: "Paragraph 90,").location
        let ends: [(String, (EditorHarness) -> Void)] = [
            ("nobody", { _ in }),
            ("a scroll", { $0.view.setContentOffset($0.view.contentOffset, animated: false) }),
            ("a finger", { _ = $0.view.hitTest(CGPoint(x: 200, y: $0.view.contentOffset.y + 300), with: TouchEvent()) }),
            ("a letter", { $0.view.textStorage.replaceCharacters(in: NSRange(location: $0.view.textStorage.length, length: 0), with: "x") }),
        ]
        for (name, end) in ends {
            let h = open()
            defer { h.tearDown() }
            h.view.scrollRangeToVisible(NSRange(location: far, length: 0))
            h.view.layoutIfNeeded()
            let landed = caret(at: far, h).minY - h.view.contentOffset.y
            end(h)
            // As UIKit moves the page by its guess of the text above.
            h.view.contentOffset.y -= 200
            h.view.setNeedsLayout()
            h.view.layoutIfNeeded()
            let now = caret(at: far, h).minY - h.view.contentOffset.y
            XCTAssertEqual(now, name == "nobody" ? landed : landed + 200, accuracy: 2, "\(name)")
        }
    }

    /// A page whose lines changed under it is held where it was read.
    func testAPageThatKeptItsPlaceIsHeldThereToo() {
        let h = open()
        defer { h.tearDown() }
        read(h, at: 3000)
        h.view.keepingPlace {}
        h.view.contentOffset.y -= 200
        h.view.setNeedsLayout()
        h.view.layoutIfNeeded()
        XCTAssertEqual(h.view.contentOffset.y, 3000, accuracy: 2)
    }

    /// The page turned on its side goes back to a caret that was in sight,
    /// also with the keyboard down, and leaves one that was not where it is.
    func testANewWidthBringsBackACaretThatWasInSight() {
        for (inSight, name) in [(true, "in sight"), (false, "away")] {
            let caret = (Self.note as NSString).range(of: "Paragraph 60,").location
            let h = open(caret: caret)
            defer { h.tearDown() }
            h.view.revealCaret()
            if !inSight { read(h, at: 0) }
            _ = h.view.resignFirstResponder()
            EditorHarness.spin(0.1)
            h.window.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
            h.window.rootViewController?.view.setNeedsLayout()
            h.window.rootViewController?.view.layoutIfNeeded()
            EditorHarness.spin(0.4)
            h.view.layoutIfNeeded()
            let page = h.view.bounds
            XCTAssertEqual(page.contains(CGPoint(x: page.midX, y: h.caretRect.midY)), inSight, "\(name): the caret \(h.caretRect) on the page \(page)")
        }
    }

    /// Text styled off the screen, before the layout that follows.
    private func styled(_ h: EditorHarness) { h.view.scroll.styledAway() }
}
