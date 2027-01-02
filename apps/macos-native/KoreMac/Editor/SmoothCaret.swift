import AppKit

/// Settings > Writing > Smooth caret animation (Tauri's `caretGlide`, the
/// iPhone's SmoothCaretView): the caret glides to where it goes next instead
/// of jumping. AppKit's own caret (an NSTextInsertionIndicator) still moves
/// and blinks as usual, drawn clear, and this bar follows its frame. On an
/// empty line it stands where the first letter will: TextKit puts a note's
/// empty last line up to a line away from there after an edit. With the
/// setting off AppKit's caret shows, and this bar only takes its place there.
@MainActor
final class MacSmoothCaret: NSView {
    nonisolated static let key = "kore.mac.smoothCaret"
    static let width: CGFloat = 2

    /// Settings > Writing > Smooth caret animation.
    var glides = true
    /// Where it stands or is gliding to. Not `frame`: until the glide's first
    /// frame that is still the place it left, and a caret that came straight
    /// back there was taken as standing, and landed on the line it had left.
    private var target: NSRect?
    /// The line it was last placed on: the caret in the text, and that line's top
    /// in the view.
    fileprivate var line: (caret: Int, top: CGFloat)?
    /// The caret's place in the text while its line is off the screen: the bar
    /// stays away until the line is back, or the caret goes elsewhere.
    fileprivate var unseen: Int?
    /// The caret's line moved, and AppKit's caret has not been told yet.
    fileprivate var isSystemBehind = false
    /// Called when it may stand in the wrong place: its window came to the
    /// front or went behind, or AppKit moved its own caret (a line wrapped
    /// again, a picture loaded, the header grew).
    var onStale: (() -> Void)?
    /// AppKit's caret, found once and followed by its frame.
    weak var system: NSTextInsertionIndicator? {
        didSet {
            guard system !== oldValue else { return }
            if let systemWatch { NotificationCenter.default.removeObserver(systemWatch) }
            systemWatch = system.map { caret in
                caret.postsFrameChangedNotifications = true
                return watch(NSView.frameDidChangeNotification, of: caret)
            }
        }
    }
    private var systemWatch: NSObjectProtocol?
    private var watches: [NSObjectProtocol] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.zPosition = 1
        isHidden = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for watch in watches { NotificationCenter.default.removeObserver(watch) }
        watches = window.map { window in
            [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { watch($0, of: window) }
        } ?? []
        if window == nil { system = nil }
    }

    private func watch(_ name: Notification.Name, of object: AnyObject) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onStale?() }
        }
    }

    /// The accent of the theme on screen, read again when it changes.
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = MacTokens.ns(.accent).cgColor }

    /// Goes with its line, which moved by `height` under it, in the same frame:
    /// a glide would leave it between two rows while the page scrolls.
    func follow(by height: CGFloat) {
        guard let target, !isHidden else { return }
        move(to: target.offsetBy(dx: 0, dy: height), gliding: false)
    }

    /// Moves the bar to `rect`, gliding unless that is off, it is the first
    /// placement or Reduce Motion is on, then blinks as the system caret does.
    func move(to rect: NSRect, gliding: Bool = true) {
        guard rect != target || isHidden else { return }
        let first = target == nil || isHidden, isGliding = target != nil && target != frame
        target = rect
        isHidden = false
        needsDisplay = true
        layer?.cornerRadius = rect.width / 2
        layer?.removeAnimation(forKey: "blink")
        layer?.opacity = 1
        if first || !gliding || !glides || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // A glide on its way would go on to where it was sent.
            if isGliding {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    animator().frame = rect
                }
            }
            frame = rect
            blink()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.11
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = true
            animator().frame = rect
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.blink() }
        }
    }

    func hide() {
        layer?.removeAllAnimations()
        isHidden = true
    }

    /// Solid while it moves, then the system's rhythm: on half a second, off half.
    private func blink() {
        guard !isHidden, let layer else { return }
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1, 1, 0, 0]
        blink.keyTimes = [0, 0.5, 0.5, 1]
        blink.duration = 1.06
        blink.beginTime = CACurrentMediaTime() + 0.5
        blink.repeatCount = .infinity
        layer.add(blink, forKey: "blink")
    }
}

extension MacNoteTextView {
    /// The caret for this editor, gliding or not (read from Settings).
    func useSmoothCaret(_ glides: Bool) {
        if smoothCaret == nil {
            let caret = MacSmoothCaret()
            caret.onStale = { [weak self] in self?.followCaretSoon() }
            addSubview(caret)
            smoothCaret = caret
        } else if smoothCaret?.glides == glides {
            return
        }
        smoothCaret?.glides = glides
        showSystemCaret(!glides)
        followCaretSoon()
    }

    /// After AppKit has placed its own caret for the new selection.
    func followCaretSoon() {
        guard smoothCaret != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.followCaret() }
    }

    /// The lines on screen were just laid out. TextKit guesses how tall the lines
    /// it has not laid out are, and corrects it as they come near the window: the
    /// caret's line moves with no key and no click, and AppKit's caret stays.
    func followMovedLine() {
        guard let caret = smoothCaret, selectedRange().length == 0, let shown = embedRange else { return }
        let place = selectedRange().location
        guard shown.location <= place, place <= NSMaxRange(shown) else {
            // Not asked where it is: TextKit would lay out the way there, and
            // move the lines on screen.
            (caret.line, caret.unseen) = (nil, place)
            showSystemCaret(false)
            return caret.hide()
        }
        guard let now = caretLine() else {
            // A note deleted whole has no line, and its caret is at its start.
            if caret.unseen != nil { caret.unseen = nil; followCaretSoon() }
            return
        }
        let was = caret.line, wasUnseen = caret.unseen != nil
        if !wasUnseen, let was, abs(now.top - was.top) <= 0.5 { return }
        if let was, was.caret == now.caret { caret.follow(by: now.top - was.top) }
        (caret.line, caret.unseen, caret.isSystemBehind) = (now, nil, true)
        followCaretSoon()
    }

    /// The caret, and the top of its line in this view. Asked only of a line on
    /// screen.
    private func caretLine() -> (caret: Int, top: CGFloat)? {
        // The text's end is in no line: the last letter's holds it.
        let caret = selectedRange(), letter = min(caret.location, (string as NSString).length - 1)
        guard caret.length == 0, letter >= 0, let shown = embedRange, NSLocationInRange(letter, shown), let layout = textLayoutManager,
              let at = layout.location(layout.documentRange.location, offsetBy: letter),
              let fragment = layout.textLayoutFragment(for: at) else { return nil }
        return (caret.location, textContainerOrigin.y + fragment.layoutFragmentFrame.minY)
    }

    private func showSystemCaret(_ shows: Bool) {
        let ink = shows ? MacTokens.ns(.accent) : .clear
        if insertionPointColor != ink { insertionPointColor = ink }
        systemCaret()?.color = ink
    }

    /// Puts the bar on AppKit's caret, or hides it for a range, no focus or
    /// a window in the background. Not gliding, it hides wherever AppKit's
    /// stands in the right place.
    private func followCaret() {
        guard let caret = smoothCaret else { return }
        guard let window, window.isKeyWindow, window.firstResponder === self, selectedRange().length == 0,
              caret.unseen != selectedRange().location, !isHiddenOrHasHiddenAncestor else {
            caret.hide()
            return
        }
        if caret.isSystemBehind {
            caret.isSystemBehind = false
            updateInsertionPointStateAndRestartTimer(true)
            return followCaretSoon()
        }
        (caret.line, caret.unseen) = (caretLine(), nil)
        let system = systemCaretRect(), placed = caretRect()
        let isRight = placed.map { at in system.map { abs(at.maxY - $0.maxY) < 0.5 && abs(at.minX - $0.minX) < 0.5 } ?? false } ?? true
        showSystemCaret(!caret.glides && isRight)
        guard caret.glides || !isRight else { return caret.hide() }
        guard let rect = placed, rect.height > 0, rect.minX.isFinite, rect.minY.isFinite else {
            caret.hide()
            return
        }
        // Its middle where two letters meet, as UIKit's caret: all to the right
        // of that place, it stood on the next letter.
        caret.move(to: NSRect(x: rect.minX - MacSmoothCaret.width / 2, y: rect.minY, width: MacSmoothCaret.width, height: rect.height))
    }

    /// AppKit's own caret, looked for only when the known one has gone.
    private func systemCaret() -> NSTextInsertionIndicator? {
        if let known = smoothCaret?.system, known.isDescendant(of: self) { return known }
        func find(_ view: NSView) -> NSTextInsertionIndicator? {
            for sub in view.subviews {
                if let indicator = sub as? NSTextInsertionIndicator { return indicator }
                if sub is MacSmoothCaret { continue }
                if let found = find(sub) { return found }
            }
            return nil
        }
        let found = find(self)
        smoothCaret?.system = found
        return found
    }

    /// Where the caret stands: where AppKit puts its own, but on an empty line
    /// where the first letter will be, and always in the column. AppKit takes
    /// its caret away and puts it back around a key, at times a turn late, and
    /// may then have no input rect either: a note's empty last line needs none.
    /// Among the words of a table's cell it stands on them, where AppKit knows
    /// only the row's folded line (`caretInCells`).
    func caretRect() -> NSRect? { caretInCells() ?? systemCaretRect().map(place) ?? emptyLastLineStart() }

    private func place(_ rect: NSRect) -> NSRect { inColumn(besideItsLetter(afterItsMark(onEmptyLine(rect)))) }

    /// `rect` beside its letter in the second or a later row of a line from
    /// right to left: TextKit measures the caret there from where the first
    /// row starts, up to a column away (macOS 26.3).
    private func besideItsLetter(_ rect: NSRect) -> NSRect {
        let text = string as NSString, caret = selectedRange().location
        let line = text.paragraphRange(for: NSRange(location: caret, length: 0))
        guard line.length > 0, (textStorage?.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.baseWritingDirection == .rightToLeft,
              let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: line.location),
              let fragment = manager.textLayoutFragment(for: start) else { return rect }
        let frame = fragment.layoutFragmentFrame, index = caret - line.location, y = rect.midY - textContainerOrigin.y - frame.minY
        let row = fragment.textLineFragments.dropFirst().first { row in
            (row.characterRange.location...NSMaxRange(row.characterRange)).contains(index) && (row.typographicBounds.minY...row.typographicBounds.maxY).contains(y)
        }
        guard let row else { return rect }
        let x = textContainerOrigin.x + frame.minX + row.typographicBounds.minX + row.locationForCharacter(at: index).x
        return rect.offsetBy(dx: x - rect.minX, dy: 0)
    }

    /// `rect` where the first letter will stand, on a line with a mark out of
    /// sight and no words yet: TextKit counts some of the room the mark gave
    /// back (`HiddenMarker`), and the first letter would move the caret.
    private func afterItsMark(_ rect: NSRect) -> NSRect {
        let text = string as NSString, caret = selectedRange().location
        guard let textStorage, let textContainer, caret > 0, caret == text.length || text.character(at: caret) == 10,
              let kern = textStorage.attribute(.kern, at: caret - 1, effectiveRange: nil) as? CGFloat, kern < -1,
              let style = textStorage.attribute(.paragraphStyle, at: caret - 1, effectiveRange: nil) as? NSParagraphStyle,
              style.baseWritingDirection != .rightToLeft else { return rect }
        return rect.offsetBy(dx: textContainerOrigin.x + textContainer.lineFragmentPadding + style.firstLineHeadIndent - rect.minX, dy: 0)
    }

    /// `rect` in the text's column. The spaces that end a full line hang out
    /// of it, and AppKit's caret with them. In a line from right to left its
    /// caret before a hidden marker stands off the words by the marker's width.
    private func inColumn(_ rect: NSRect) -> NSRect {
        let left = textContainerOrigin.x, caret = selectedRange().location
        var right = left + (textContainer?.size.width ?? bounds.width)
        if let textStorage, caret < textStorage.length,
           let style = textStorage.attribute(.paragraphStyle, at: caret, effectiveRange: nil) as? NSParagraphStyle, style.baseWritingDirection == .rightToLeft,
           let kern = textStorage.attribute(.kern, at: caret, effectiveRange: nil) as? CGFloat, kern < -1 {
            right -= style.firstLineHeadIndent
        }
        return rect.offsetBy(dx: min(max(rect.minX, left), right) - rect.minX, dy: 0)
    }

    /// Where AppKit puts its caret: its indicator's frame, else the text
    /// input rect of the empty selection.
    private func systemCaretRect() -> NSRect? {
        if let indicator = systemCaret(), indicator.frame.height > 0 { return convert(indicator.frame, from: indicator.superview) }
        guard let window else { return nil }
        let screen = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        guard screen.height > 0 else { return nil }
        return convert(window.convertFromScreen(screen), from: nil)
    }

    /// `rect` as the caret's on an empty line: as tall as words, on the bottom
    /// of the line, where TextKit stands them. Unchanged on any other line.
    private func onEmptyLine(_ rect: NSRect) -> NSRect {
        let text = string as NSString, caret = selectedRange().location
        let isNewline = { (at: Int) in text.character(at: at) == 10 }
        guard let styler, text.length > 0, caret == 0 || isNewline(caret - 1), caret == text.length || isNewline(caret) else { return rect }
        let bottom = (caret == text.length ? emptyLastLineBottom(styler.lineHeight) : nil) ?? rect.maxY
        return NSRect(x: rect.minX, y: bottom - styler.wordHeight, width: rect.width, height: styler.wordHeight)
    }

    /// Where the first letter of the note's empty last line will stand, when
    /// the caret is there.
    private func emptyLastLineStart() -> NSRect? {
        guard let styler, let textContainer, selectedRange() == NSRange(location: (string as NSString).length, length: 0),
              let bottom = emptyLastLineBottom(styler.lineHeight) else { return nil }
        return NSRect(x: textContainerOrigin.x + textContainer.lineFragmentPadding, y: bottom - styler.wordHeight, width: 1, height: styler.wordHeight)
    }

    /// The bottom of the note's empty last line, in this view.
    private func emptyLastLineBottom(_ lineHeight: CGFloat) -> CGFloat? {
        guard let manager = textLayoutManager else { return nil }
        // The lines above it in sight first: right after a callout's marks went
        // out of sight TextKit only guesses their height, and AppKit's caret,
        // already in place, calls for no second look.
        let end = manager.documentRange.endLocation
        if let seen = manager.textViewportLayoutController.viewportRange, seen.endLocation.compare(end) == .orderedSame,
           let last = NSTextRange(location: seen.location, end: end) {
            manager.ensureLayout(for: last)
        }
        var bottom: CGFloat?
        manager.enumerateTextLayoutFragments(from: manager.documentRange.endLocation, options: [.reverse, .ensuresLayout]) { [origin = textContainerOrigin.y] fragment in
            bottom = fragment.emptyLastLine(height: lineHeight).map { origin + fragment.layoutFragmentFrame.minY + $0.maxY }
            return false
        }
        return bottom
    }
}
