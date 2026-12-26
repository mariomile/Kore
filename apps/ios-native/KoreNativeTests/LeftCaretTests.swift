import XCTest
@testable import Kore_Native

/// The app left while the page is scrolled away from the caret: UIKit's
/// keyboard asks to see the caret on the way out and back in, and the page
/// stays where it was read.
@MainActor
final class LeftCaretTests: XCTestCase {
    private static let note = (1...80).map { "Paragraph \($0), long enough to wrap on the narrow page of a phone and keep it tall." }.joined(separator: "\n\n")

    private func asked(_ view: NoteTextView) -> CGFloat {
        view.scrollRectToVisible(view.caretRect(for: view.selectedTextRange!.end), animated: false)
        EditorHarness.spin(0.1)
        return view.contentOffset.y
    }

    func testTheKeyboardDoesNotMoveThePageWhileTheAppIsAway() {
        let h = EditorHarness(raw: Self.note, selection: NSRange(location: 0, length: 0))
        defer {
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
            h.tearDown()
        }
        XCTAssertTrue(h.view.becomeFirstResponder())
        EditorHarness.spin(0.3)
        func read() -> CGFloat {
            h.view.setContentOffset(CGPoint(x: 0, y: 900), animated: false)
            EditorHarness.spin(0.1)
            return h.view.contentOffset.y
        }
        let page = read()
        XCTAssertGreaterThan(page, 800, "the page is scrolled away from the caret")
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: UIApplication.shared)
        XCTAssertEqual(asked(h.view), page, accuracy: 1, "left with the caret above: the page stays")

        h.view.selectedRange = NSRange(location: 3, length: 0)
        XCTAssertLessThan(asked(h.view), 400, "a caret placed while away is shown")

        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
        XCTAssertGreaterThan(read(), 800)
        XCTAssertLessThan(asked(h.view), 400, "in front again, the caret is shown when asked for")
    }
}
