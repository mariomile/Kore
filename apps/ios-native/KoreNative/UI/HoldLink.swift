import UIKit

/// Hold to link (signature interaction 2, bench/spec/signature-2026-12-09/
/// sig-2.png): while reading, hold a word and it lights up, the page dims,
/// and a lens lists the notes it could mean with their type and folder.
/// Slide onto one and let go: the words become a link, no brackets typed.
/// Sliding along the line first takes in more words, as the text loupe does.
/// Let go anywhere else and the lens stays open to tap; a tap off it closes it.
///
/// The block still moves: a hold in the left margin or past a line's end
/// lifts it at once (`BlockDrag`), and a hold on a word that then heads
/// away from the lens (up, to the week strip or an earlier line) closes the
/// lens and carries the block instead.
final class HoldLink: NSObject, UIGestureRecognizerDelegate {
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

    /// Takes over when the finger heads away from the lens.
    weak var carry: BlockDrag?

    private weak var view: UITextView?
    /// Where the hold started, and the lens sits below the words.
    private var start: CGPoint = .zero
    private var below = true
    /// The hold became a block carry.
    private var carrying = false
    private let press = UILongPressGestureRecognizer()
    /// The word the hold started on, and the words taken in since.
    private var anchor = NSRange(location: NSNotFound, length: 0)
    private var range = NSRange(location: NSNotFound, length: 0)
    private var dim: UIView?
    private var glow: [UIView] = []
    private var lens: Lens?
    /// The lens stayed open after the finger lifted: rows are tapped.
    private var resting = false
    /// A finger is holding a word: pull to search stays out of it, as for a
    /// held block (sliding down onto the lens is no pull).
    private(set) static var holding = false

    init(view: UITextView) {
        self.view = view
        super.init()
        press.minimumPressDuration = 0.35
        press.delegate = self
        press.addTarget(self, action: #selector(pressed(_:)))
        view.addGestureRecognizer(press)
    }

    /// A hold here would link a word: `BlockDrag` leaves it alone.
    func claims(_ point: CGPoint) -> Bool {
        guard let view, !view.isFirstResponder, point.x > view.textContainerInset.left + 20 else { return false }
        return word(at: point, in: view) != nil
    }

    // MARK: Gesture

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard lens == nil, let view else { return false }
        return claims(g.location(in: view))
    }

    /// The text view's own long presses (loupe, selection) wait for this one.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UILongPressGestureRecognizer && other.view === view && other !== press && !(other.delegate is BlockDrag)
    }

    @objc private func pressed(_ g: UILongPressGestureRecognizer) {
        guard let view else { return }
        let point = g.location(in: view)
        switch g.state {
        case .began: Self.holding = true
        case .ended, .cancelled, .failed: Self.holding = false
        default: break
        }
        if carrying {
            carry?.track(g.state, at: point)
            if g.state == .ended || g.state == .cancelled || g.state == .failed { carrying = false }
            return
        }
        switch g.state {
        case .began:
            guard let found = word(at: point, in: view) else { return }
            anchor = found
            range = found
            start = point
            open(in: view)
        case .changed:
            if leaving(point, in: view) { return handOff(point) }
            if let lens, let window = lens.superview, lens.frame.contains(g.location(in: window)) {
                lens.hover(at: g.location(in: lens))
            } else {
                lens?.hover(at: nil)
                extend(to: point, in: view)
            }
        case .ended:
            if let row = lens?.hovered { return pick(row, in: view) }
            // Let go off the lens: it stays open to tap.
            resting = true
            lens?.hover(at: nil)
        case .cancelled, .failed:
            close()
        default: break
        }
    }

    /// The finger left the line on the side away from the lens.
    private func leaving(_ point: CGPoint, in view: UITextView) -> Bool {
        guard carry != nil, let lens, lens.hovered == nil else { return false }
        let line = view.font?.lineHeight ?? 22
        let dy = point.y - start.y
        return below ? dy < -line : dy > line
    }

    private func handOff(_ point: CGPoint) {
        dismiss(animated: false)
        guard let carry, carry.begin(at: start) else { return }
        carrying = true
        carry.track(.changed, at: point)
    }

    // MARK: Words

    /// The whole word under the point: letters or digits, drawn where the
    /// finger is (not the nearest word past a line's end).
    private func word(at point: CGPoint, in view: UITextView) -> NSRange? {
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
    private func extend(to point: CGPoint, in view: UITextView) {
        guard let reach = word(at: point, in: view) else { return }
        let text = view.textStorage.string as NSString
        let start = min(anchor.location, reach.location)
        let end = max(NSMaxRange(anchor), NSMaxRange(reach))
        let next = NSRange(location: start, length: end - start)
        guard next != range, !text.substring(with: next).contains("\n"), allows(next) else { return }
        range = next
        Haptics.selection()
        highlight(in: view)
        lens?.show(query: text.substring(with: range), candidates: candidates(text.substring(with: range)))
    }

    // MARK: Lens

    private func open(in view: UITextView) {
        guard let window = view.window else { return }
        let reduce = UIAccessibility.isReduceMotionEnabled
        Haptics.impact(.medium)

        // The page dims, the words stay lit.
        let dim = UIView(frame: window.bounds)
        dim.backgroundColor = UIColor { Tokens.scrim.withAlphaComponent($0.userInterfaceStyle == .dark ? 0.55 : 0.4) }
        dim.alpha = 0
        dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tappedAway)))
        window.addSubview(dim)
        self.dim = dim

        let text = view.textStorage.string as NSString
        let query = text.substring(with: range)
        let lens = Lens(width: min(window.bounds.width - 2 * Tokens.space4, 420))
        lens.onPick = { [weak self, weak view] row in
            guard let self, let view else { return }
            self.pick(row, in: view)
        }
        lens.show(query: query, candidates: candidates(query))
        window.addSubview(lens)
        self.lens = lens
        highlight(in: view)
        place(lens, in: view, window: window)

        lens.alpha = 0
        lens.transform = reduce ? .identity : CGAffineTransform(scaleX: 0.96, y: 0.96)
        UIView.animate(springDuration: reduce ? 0.15 : 0.32, bounce: 0.15) {
            dim.alpha = 1
            lens.alpha = 1
            lens.transform = .identity
            self.glow.forEach { $0.alpha = 1 }
        }
    }

    /// Under the words, or over them when the page has no room below.
    private func place(_ lens: Lens, in view: UITextView, window: UIWindow) {
        let words = glow.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let height = lens.bounds.height
        let below = words.maxY + Tokens.space6
        let room = window.bounds.height - window.safeAreaInsets.bottom - Tokens.space4
        self.below = below + height <= room
        let y = self.below ? below : max(window.safeAreaInsets.top + Tokens.space2, words.minY - Tokens.space6 - height)
        lens.frame.origin = CGPoint(x: (window.bounds.width - lens.bounds.width) / 2, y: y)
    }

    /// The taken words, lit over the dimmed page in the accent's soft tone.
    private func highlight(in view: UITextView) {
        guard let window = view.window,
              let start = view.position(from: view.beginningOfDocument, offset: range.location),
              let end = view.position(from: start, offset: range.length),
              let textRange = view.textRange(from: start, to: end) else { return }
        let rects = view.selectionRects(for: textRange).map(\.rect).filter { !$0.isEmpty && $0.width > 1 }
        // One rounded piece per line.
        var lines: [CGRect] = []
        for rect in rects {
            if let i = lines.firstIndex(where: { abs($0.midY - rect.midY) < rect.height / 2 }) { lines[i] = lines[i].union(rect) } else { lines.append(rect) }
        }
        let shown = !glow.isEmpty
        glow.forEach { $0.removeFromSuperview() }
        glow = lines.map { line in
            let frame = view.convert(line.insetBy(dx: -Tokens.space1, dy: -2), to: window)
            let lit = UIView(frame: frame)
            lit.isUserInteractionEnabled = false
            lit.layer.cornerRadius = min(Tokens.radiusLg, frame.height / 3)
            lit.layer.cornerCurve = .continuous
            lit.clipsToBounds = true
            if let picture = view.resizableSnapshotView(from: line.insetBy(dx: -Tokens.space1, dy: -2), afterScreenUpdates: false, withCapInsets: .zero) {
                picture.frame = lit.bounds
                lit.addSubview(picture)
            }
            // The accent's soft tone over the words, as a selection reads.
            let tint = UIView(frame: lit.bounds)
            tint.backgroundColor = Tokens.accentSoft
            tint.alpha = 0.4
            lit.addSubview(tint)
            lit.backgroundColor = view.backgroundColor
            lit.alpha = shown ? 1 : 0
            if let lens { window.insertSubview(lit, belowSubview: lens) } else { window.addSubview(lit) }
            return lit
        }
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

    private func close() { dismiss(animated: true) }

    private func dismiss(animated: Bool) {
        let parts: [UIView] = [dim, lens].compactMap { $0 } + glow
        dim = nil
        lens = nil
        glow = []
        resting = false
        anchor = NSRange(location: NSNotFound, length: 0)
        range = anchor
        guard animated else { return parts.forEach { $0.removeFromSuperview() } }
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
            parts.forEach { $0.alpha = 0 }
        } completion: { _ in
            parts.forEach { $0.removeFromSuperview() }
        }
    }
}

/// The lens: "Link “words” to", up to three notes with their type and folder,
/// and a new note named by the words. The row under the finger is lit.
private final class Lens: UIView {
    var onPick: ((Int) -> Void)?
    private(set) var hovered: Int?
    private var notes: [NoteSummary?] = []
    private var rows: [UIControl] = []
    private let title = UILabel()
    private let face = UIView()
    private static let rowHeight: CGFloat = 56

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
        if let hovered, hovered >= rows.count { self.hovered = nil }
        paint()
    }

    /// The row under a point in the lens; nil clears it.
    func hover(at point: CGPoint?) {
        let row = point.flatMap { p in rows.firstIndex { $0.frame.insetBy(dx: 0, dy: -2).contains(face.convert(p, from: self)) } }
        guard row != hovered else { return }
        hovered = row
        if row != nil { Haptics.selection() }
        paint()
    }

    private func paint() {
        for (i, row) in rows.enumerated() {
            row.backgroundColor = i == hovered ? Tokens.surfaceActive : .clear
        }
    }

    @objc private func tapped(_ sender: UIControl) { onPick?(sender.tag) }

    private static func row(note: NoteSummary?, type: NoteType?, words: String, width: CGFloat) -> UIControl {
        let row = UIControl(frame: CGRect(x: 0, y: 0, width: width, height: rowHeight))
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
        detail.text = note.flatMap { NotePickerRows.detail(path: $0.path, typeName: type?.name) }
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
