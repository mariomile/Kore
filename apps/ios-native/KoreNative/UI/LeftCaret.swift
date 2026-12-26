import UIKit

/// Where a note's caret or selection stood when the person left the app; nil
/// while the app is in front. The keyboard goes as the app is left and comes
/// back as it is opened again, and both times UIKit asks the page to show the
/// caret: a page scrolled away from it to read jumped back to it.
@MainActor
final class LeftCaret: NSObject {
    private weak var view: UITextView?
    private var place: NSRange?

    init(view: UITextView) {
        self.view = view
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(left), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(opened), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    /// The app is away and the caret hasn't moved since: nobody asks to see
    /// it but the keyboard. One placed meanwhile (a widget opens the note to
    /// write at its end) is shown.
    var stands: Bool { place != nil && place == view?.selectedRange }

    @objc private func left() { place = view?.isFirstResponder == true ? view?.selectedRange : nil }
    @objc private func opened() { place = nil }
}
