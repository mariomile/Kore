import XCTest
@testable import Kore_Native

/// The app left and opened again while the page is scrolled away from the
/// caret: the page stays where it was read, however late the keyboard comes
/// back, and goes to the caret again once it has moved.
@MainActor
final class LeftCaretTests: XCTestCase {
    private static let note = (1...80).map { "Paragraph \($0), long enough to wrap on the narrow page of a phone and keep it tall." }.joined(separator: "\n\n")

    /// UIKit asks as it lays the page out: no styling is waiting for its layout then.
    private func offsetAsked(_ view: NoteTextView) -> CGFloat {
        view.setNeedsLayout()
        view.layoutIfNeeded()
        view.scrollRectToVisible(view.caretRect(for: view.selectedTextRange!.end), animated: false)
        return view.contentOffset.y
    }

    func testAKeyboardBackLateDoesNotMoveThePage() {
        let h = EditorHarness(raw: Self.note, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        XCTAssertTrue(h.view.isFirstResponder)
        func read() -> CGFloat {
            h.view.setContentOffset(CGPoint(x: 0, y: 900), animated: false)
            return h.view.contentOffset.y
        }
        XCTAssertGreaterThan(read(), 800)
        XCTAssertLessThan(offsetAsked(h.view), 400, "never left: the caret is shown when asked for")

        let page = read()
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: UIApplication.shared)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
        XCTAssertEqual(offsetAsked(h.view), page, accuracy: 1, "asked once the app is in front again: the page stays")

        h.view.selectedRange = NSRange(location: 3, length: 0)
        XCTAssertLessThan(offsetAsked(h.view), 400, "the caret has moved: it is shown")
        h.view.selectedRange = NSRange(location: 0, length: 0)
        XCTAssertGreaterThan(read(), 800)
        XCTAssertLessThan(offsetAsked(h.view), 400, "and shown from then on, also back where it was left")
    }

    /// UIKit asks once for the caret a key moved, and the ask is lost when the
    /// page is styling itself just then: the first key goes there by itself.
    func testTheFirstKeyAfterComingBackShowsTheCaret() async throws {
        let h = EditorHarness(raw: Self.note, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: UIApplication.shared)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
        h.view.setContentOffset(CGPoint(x: 0, y: 900), animated: false)
        XCTAssertGreaterThan(h.view.contentOffset.y, 800)
        h.view.styledAway = true
        h.type("x")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertLessThan(h.view.contentOffset.y, 400, "the key's line is on the page")
    }
}
