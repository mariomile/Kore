import UIKit

/// Edit text on a saved post: each run of its words becomes a field on the
/// card, over the room `MarkdownStyler.openWords` keeps for it, and Done
/// stands where the date was. Only the words are text; the byline and the
/// photos stay drawn. Nothing is written before it closes: Done, Esc, or a
/// tap anywhere else. The whole edit is one step of Undo.
@MainActor
final class PostWords: NSObject, UITextViewDelegate {
    nonisolated static let doneWidth: CGFloat = 64

    private weak var host: NoteTextView?
    private let styler: MarkdownStyler
    private let runs: [PostBlock.Words]
    private let fields: [Field]
    private let done = Done(frame: .zero)
    private let onClose: (PostBlock.Edit?) -> Void
    private var isClosed = false

    /// Nil when the post has no words. `onClose` gets the edit, or nil when
    /// nothing changed.
    init?(post: PostBlock.Post, in host: NoteTextView, styler: MarkdownStyler, onClose: @escaping (PostBlock.Edit?) -> Void) {
        let text = host.textStorage.string as NSString
        let runs = PostBlock.words(of: post, in: text)
        guard !runs.isEmpty else { return nil }
        self.host = host
        self.styler = styler
        self.runs = runs
        self.onClose = onClose
        fields = runs.map { Field($0.text) }
        super.init()
        for field in fields {
            field.delegate = self
            field.onFinish = { [weak self] in self?.finish() }
            host.addSubview(field)
        }
        done.addAction(UIAction { [weak self] _ in self?.finish() }, for: .touchUpInside)
        host.addSubview(done)
        styler.openWords = MarkdownStyler.OpenWords(post: post.range.location, fields: runs.map { ($0.range, 0) })
        measure()
        restyle(NSRange(location: post.range.location, length: post.range.length))
        host.layoutIfNeeded()
        place()
        fields[0].becomeFirstResponder()
        fields[0].selectedRange = NSRange(location: fields[0].textStorage.length, length: 0)
        reveal(fields[0])
    }

    /// Closes the fields and hands back what they changed.
    func finish() {
        guard !isClosed else { return }
        isClosed = true
        let texts = fields.map { $0.text ?? "" }
        let start = styler.openWords?.post
        styler.openWords = nil
        for view in fields as [UIView] + [done] { view.removeFromSuperview() }
        guard let host, let start else { return onClose(nil) }
        let text = host.textStorage.string as NSString
        if let post = PostBlock.at(start, in: text) { restyle(post.range) }
        onClose(PostBlock.rewording(postAt: start, opened: runs, as: texts, in: text))
        // The card stands without its fields at once: a touch reads the logo there.
        host.layoutIfNeeded()
    }

    /// Whether `point`, in the note's coordinates, is on a field or on Done.
    func contains(_ point: CGPoint) -> Bool {
        fields.contains { $0.frame.contains(point) } || done.point(inside: done.convert(point, from: host), with: nil)
    }

    /// Puts the fields and Done where the card stands.
    func place() {
        guard !isClosed, let host, let open = styler.openWords else { return }
        guard PostBlock.at(open.post, in: host.textStorage.string as NSString)?.range.location == open.post, let byline = line(at: open.post, in: host) else {
            // The note changed under it: the post is no longer there.
            DispatchQueue.main.async { [weak self] in self?.finish() }
            return
        }
        let padding = host.textContainer.lineFragmentPadding
        let card = host.textStorage.attribute(.koreCard, at: open.post, effectiveRange: nil) as? CardPart
        let left = host.textContainerInset.left + padding + (card?.inset ?? 0)
        let right = host.textContainerInset.left + host.textContainer.size.width - padding
        done.frame = CGRect(x: right - Tokens.space4 - Self.doneWidth, y: byline.midY - Done.height / 2, width: Self.doneWidth, height: Done.height)
        for (field, room) in zip(fields, open.fields) {
            guard let line = line(at: room.range.location, in: host) else { continue }
            let frame = CGRect(x: left + Tokens.space2, y: line.minY, width: right - left - 2 * Tokens.space2, height: room.height)
            guard field.frame != frame else { continue }
            let resized = field.frame.width != frame.width
            field.frame = frame
            // A turned phone wraps the words anew.
            if resized, measure() { restyle(room.range) }
        }
    }

    // MARK: Typing

    func textViewDidChange(_ textView: UITextView) {
        guard !isClosed, let field = fields.first(where: { $0 === textView }), let index = fields.firstIndex(of: field) else { return }
        if measure(), let room = styler.openWords?.fields[index] { restyle(NSRange(location: room.range.location, length: 0)) }
        host?.layoutIfNeeded()
        place()
        reveal(field)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isClosed, textView.isFirstResponder, let field = textView as? Field else { return }
        reveal(field)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        // From one field to the next the keyboard only changes hands.
        DispatchQueue.main.async { [weak self] in
            guard let self, !fields.contains(where: \.isFirstResponder) else { return }
            finish()
        }
    }

    // MARK: Layout

    /// Each field's height for its words; true when one changed.
    @discardableResult
    private func measure() -> Bool {
        guard let host, var open = styler.openWords else { return false }
        let column = host.textContainer.size.width - 2 * host.textContainer.lineFragmentPadding - 2 * Tokens.space2
        var changed = false
        for (index, field) in fields.enumerated() {
            let width = field.frame.width > 0 ? field.frame.width : column
            let height = field.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
            guard abs(height - open.fields[index].height) > 0.5 else { continue }
            open.fields[index].height = height
            changed = true
        }
        styler.openWords = open
        return changed
    }

    /// Styles every line of `range` anew.
    private func restyle(_ range: NSRange) {
        guard let host else { return }
        let text = host.textStorage.string as NSString
        var offsets = [range.location]
        text.enumerateSubstrings(in: range, options: [.byParagraphs, .substringNotRequired]) { _, line, _, _ in offsets.append(line.location) }
        styler.restyleLines(host.textStorage, at: offsets)
        host.setNeedsLayout()
    }

    /// The first line of the paragraph at `offset`, in the note's coordinates.
    private func line(at offset: Int, in host: NoteTextView) -> CGRect? {
        guard let layout = host.textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: offset),
              let fragment = layout.textLayoutFragment(for: start), let line = fragment.textLineFragments.first else { return nil }
        let origin = fragment.layoutFragmentFrame.origin
        return line.typographicBounds.offsetBy(dx: host.textContainerInset.left + origin.x, dy: host.textContainerInset.top + origin.y)
    }

    /// Keeps the field's caret above the keyboard.
    private func reveal(_ field: Field) {
        guard let host, let caret = field.selectedTextRange?.end else { return }
        host.bring(field.convert(field.caretRect(for: caret), to: host).insetBy(dx: 0, dy: -Tokens.space2), animated: false)
    }
}

/// A run of the post's words as text to edit, one surface step off the card.
private final class Field: UITextView {
    var onFinish: (() -> Void)?
    /// Typing here is undone here; the note hears of one edit, at the end.
    private let typing = UndoManager()
    override var undoManager: UndoManager? { typing }

    init(_ words: String) {
        super.init(frame: .zero, textContainer: nil)
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.15
        style.paragraphSpacing = 2
        let look: [NSAttributedString.Key: Any] = [.font: Tokens.prose(Tokens.bodySize), .foregroundColor: Tokens.text, .paragraphStyle: style]
        attributedText = NSAttributedString(string: words, attributes: look)
        typingAttributes = look
        backgroundColor = Tokens.surfaceApp
        tintColor = Tokens.accent
        layer.cornerRadius = Tokens.radiusLg
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        isScrollEnabled = false
        textContainer.lineFragmentPadding = 0
        textContainerInset = UIEdgeInsets(top: 6, left: Tokens.space2, bottom: 6, right: Tokens.space2)
        autocorrectionType = EditorPrefs.autocorrect ? .default : .no
        spellCheckingType = EditorPrefs.spellCheck ? .default : .no
        smartDashesType = .no
        smartQuotesType = .no
        accessibilityLabel = "Post text"
        accessibilityIdentifier = "post-words"
        edge()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (field: Field, _) in field.edge() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func edge() { layer.borderColor = Tokens.border.resolvedColor(with: traitCollection).cgColor }

    /// Words only: a paste brings no look and no picture.
    override func paste(_ sender: Any?) {
        guard let string = UIPasteboard.general.string else { return }
        insertText(string)
    }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close)),
         UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(close))].map {
            $0.wantsPriorityOverSystemBehavior = true
            return $0
        }
    }

    @objc private func close() { onFinish?() }
}

private final class Done: UIButton {
    static let height: CGFloat = 34

    override init(frame: CGRect) {
        super.init(frame: frame)
        setTitle("Done", for: .normal)
        setTitleColor(Tokens.textOnAccent, for: .normal)
        titleLabel?.font = Tokens.inter(14, .semibold)
        backgroundColor = Tokens.accentFill
        layer.cornerRadius = Self.height / 2
        accessibilityIdentifier = "post-words-done"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.8 : 1 } }

    /// 44 pt tall to the finger.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -Tokens.space1, dy: (Self.height - 44) / 2).contains(point)
    }
}
