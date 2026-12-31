import UIKit

// Taking the page to a place: the caret, a heading, a found word, and back to
// where it was read. Whether it may move at all is `NoteScroll`'s.

extension NoteTextView {
    func bring(_ rect: CGRect, animated: Bool) {
        var visible = bounds.height - adjustedContentInset.top
        if let keyboard = Self.keyboard.frame, window != nil {
            visible -= max(0, bounds.maxY - convert(keyboard, from: nil).minY)
        }
        var target = rect.insetBy(dx: 0, dy: -Tokens.space2)
        // UIKit asks for the caret's line down to the end of the bottom
        // inset; only the text is worth bringing into view.
        // Only a rect reaching past the text laid out so far can reach its end.
        let laidOut = (textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0) + textContainerInset.top
        if target.maxY > laidOut - Tokens.space4,
           let end = lastLineBottom().map({ $0 + textContainerInset.top + Tokens.space4 }), target.maxY > end {
            target.size.height = max(0, end - target.minY)
        }
        let windowTop = contentOffset.y + adjustedContentInset.top
        var y = contentOffset.y
        if target.maxY > windowTop + visible { y += target.maxY - (windowTop + visible) }
        // A rect taller than the page shows its top.
        if target.minY < y + adjustedContentInset.top { y = target.minY - adjustedContentInset.top }
        let most = max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        y = min(max(-adjustedContentInset.top, y), most)
        if abs(y - contentOffset.y) > 0.5 { setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: animated) }
    }

    /// Where the keyboard sits on screen, nil while it is down.
    static let keyboard = KeyboardFrame()

    /// Scrolls just enough that the caret's line, with a little room around
    /// it, sits in the visible page. Edits that replace the text themselves
    /// (a list carried on with Return, a removed marker) skip UIKit's own
    /// caret scrolling, which also measures before the new line is laid out.
    func revealCaret(afterResize: Bool = false) {
        ScrollProbe.log("asked_caret resize=\(afterResize) \(ScrollProbe.state) by=\(ScrollProbe.caller())")
        setNeedsLayout()
        layoutIfNeeded()
        guard let end = selectedTextRange?.end else { return }
        let at = offset(from: beginningOfDocument, to: end)
        // After a reflow, settle the short stretch above a nearby caret
        // before scrolling. For a distant one keep the work viewport-sized.
        if afterResize, at <= 2 * MarkdownStyler.slice,
           let layout = textLayoutManager, let content = layout.textContentManager,
           let to = content.location(content.documentRange.location, offsetBy: at),
           let prefix = NSTextRange(location: content.documentRange.location, end: to) {
            fill?.style(around: NSRange(location: 0, length: at))
            layout.ensureLayout(for: prefix)
        }
        _ = goNear(at)
        bring(caretRect(for: end).insetBy(dx: 0, dy: -Tokens.space2), animated: false)
    }

    /// The first paragraph on screen, and where its top sits in the page.
    struct Place { var offset: Int; let y: CGFloat }

    func place() -> Place? {
        if viewportLags { layOutShown() }
        guard let layout = textLayoutManager, let content = layout.textContentManager, let shown = textOnScreen(around: 0),
              let start = content.location(content.documentRange.location, offsetBy: shown.location) else { return nil }
        let top = contentOffset.y + adjustedContentInset.top - textContainerInset.top
        var place: Place?
        layout.enumerateTextLayoutFragments(from: start, options: []) { fragment in
            guard fragment.layoutFragmentFrame.maxY > top else { return true }
            place = Place(offset: content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location), y: fragment.layoutFragmentFrame.minY - top)
            return false
        }
        return place
    }

    /// Keeps the paragraph at `offset` where the jump just put it. A page not
    /// yet as long as its text stops the jump short, the paragraph still below
    /// the screen: it comes near the top once the page has grown.
    func hold(_ offset: Int) {
        guard let top = paragraphTop(offset) else { return }
        let y = top - contentOffset.y - adjustedContentInset.top
        let page = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
        scroll.lands(.init(place: Place(offset: offset, y: y < page ? y : Tokens.space4), length: textStorage.length))
    }

    /// TextKit lays out the screen it was just taken to after this pass, and
    /// can move its text again: the next pass looks once more.
    func layOutAgainSoon() {
        DispatchQueue.main.async { [weak self] in self?.setNeedsLayout() }
    }

    /// Scrolls so the paragraph at `place` sits where it did. Text far away
    /// is only guessed at until the page is there: each round lays out where
    /// it landed and corrects, and two or three are enough.
    func go(to place: Place) {
        let offset = min(place.offset, textStorage.length)
        fill?.style(around: NSRange(location: offset, length: 0))
        scroll.goes()
        defer { scroll.arrives() }
        // The text just changed asks for the caret's scroll: let go of here.
        layoutIfNeeded()
        for _ in 0..<6 {
            guard let top = paragraphTop(offset) else { return }
            let y = clamped(top - place.y - adjustedContentInset.top)
            if abs(y - contentOffset.y) < 0.5 { return }
            setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: false)
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    /// Where the reader was before the page showed something else or its lines
    /// changed, held while the lines above come back to their heights.
    func goBack(to place: Place) {
        go(to: place)
        scroll.lands(.init(place: place, length: textStorage.length))
    }

    /// Changes lines within themselves (a step in or out) while the page stays
    /// where it is read. Its top line is kept by number: the storage's string
    /// is the live one, no copy of the text before the change.
    func keepingPlace(_ change: () -> Void) {
        let shown = place()
        let line = shown.map { (textStorage.string as NSString).lineIndex(at: $0.offset) }
        scroll.goes()
        defer { scroll.arrives() }
        change()
        if let shown, let line { goBack(to: Place(offset: (textStorage.string as NSString).lineStart(line), y: shown.y)) }
    }

    /// Makes the way to `offset` safe to scroll. A screen or two away, the
    /// text in between is laid out, so it holds still under a smooth scroll.
    /// Further, the page goes straight there, its paragraph `y` from the top:
    /// true then, with nothing left to animate. `straight` goes there from
    /// any distance.
    func goNear(_ offset: Int, y: CGFloat? = nil, straight: Bool = false) -> Bool {
        fill?.style(around: NSRange(location: offset, length: 0))
        layoutIfNeeded()
        guard let shown = textOnScreen(around: 0), let top = paragraphTop(offset) else { return false }
        let visible = bounds.height - adjustedContentInset.top
        let distance = top - contentOffset.y - adjustedContentInset.top
        guard straight || distance < -visible || distance > 2 * visible else {
            let way = NSUnionRange(shown, NSRange(location: min(offset, textStorage.length), length: 0))
            if let layout = textLayoutManager, let content = layout.textContentManager,
               let start = content.location(content.documentRange.location, offsetBy: way.location),
               let end = content.location(start, offsetBy: way.length), let range = NSTextRange(location: start, end: end) {
                layout.ensureLayout(for: range)
            }
            return false
        }
        go(to: Place(offset: offset, y: y ?? visible / 3))
        return true
    }

    func paragraphTop(_ offset: Int) -> CGFloat? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: min(offset, max(0, textStorage.length - 1))) else { return nil }
        var top: CGFloat?
        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            top = fragment.layoutFragmentFrame.minY + textContainerInset.top
            return false
        }
        return top
    }

    func clamped(_ y: CGFloat) -> CGFloat {
        min(max(-adjustedContentInset.top, y), max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height))
    }

    /// Scrolls until `band` of the page is over `top` on screen, or as much of
    /// it as fits with its start in sight; nothing when it already is. A page
    /// that ends too soon for that gets room below, until `giveRaisedRoomBack`.
    func raise(_ band: ClosedRange<CGFloat>, above top: CGFloat) {
        guard window != nil else { return }
        let foot = convert(CGPoint(x: 0, y: top), from: nil).y
        let hidden = min(band.upperBound - foot, band.lowerBound - contentOffset.y - adjustedContentInset.top)
        guard hidden > 0 else { return }
        let y = contentOffset.y + hidden, short = y - clamped(y)
        if short > 0 {
            raisedRoom += short
            contentInset.bottom += short
        }
        setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func giveRaisedRoomBack() {
        guard raisedRoom > 0 else { return }
        let room = raisedRoom
        raisedRoom = 0
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : KoreTokensGen.Motion.glide.duration) { self.contentInset.bottom -= room }
    }

    /// Scrolls so the line at `location` sits near the top of the page. A note
    /// that opens on it (`arriving`) is there from the start: what loads under
    /// the text just then cut a smooth scroll short, the line still below.
    func reveal(_ location: Int, arriving: Bool = false) {
        picked = location
        let there = goNear(location, y: Tokens.space4, straight: arriving)
        // Past the marker: hidden, it stands at the foot of its line.
        let text = textStorage.mutableString
        guard location <= text.length else { return }
        let marker = text.substring(with: text.lineRange(for: NSRange(location: location, length: 0))).prefix { $0 == "#" || $0 == " " }.utf16.count
        guard let start = position(from: beginningOfDocument, offset: location + marker) else { return }
        let top = caretRect(for: start).minY
        setContentOffset(CGPoint(x: contentOffset.x, y: clamped(top - adjustedContentInset.top - Tokens.space4)), animated: !there)
        if there { hold(location) }
        revealed?()
    }
}

/// The keyboard's frame on screen, kept from its notifications.
final class KeyboardFrame {
    private(set) var frame: CGRect?
    private var tokens: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
            self?.frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        })
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            self?.frame = nil
        })
    }
}
