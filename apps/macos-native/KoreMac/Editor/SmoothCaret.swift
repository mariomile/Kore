import AppKit

/// Settings > Writing > Smooth caret animation (Tauri's `caretGlide`, the
/// iPhone's SmoothCaretView): the caret glides to where it goes next instead
/// of jumping. AppKit's own caret (an NSTextInsertionIndicator) still moves
/// and blinks as usual, drawn clear: this bar follows its frame, so it stands
/// exactly where macOS would have drawn the caret.
@MainActor
final class MacSmoothCaret: NSView {
    nonisolated static let key = "kore.mac.smoothCaret"

    private var placed = false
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

    /// Moves the bar to `rect`, gliding unless it is the first placement or
    /// Reduce Motion is on, then blinks as the system caret does.
    func move(to rect: NSRect) {
        guard rect != frame || isHidden else { return }
        let first = !placed || isHidden
        placed = true
        isHidden = false
        needsDisplay = true
        layer?.cornerRadius = rect.width / 2
        layer?.removeAnimation(forKey: "blink")
        layer?.opacity = 1
        if first || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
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
    /// Turns the gliding caret on or off for this editor (read from Settings).
    func useSmoothCaret(_ on: Bool) {
        guard on != (smoothCaret != nil) else { return }
        if on {
            let caret = MacSmoothCaret()
            caret.onStale = { [weak self] in self?.followCaretSoon() }
            addSubview(caret)
            smoothCaret = caret
            insertionPointColor = .clear
        } else {
            systemCaret()?.color = MacTokens.ns(.accent)
            smoothCaret?.removeFromSuperview()
            smoothCaret = nil
            insertionPointColor = MacTokens.ns(.accent)
        }
        followCaretSoon()
    }

    /// After AppKit has placed its own caret for the new selection.
    func followCaretSoon() {
        guard smoothCaret != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.followCaret() }
    }

    /// Puts the bar on AppKit's caret, or hides it for a range, no focus or
    /// a window in the background.
    private func followCaret() {
        guard let caret = smoothCaret else { return }
        guard let window, window.isKeyWindow, window.firstResponder === self, selectedRange().length == 0,
              !isHiddenOrHasHiddenAncestor else {
            caret.hide()
            return
        }
        guard let rect = caretRect(), rect.height > 0, rect.minX.isFinite, rect.minY.isFinite else {
            caret.hide()
            return
        }
        caret.move(to: NSRect(x: rect.minX, y: rect.minY, width: max(rect.width, 2), height: rect.height))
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

    /// Where AppKit puts its caret: its indicator's frame, else the text
    /// input rect of the empty selection.
    private func caretRect() -> NSRect? {
        if let indicator = systemCaret(), indicator.frame.height > 0 {
            indicator.color = .clear
            return convert(indicator.frame, from: indicator.superview)
        }
        guard let window else { return nil }
        let screen = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        guard screen.height > 0 else { return nil }
        return convert(window.convertFromScreen(screen), from: nil)
    }
}
