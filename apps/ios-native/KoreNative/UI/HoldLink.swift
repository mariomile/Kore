import UIKit

/// Link a held word (signature interaction 2, bench/spec/signature-2026-12-09/
/// sig-2.png): the block's hold menu (`BlockHoldMenu`) offers the word under
/// the finger, and its row opens a lens here: the word lights up, the page
/// dims, and the lens lists the notes it could mean with their type and
/// folder. Tap one and the words become a link, no brackets typed. A finger
/// sliding along the line first takes in more words, as the text loupe does;
/// a tap off the lens closes it.
@MainActor
final class HoldLink: NSObject {
    struct Candidate {
        let note: NoteSummary
        let type: NoteType?
    }

    /// The notes a query could mean, best first.
    var candidates: (String) -> [Candidate] = { _ in [] }
    /// A word the lens may take: false on a link, a tag, code or frontmatter.
    var allows: (NSRange) -> Bool = { _ in true }
    /// Writes the link: a picked note, or nil for a new note named by the words.
    var commit: (NSRange, String, NoteSummary?) -> Void = { _, _, _ in }

    private weak var view: UITextView?
    /// The word the lens opened on, and the words taken in since.
    private var anchor = NSRange(location: NSNotFound, length: 0)
    private var range = NSRange(location: NSNotFound, length: 0)
    /// Everything over the page: the dim, with a hole over the words, the
    /// tone that lights them, and the lens.
    private var overlay: UIView?
    private let dimMask = CAShapeLayer()
    private let glowMask = CAShapeLayer()
    private var lens: Lens?

    init(view: UITextView) {
        self.view = view
        super.init()
    }

    /// The word under `point` for the hold menu's Link row, nil when there is
    /// none to link. Only while reading: the keyboard leaves the lens no room.
    func word(at point: CGPoint) -> BlockHoldMenu.Word? {
        guard let view, !view.isFirstResponder, let found = range(at: point, in: view) else { return nil }
        let text = (view.textStorage.string as NSString).substring(with: found)
        return BlockHoldMenu.Word(text: text) { [weak self] in self?.open(on: found, reading: text) }
    }

    // MARK: Words

    /// The whole word under the point: letters or digits, drawn where the
    /// finger is (not the nearest word past a line's end).
    private func range(at point: CGPoint, in view: UITextView) -> NSRange? {
        guard let position = view.closestPosition(to: point),
              let textRange = view.tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.forward))
                ?? view.tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.backward)) else { return nil }
        let start = view.offset(from: view.beginningOfDocument, to: textRange.start)
        let length = view.offset(from: textRange.start, to: textRange.end)
        guard length > 0 else { return nil }
        let found = NSRange(location: start, length: length)
        let rects = view.selectionRects(for: textRange).map(\.rect).filter { !$0.isEmpty }
        guard rects.contains(where: { $0.insetBy(dx: -4, dy: -4).contains(point) }) else { return nil }
        let text = view.textStorage.string as NSString
        guard text.substring(with: found).rangeOfCharacter(from: .letters.union(.decimalDigits)) != nil, allows(found) else { return nil }
        return found
    }

    /// Takes in the words between the first one and the finger, on its line.
    @objc private func slid(_ g: UIPanGestureRecognizer) {
        guard let view, let lens, let reach = range(at: g.location(in: view), in: view) else { return }
        let text = view.textStorage.string as NSString
        let start = min(anchor.location, reach.location)
        let end = max(NSMaxRange(anchor), NSMaxRange(reach))
        let next = NSRange(location: start, length: end - start)
        guard next != range, !text.substring(with: next).contains("\n"), allows(next) else { return }
        range = next
        Haptics.selection()
        highlight(in: view)
        let query = text.substring(with: range)
        lens.show(query: query, candidates: candidates(query))
    }

    // MARK: Lens

    /// Opens on the word at `found`, while it still reads `query`.
    private func open(on found: NSRange, reading query: String) {
        guard lens == nil, let view, let window = view.window else { return }
        let text = view.textStorage.string as NSString
        guard NSMaxRange(found) <= text.length, text.substring(with: found) == query else { return }
        // The selection the menu ended may have moved the lines.
        view.layoutIfNeeded()
        anchor = found
        range = found
        let reduce = UIAccessibility.isReduceMotionEnabled

        // The page dims, the words stay lit.
        let overlay = UIView(frame: window.bounds)
        overlay.accessibilityViewIsModal = true
        let dim = UIView(frame: overlay.bounds)
        dim.backgroundColor = UIColor { Tokens.scrim.withAlphaComponent($0.userInterfaceStyle == .dark ? 0.55 : 0.4) }
        dim.layer.mask = dimMask
        dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tappedAway)))
        dim.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(slid)))
        dim.isAccessibilityElement = true
        dim.accessibilityLabel = "Close link menu"
        dim.accessibilityTraits = .button
        let glow = UIView(frame: overlay.bounds)
        // A thin wash of the accent, as a selection reads: the words keep their ink.
        glow.backgroundColor = Tokens.accent
        glow.alpha = 0.14
        glow.layer.mask = glowMask
        glow.isUserInteractionEnabled = false
        overlay.addSubview(dim)
        overlay.addSubview(glow)
        window.addSubview(overlay)
        self.overlay = overlay
        let words = highlight(in: view)

        let lens = Lens(width: min(window.bounds.width - 2 * Tokens.space4, 420))
        lens.onPick = { [weak self, weak view] row in
            guard let self, let view else { return }
            self.pick(row, in: view)
        }
        lens.show(query: query, candidates: candidates(query))
        overlay.addSubview(lens)
        self.lens = lens
        place(lens, by: words, in: window)
        UIAccessibility.post(notification: .screenChanged, argument: lens)

        overlay.alpha = 0
        lens.transform = reduce ? .identity : CGAffineTransform(scaleX: 0.96, y: 0.96)
        UIView.animate(springDuration: reduce ? 0.15 : 0.32, bounce: 0.15) {
            overlay.alpha = 1
            lens.transform = .identity
        }
    }

    /// Under the words, or over them when the page has no room below.
    private func place(_ lens: Lens, by words: CGRect, in window: UIWindow) {
        let height = lens.bounds.height
        let below = words.maxY + Tokens.space6
        let room = window.bounds.height - window.safeAreaInsets.bottom - Tokens.space4
        let y = below + height <= room ? below : max(window.safeAreaInsets.top + Tokens.space2, words.minY - Tokens.space6 - height)
        lens.frame.origin = CGPoint(x: (window.bounds.width - lens.bounds.width) / 2, y: y)
    }

    /// Lights the taken words, one rounded piece per line: the dim leaves
    /// them out and the glow covers only them. Returns where they are in the window.
    @discardableResult
    private func highlight(in view: UITextView) -> CGRect {
        guard let window = view.window,
              let start = view.position(from: view.beginningOfDocument, offset: range.location),
              let end = view.position(from: start, offset: range.length),
              let textRange = view.textRange(from: start, to: end) else { return .zero }
        var lines: [CGRect] = []
        for rect in view.selectionRects(for: textRange).map(\.rect) where !rect.isEmpty && rect.width > 1 {
            if let i = lines.firstIndex(where: { abs($0.midY - rect.midY) < rect.height / 2 }) { lines[i] = lines[i].union(rect) } else { lines.append(rect) }
        }
        let words = CGMutablePath()
        for line in lines {
            let frame = view.convert(line.insetBy(dx: -Tokens.space1, dy: -2), to: window)
            let radius = min(Tokens.radiusLg, frame.height / 3)
            words.addPath(UIBezierPath(roundedRect: frame, cornerRadius: radius).cgPath)
        }
        glowMask.path = words
        dimMask.path = CGPath(rect: window.bounds, transform: nil).subtracting(words)
        return words.isEmpty ? .zero : words.boundingBoxOfPath
    }

    private func pick(_ row: Int, in view: UITextView) {
        guard let lens else { return close() }
        let text = view.textStorage.string as NSString
        let words = NSMaxRange(range) <= text.length ? text.substring(with: range) : ""
        let note = lens.note(at: row)
        let target = range
        Haptics.notify(.success)
        close()
        guard !words.isEmpty else { return }
        commit(target, words, note)
    }

    @objc private func tappedAway() { close() }

    private func close() {
        let leaving = overlay
        overlay = nil
        lens = nil
        leaving?.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
            leaving?.alpha = 0
        } completion: { _ in
            leaving?.removeFromSuperview()
        }
    }
}

/// The lens: "Link “words” to", up to three notes with their type and folder,
/// and a new note named by the words. The row being pressed is lit.
private final class Lens: UIView {
    var onPick: ((Int) -> Void)?
    private var notes: [NoteSummary?] = []
    private var rows: [UIControl] = []
    private let title = UILabel()
    private let face = UIView()
    private static let rowHeight: CGFloat = 56

    private final class Row: UIControl {
        override var isHighlighted: Bool {
            didSet { backgroundColor = isHighlighted ? Tokens.surfaceActive : .clear }
        }
    }

    init(width: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: 0))
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 24
        layer.shadowOffset = CGSize(width: 0, height: 10)
        face.backgroundColor = Tokens.surface
        // One step up the surface ramp in dark (a tint over the solid
        // surface), so the lens lifts off the dimmed page.
        let raise = UIView()
        raise.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? Tokens.surfaceHover.resolvedColor(with: $0) : .clear }
        raise.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        raise.isUserInteractionEnabled = false
        face.addSubview(raise)
        face.layer.cornerRadius = Tokens.radius2xl
        face.layer.cornerCurve = .continuous
        face.clipsToBounds = true
        addSubview(face)
        title.font = Tokens.inter(13, .medium)
        title.textColor = Tokens.textMuted
        face.addSubview(title)
        accessibilityIdentifier = "hold-link-lens"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func note(at row: Int) -> NoteSummary? { notes.indices.contains(row) ? notes[row] : nil }

    func show(query: String, candidates: [HoldLink.Candidate]) {
        rows.forEach { $0.removeFromSuperview() }
        let words = query.trimmingCharacters(in: .whitespaces)
        title.text = "Link \u{201C}\(words)\u{201D} to"
        let picked = Array(candidates.prefix(3))
        func key(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }
        let exact = picked.contains { key($0.note.title) == key(words) }
        notes = picked.map(\.note) + (exact ? [] : [nil])
        let pad = Tokens.space2
        title.frame = CGRect(x: Tokens.space5, y: Tokens.space3, width: bounds.width - 2 * Tokens.space5, height: 20)
        var y = title.frame.maxY + Tokens.space2
        rows = notes.enumerated().map { index, note in
            let type = picked.indices.contains(index) ? picked[index].type : nil
            let row = Self.row(note: note, type: type, words: words, width: bounds.width - 2 * pad)
            row.frame.origin = CGPoint(x: pad, y: y)
            row.tag = index
            row.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
            y += Self.rowHeight
            face.addSubview(row)
            return row
        }
        bounds.size.height = y + pad
        face.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: Tokens.radius2xl).cgPath
    }

    @objc private func tapped(_ sender: UIControl) { onPick?(sender.tag) }

    private static func row(note: NoteSummary?, type: NoteType?, words: String, width: CGFloat) -> UIControl {
        let row = Row(frame: CGRect(x: 0, y: 0, width: width, height: rowHeight))
        row.layer.cornerRadius = Tokens.radiusXl
        row.layer.cornerCurve = .continuous
        let tile = UIView(frame: CGRect(x: Tokens.space2, y: (rowHeight - 36) / 2, width: 36, height: 36))
        tile.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? Tokens.surfaceActive.resolvedColor(with: $0) : Tokens.surfaceHover.resolvedColor(with: $0) }
        tile.layer.cornerRadius = Tokens.radiusLg
        tile.layer.cornerCurve = .continuous
        tile.isUserInteractionEnabled = false
        let icon = UIImageView(frame: tile.bounds.insetBy(dx: 9, dy: 9))
        icon.contentMode = .scaleAspectFit
        icon.tintColor = note == nil ? Tokens.accent : Tokens.textMuted
        icon.image = note == nil ? UIImage.kore("NotePlus", size: 18) : (NotePickerRows.image(for: type, size: 18) ?? UIImage.kore("Note", size: 18))
        tile.addSubview(icon)
        row.addSubview(tile)

        let x = tile.frame.maxX + Tokens.space3
        let name = UILabel()
        name.font = Tokens.inter(16, .medium)
        name.textColor = note == nil ? Tokens.accent : Tokens.text
        name.text = note.map(\.title) ?? "New note \u{201C}\(words)\u{201D}"
        name.lineBreakMode = .byTruncatingTail
        let detail = UILabel()
        detail.font = Tokens.inter(13)
        detail.textColor = Tokens.textMuted
        detail.lineBreakMode = .byTruncatingTail
        detail.text = note.flatMap { NotePlace.detail(path: $0.path, typeName: type?.name) }
        let both = detail.text != nil
        name.frame = CGRect(x: x, y: both ? 9 : (rowHeight - 22) / 2, width: width - x - Tokens.space3, height: 22)
        detail.frame = CGRect(x: x, y: name.frame.maxY + 1, width: name.frame.width, height: 18)
        row.addSubview(name)
        if both { row.addSubview(detail) }
        row.isAccessibilityElement = true
        row.accessibilityTraits = .button
        row.accessibilityLabel = note.map { "Link to \($0.title)" } ?? "New note \(words)"
        return row
    }
}
