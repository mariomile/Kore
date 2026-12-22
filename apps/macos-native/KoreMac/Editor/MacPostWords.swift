import AppKit

/// Edit text on a saved post (the iPhone's `PostWords`): each run of its
/// words becomes a field on the card, over the room
/// `MacMarkdownStyler.openWords` keeps for it, and Done stands where the day
/// was. Only the words are text; the byline and the photos stay drawn.
/// Nothing is written before it closes: Done, Esc, or a click anywhere else.
/// The whole edit is one step of Undo.
final class MacPostWords: NSObject, NSTextViewDelegate {
    static let doneWidth: CGFloat = 64

    private weak var host: MacNoteTextView?
    private let styler: MacMarkdownStyler
    private let runs: [PostBlock.Words]
    private let fields: [PostWordsField]
    private let done = PostWordsDone(frame: .zero)
    private let onClose: (PostBlock.Edit?) -> Void
    private let typing = UndoManager()
    private var isClosed = false

    /// The pieces laid over the note, which take their own clicks.
    var views: [NSView] { fields + [done] }

    /// Nil when the post has no words. `onClose` gets the edit, or nil when
    /// nothing changed.
    init?(post: PostBlock.Post, in host: MacNoteTextView, styler: MacMarkdownStyler, onClose: @escaping (PostBlock.Edit?) -> Void) {
        let runs = PostBlock.words(of: post, in: host.string as NSString)
        guard !runs.isEmpty else { return nil }
        self.host = host
        self.styler = styler
        self.runs = runs
        self.onClose = onClose
        fields = runs.map { PostWordsField.make($0.text) }
        super.init()
        for field in fields {
            field.delegate = self
            field.onFinish = { [weak self] in self?.close() }
            host.addSubview(field)
        }
        done.onPress = { [weak self] in self?.close() }
        host.addSubview(done)
        styler.openWords = MacMarkdownStyler.OpenWords(post: post.range.location, fields: runs.map { ($0.range, 0) })
        measure()
        restyle(post.range)
        place()
        host.window?.makeFirstResponder(fields[0])
        fields[0].setSelectedRange(NSRange(location: (fields[0].string as NSString).length, length: 0))
        reveal(fields[0])
    }

    /// Closed from the keyboard or with Done: the note takes the keys back,
    /// the post selected.
    private func close() {
        guard let host, let start = styler.openWords?.post else { return finish() }
        finish()
        host.selectPost(at: start)
    }

    /// Closes the fields and hands back what they changed.
    func finish() {
        guard !isClosed else { return }
        isClosed = true
        let texts = fields.map(\.string), start = styler.openWords?.post
        styler.openWords = nil
        views.forEach { $0.removeFromSuperview() }
        // The note may have moved under the fields; words that are no longer
        // the ones opened are left alone.
        guard let host, let start, let post = PostBlock.at(start, in: host.string as NSString) else { return onClose(nil) }
        restyle(post.range)
        let text = host.string as NSString, now = PostBlock.words(of: post, in: text)
        guard now.map(\.text) == runs.map(\.text) else { return onClose(nil) }
        onClose(PostBlock.rewording(now, as: texts, in: text))
    }

    /// Puts the fields and Done where the card stands.
    func place() {
        guard !isClosed, let host, let storage = host.textStorage, let open = styler.openWords else { return }
        guard open.post < storage.length, let block = storage.attribute(.macBlock, at: open.post, effectiveRange: nil) as? MacBlock, block.isEditing,
              let byline = line(at: open.post, in: host) else {
            // The note changed under it: the post is no longer there.
            DispatchQueue.main.async { [weak self] in self?.finish() }
            return
        }
        let left = host.textContainerOrigin.x + block.inset
        let right = host.textContainerOrigin.x + (host.textContainer?.size.width ?? host.bounds.width)
        set(done, NSRect(x: right - MacBlock.padding - Self.doneWidth, y: (byline.midY - PostWordsDone.height / 2).rounded(),
                         width: Self.doneWidth, height: PostWordsDone.height))
        for (field, room) in zip(fields, open.fields) {
            guard let line = line(at: room.range.location, in: host) else { continue }
            let resized = set(field, NSRect(x: left + MacTokens.space2, y: line.minY, width: right - left - 2 * MacTokens.space2, height: room.height))
            // A resized window wraps the words anew.
            if resized, measure() { restyle(room.range) }
        }
    }

    /// True when `view`'s width changed.
    @discardableResult
    private func set(_ view: NSView, _ frame: NSRect) -> Bool {
        guard view.frame != frame else { return false }
        let resized = view.frame.width != frame.width
        view.frame = frame
        return resized
    }

    // MARK: Typing

    func textDidChange(_ notification: Notification) {
        guard !isClosed, let field = notification.object as? PostWordsField, let index = fields.firstIndex(of: field) else { return }
        if measure(), let room = styler.openWords?.fields[index] { restyle(NSRange(location: room.range.location, length: 0)) }
        place()
        reveal(field)
    }

    func textDidEndEditing(_ notification: Notification) {
        // From one field to the next the keyboard only changes hands.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = host?.window, !fields.contains(where: { $0 === window.firstResponder }) else { return }
            finish()
        }
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        close()
        return true
    }

    /// Typing here is undone here; the note hears of one edit, at the end.
    func undoManager(for view: NSTextView) -> UndoManager? { typing }

    // MARK: Layout

    /// Each field's height for its words; true when one changed.
    @discardableResult
    private func measure() -> Bool {
        guard let host, var open = styler.openWords else { return false }
        let column = (host.textContainer?.size.width ?? host.bounds.width) - 2 * MacTokens.space2
        var changed = false
        for (index, field) in fields.enumerated() {
            let height = field.height(width: field.frame.width > 0 ? field.frame.width : column)
            guard abs(height - open.fields[index].height) > 0.5 else { continue }
            open.fields[index].height = height
            changed = true
        }
        styler.openWords = open
        return changed
    }

    private func restyle(_ range: NSRange) {
        guard let host, let storage = host.textStorage else { return }
        styler.restyle(range, in: storage)
        host.placeEmbedsSoon()
        host.layoutColumnSoon()
    }

    /// The first line of the paragraph at `offset`, in the note's coordinates.
    private func line(at offset: Int, in host: MacNoteTextView) -> NSRect? {
        guard let layout = host.textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: offset) else { return nil }
        layout.ensureLayout(for: NSTextRange(location: start))
        guard let fragment = layout.textLayoutFragment(for: start), let line = fragment.textLineFragments.first else { return nil }
        let origin = fragment.layoutFragmentFrame.origin
        return line.typographicBounds.offsetBy(dx: host.textContainerOrigin.x + origin.x, dy: host.textContainerOrigin.y + origin.y)
    }

    /// Keeps the field's caret on the page.
    private func reveal(_ field: PostWordsField) {
        guard let caret = field.caretRect else { return }
        field.scrollToVisible(caret.insetBy(dx: 0, dy: -MacTokens.space2))
    }
}

/// A run of the post's words as text to edit, one surface step off the card.
final class PostWordsField: NSTextView {
    var onFinish: (() -> Void)?

    static func make(_ words: String) -> PostWordsField {
        let field = PostWordsField(usingTextLayoutManager: true)
        field.isRichText = false
        field.allowsUndo = true
        field.isVerticallyResizable = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isAutomaticLinkDetectionEnabled = false
        field.isAutomaticDataDetectionEnabled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.insertionPointColor = MacTokens.ns(.accent)
        field.selectedTextAttributes = [.backgroundColor: MacTokens.ns(.accentSoft)]
        field.textContainerInset = NSSize(width: MacTokens.space2, height: 6)
        field.textContainer?.lineFragmentPadding = 0
        field.textContainer?.widthTracksTextView = true
        let body = MacAppearance.noteFont(MacMarkdownStyler.bodySize)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = max(0, (MacMarkdownStyler.bodySize * MacAppearance.lineSpacing.multiple).rounded() - ceil(body.ascender - body.descender + body.leading))
        let look: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: MacTokens.ns(.text), .paragraphStyle: style]
        field.defaultParagraphStyle = style
        field.typingAttributes = look
        field.textStorage?.setAttributedString(NSAttributedString(string: words, attributes: look))
        field.setAccessibilityLabel("Post text")
        field.setAccessibilityIdentifier("post-words")
        return field
    }

    /// The height its words take at `width`.
    func height(width: CGFloat) -> CGFloat {
        guard let manager = textLayoutManager, let container = textContainer else { return 0 }
        if frame.width != width { setFrameSize(NSSize(width: width, height: frame.height)) }
        container.size = NSSize(width: max(1, width - 2 * textContainerInset.width), height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: manager.documentRange)
        return (manager.usageBoundsForTextContainer.height + 2 * textContainerInset.height).rounded(.up)
    }

    /// The caret, in this field's coordinates.
    var caretRect: NSRect? {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let at = content.location(content.documentRange.location, offsetBy: NSMaxRange(selectedRange())) else { return nil }
        var caret: NSRect?
        manager.enumerateTextSegments(in: NSTextRange(location: at), type: .standard, options: []) { _, frame, _, _ in
            caret = frame
            return false
        }
        return caret?.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    override func draw(_ dirtyRect: NSRect) {
        let ground = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: MacTokens.radiusLg, yRadius: MacTokens.radiusLg)
        MacTokens.ns(.surfaceApp).setFill()
        ground.fill()
        MacTokens.borderNS.setStroke()
        ground.stroke()
        super.draw(dirtyRect)
    }

    /// ⌘Return closes, as Done.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              event.charactersIgnoringModifiers == "\r" else { return super.performKeyEquivalent(with: event) }
        onFinish?()
        return true
    }
}

/// The pill that closes the fields.
final class PostWordsDone: NSView {
    static let height: CGFloat = 34
    var onPress: (() -> Void)?
    private var isPressed = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        MacTokens.ns(.accentFill).withAlphaComponent(isPressed ? 0.8 : 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        let label = NSAttributedString(string: "Done", attributes: [.font: MacTokens.inter(14, .semibold), .foregroundColor: MacTokens.ns(.textOnAccent)])
        let size = label.size()
        label.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }

    override func mouseDown(with event: NSEvent) { isPressed = true }
    override func mouseDragged(with event: NSEvent) { isPressed = holds(event) }
    override func mouseUp(with event: NSEvent) {
        isPressed = false
        if holds(event) { onPress?() }
    }

    private func holds(_ event: NSEvent) -> Bool { bounds.contains(convert(event.locationInWindow, from: nil)) }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Done" }
    override func accessibilityIdentifier() -> String { "post-words-done" }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
}
