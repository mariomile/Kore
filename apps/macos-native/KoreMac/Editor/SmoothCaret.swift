import AppKit

/// Settings > Writing > Smooth caret animation (Tauri's `caretGlide`, the
/// iPhone's SmoothCaretView): the caret glides to where it goes next instead
/// of jumping. AppKit's own caret (an NSTextInsertionIndicator) still moves
/// and blinks as usual, drawn clear: this bar follows its frame, so it stands
/// exactly where macOS would have drawn the caret.
@MainActor
final class MacSmoothCaret: NSView {
    nonisolated static let key = "kore.mac.smoothCaret"
    /// On unless turned off, as Tauri's `editorSmoothCaretAnimation`.
    nonisolated static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    private var placed = false
    /// Called when its window comes to the front or goes behind.
    var onKeyChange: (() -> Void)?
    private var watches: [NSObjectProtocol] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        isHidden = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watches.forEach(NotificationCenter.default.removeObserver)
        watches = []
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            watches.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onKeyChange?() }
            })
        }
    }

    /// Moves the bar to `rect`, gliding unless it is the first placement or
    /// Reduce Motion is on, then blinks as the system caret does.
    func move(to rect: NSRect) {
        guard rect != frame || isHidden else { return }
        let first = !placed || isHidden
        placed = true
        isHidden = false
        layer?.backgroundColor = MacTokens.ns(.accent).cgColor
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
            caret.onKeyChange = { [weak self] in self?.followCaretSoon() }
            addSubview(caret)
            smoothCaret = caret
            insertionPointColor = .clear
        } else {
            smoothCaret?.removeFromSuperview()
            smoothCaret = nil
            insertionPointColor = MacTokens.ns(.accent)
            systemCaret()?.color = MacTokens.ns(.accent)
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
        if caret.superview !== self || subviews.last !== caret { addSubview(caret, positioned: .above, relativeTo: nil) }
        caret.move(to: NSRect(x: rect.minX, y: rect.minY, width: max(rect.width, 2), height: rect.height))
    }

    /// AppKit's own caret, kept in place and drawn clear.
    private func systemCaret() -> NSTextInsertionIndicator? {
        func find(_ view: NSView) -> NSTextInsertionIndicator? {
            for sub in view.subviews {
                if let indicator = sub as? NSTextInsertionIndicator { return indicator }
                if sub is MacSmoothCaret { continue }
                if let found = find(sub) { return found }
            }
            return nil
        }
        return find(self)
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
