import UIKit

/// Where a note's caret or selection stood as the person left the app. The
/// keyboard goes with the app and comes back with it, and both times UIKit asks
/// the page to show the caret: a page scrolled away from it to read jumped.
/// Never by the app's state or the clock: on a busy phone the keyboard is back,
/// and asks, well after the app is in front again.
@MainActor
final class LeftCaret: NSObject {
    private weak var view: UITextView?
    private var place: NSRange?

    init(view: UITextView) {
        self.view = view
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(left), name: UIApplication.willResignActiveNotification, object: nil)
    }

    /// Whether only the keyboard can be asking to see the caret: it stands
    /// where it was left, and nobody has touched the note or pressed a key.
    /// Once it has moved (a letter typed), every ask counts again.
    func stands() -> Bool {
        guard let place else { return false }
        if place != view?.selectedRange { letGo() }
        return self.place != nil
    }

    /// The person is back at the note.
    func letGo() { place = nil }

    @objc private func left() { place = view?.isFirstResponder == true ? view?.selectedRange : nil }
}
