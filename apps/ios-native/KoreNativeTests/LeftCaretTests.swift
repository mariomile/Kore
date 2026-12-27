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

    /// UIKit asks once for the caret a key moved, also while the page is
    /// styling lines off the screen: before the key, or in the key's own layout.
    func testAKeyOnAPageStillStylingShowsTheCaret() {
        for (step, left) in [("read", false), ("left and opened again", true)] {
            for early in [true, false] {
                let h = EditorHarness(raw: Self.note, selection: NSRange(location: 0, length: 0)), name = "\(step), styled \(early ? "before" : "after") the key"
                defer { h.tearDown() }
                if left {
                    NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: UIApplication.shared)
                    NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
                }
                NoteTextView.trace = []
                // Styled to its end, and the ask that came with the caret answered.
                h.fill()
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after h.fill")
                h.view.setContentOffset(CGPoint(x: 0, y: 900), animated: false)
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after h.view.setContentOffset")
                h.view.layoutIfNeeded()
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after h.view.layoutIfNeeded")
                XCTAssertGreaterThan(h.view.contentOffset.y, 800, "\(name): the page is away from the caret")
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after XCTAssertGreaterThan")
                // Measured first: UIKit lays the page out to find the caret, and styling ends with a layout.
                let caret = h.view.caretRect(for: h.view.selectedTextRange!.end)
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after let caret = h.view.caretRect")
                h.view.styledAway = true
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after h.view.styledAway = true")
                h.view.scrollRectToVisible(caret, animated: false)
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after h.view.scrollRectToVisible")
                XCTAssertGreaterThan(h.view.contentOffset.y, 800, "\(name): styling alone moves nothing")
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after XCTAssertGreaterThan")

                XCTAssertTrue(h.coordinator.textView(h.view, shouldChangeTextIn: h.view.selectedRange, replacementText: "x"), "\(name): UIKit writes the letter")
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after XCTAssertTrue")
                // The keyboard on the screen writes a pass later than it asks.
                h.view.setNeedsLayout()
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after h.view.setNeedsLayout")
                h.view.layoutIfNeeded()
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after h.view.layoutIfNeeded")
                h.view.styledAway = early
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after h.view.styledAway = early")
                h.view.insertText("x")
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after h.view.insertText")
                h.view.styledAway = true
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after h.view.styledAway = true")
                EditorHarness.spin(0.3)
                XCTAssertLessThan(h.view.contentOffset.y, 400, "\(name): the letter's line is on the page")
                XCTFail("TRACE " + NoteTextView.trace.joined(separator: " ¦ "))
                NoteTextView.seen("[ask] test \(name): offset \(h.view.contentOffset.y) after XCTAssertLessThan")
            }
        }
    }
}
