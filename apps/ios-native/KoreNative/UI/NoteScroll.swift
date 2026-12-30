import UIKit

/// Who may move a note's page now. UIKit asks to show the caret whenever it
/// takes the focus, thinks the text was typed in or brings the keyboard back,
/// and most of those asks would take the page from under the reader:
/// `asked(selection:)` says which count. The rest is what the page does by
/// itself: the place it holds after a jump, and the caret a new width brings back.
///
/// An object the view makes on first use, never fields of the view: UIKit
/// makes that view without running Swift's initial values, and the zeros it
/// starts with would read as states nobody set.
@MainActor
final class NoteScroll {
    // MARK: The page

    /// Where a jump put a paragraph, and how long the text was then.
    struct Landing {
        let place: NoteTextView.Place
        let length: Int
    }

    private enum Page {
        case free
        /// Held where the jump landed until the reader scrolls or types.
        /// TextKit goes on guessing the height of what is above, and UIKit
        /// moves the page along only about right: the line ended up to a third
        /// of a screen away.
        case landed(Landing)
        /// On its way to a place (`NoteTextView.go`), or kept at one while its
        /// lines change. What it passes keeps its style for now, as each change
        /// of height there moves the place too. And UIKit's scroll to the caret
        /// is dropped: far away it ends in a `revealCaret` on the next turn,
        /// which took the page from the place to the end of a long selection.
        /// `from` is held again when the page turns out not to move.
        case going(from: Landing?)
    }

    private var page = Page.free

    var isGoing: Bool { if case .going = page { true } else { false } }

    /// The place to hold the page at, none while it is on its way to one.
    var landing: Landing? { if case .landed(let landing) = page { landing } else { nil } }

    func goes() {
        if case .landed(let landing) = page { page = .going(from: landing) } else if !isGoing { page = .going(from: nil) }
    }

    func arrives() {
        if case .going(let landing) = page { page = landing.map(Page.landed) ?? .free }
    }

    /// An empty text has no place to hold.
    func lands(_ landing: Landing) {
        let landing = landing.length > 0 ? landing : nil
        page = isGoing ? .going(from: landing) : landing.map(Page.landed) ?? .free
    }

    /// The page was scrolled, by the app or for UIKit, or the text is another one.
    func leavesLanding() { page = isGoing ? .going(from: nil) : .free }

    // MARK: The person

    /// Where a finger came down on the text itself, and when.
    struct Touch {
        let point: CGPoint
        let time: CFTimeInterval
    }

    private enum Hand {
        /// Nothing was touched since a hardware key, or a view laid over the text was.
        case away
        case touched(Touch)
        /// The caret stays where the tap that opened the note for editing put
        /// it, until the person or the app does something: a new touch, a key,
        /// the keyboard's trackpad, a change to the text, the app's own move,
        /// or the keyboard going away. Never by the clock: UIKit's late
        /// placements come as late as the keyboard is slow.
        case holdsCaret(Touch)
    }

    private var hand = Hand.away
    /// Where the caret or selection stood as the person left the app. The
    /// keyboard goes with the app and comes back with it, and both times UIKit
    /// asks the page to show the caret: a page scrolled away from it to read
    /// jumped. Never by the app's state or the clock: on a busy phone the
    /// keyboard is back, and asks, well after the app is in front again.
    private var left: NSRange?
    /// The note took the focus and no finger came down since. Once focused,
    /// TextKit finds every point at the end of the note until it lays its
    /// viewport out again: a double tap whose second touch came before that
    /// selected the note's last word. The next touch lays it out, so the focus
    /// itself pays nothing (the first tap's place is held, see `holdsCaret`).
    private var isFocusFresh = false

    var touch: Touch? {
        switch hand {
        case .away: nil
        case .touched(let touch), .holdsCaret(let touch): touch
        }
    }

    /// A finger came down on the text just now: a move of the caret is its own.
    var isTapped: Bool { touch.map { CACurrentMediaTime() - $0.time < 0.6 } ?? false }

    var holdsCaret: Bool { if case .holdsCaret = hand { true } else { false } }

    /// A finger came down: on the text at `point`, or with nil on something else.
    func touched(at point: CGPoint?) {
        hand = point.map { .touched(Touch(point: $0, time: CACurrentMediaTime())) } ?? .away
        left = nil
        leavesLanding()
    }

    /// A hardware key.
    func pressed() {
        hand = .away
        left = nil
    }

    /// The caret is where the last touch put it, and stays there.
    func holdCaret() {
        if let touch { hand = .holdsCaret(touch) }
    }

    func letCaretGo() {
        if let touch { hand = .touched(touch) }
    }

    func leftApp(selection: NSRange?) { left = selection }

    func focused() { isFocusFresh = true }

    /// True once after the note took the focus.
    func takeFreshFocus() -> Bool {
        defer { isFocusFresh = false }
        return isFocusFresh
    }

    // MARK: The text

    /// The key at work, until the layout that follows what it wrote. The
    /// scroll to the caret is for it then, also when that pass styles lines:
    /// UIKit asks once, and a letter typed on a page still styling left the
    /// caret off the screen. The keyboard may write a pass later than it asks.
    private enum Key { case none, coming, written }
    private var key = Key.none
    /// Text was styled off screen. UIKit takes any change of the text as
    /// typing and scrolls to the caret in the next layout: not for that one.
    private var isStyledAway = false

    func keyComes() {
        key = .coming
        left = nil
    }

    /// The text has changed: by the key, if one is at work.
    func textWritten() {
        if key != .none { key = .written }
    }

    /// The editor has done what the key does, maybe nothing.
    func keyDone() {
        if key == .coming { key = .none }
    }

    func styledAway() { isStyledAway = true }

    func laidOut() {
        isStyledAway = false
        if key == .written { key = .none }
    }

    // MARK: The width

    /// The caret was on screen when the width began to change (a rotation, a
    /// resized window): it is brought back on screen once the text has wrapped
    /// again, as the lines above it grow or shrink.
    private var bringsCaretBack = false

    func widthChanges(caretInSight: Bool) {
        if caretInSight { bringsCaretBack = true }
    }

    /// True once after a width that changed under a caret in sight.
    func takeCaretBack() -> Bool {
        defer { bringsCaretBack = false }
        return bringsCaretBack
    }

    // MARK: UIKit asks

    enum Answer { case nothing, tappedLine, asked }

    /// What UIKit's ask to show a place is worth, with the caret or selection
    /// at `selection`. `tappedLine`: the scroll goes with the place UIKit
    /// wanted for the caret, the end of the note, however far from the line tapped.
    func asked(selection: NSRange) -> Answer {
        if isGoing { return .nothing }
        // Only the keyboard can be asking while the caret stands where it was
        // left, and nobody has touched the note or pressed a key. Once it has
        // moved (a letter typed), every ask counts again.
        if left == selection { return .nothing }
        left = nil
        if holdsCaret { return .tappedLine }
        return isStyledAway && key == .none ? .nothing : .asked
    }
}
