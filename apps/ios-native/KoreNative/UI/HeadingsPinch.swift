import UIKit

/// Two fingers closing on an open note reduce it to its headings: they come
/// together under the fingers, the words between them folding away, each with
/// how many words it holds. A tap on a heading, or the fingers opening over
/// it, opens the note there. The note itself is never changed or laid out
/// again: what moves is a picture of the page, cut at its headings.
final class HeadingsPinch: NSObject, UIGestureRecognizerDelegate {
    private weak var view: NoteTextView?
    private weak var note: NoteEditor.Coordinator?
    private let pinch = UIPinchGestureRecognizer()
    private let anchor = Anchor()
    private(set) weak var page: HeadingsPage?

    init(view: NoteTextView, note: NoteEditor.Coordinator) {
        self.view = view
        self.note = note
        super.init()
        pinch.addTarget(self, action: #selector(pinched))
        pinch.delegate = self
        anchor.pinch = pinch
        view.addSubview(anchor)
        view.revealed = { [weak self] in self?.page?.noteWent() }
    }

    /// Keeps the pinch on the window the note is in: a thumb often starts on
    /// the bar under the page, which the note never hears of.
    private final class Anchor: UIView {
        var pinch: UIPinchGestureRecognizer?

        convenience init() {
            self.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let pinch else { return }
            pinch.view?.removeGestureRecognizer(pinch)
            window?.addGestureRecognizer(pinch)
        }
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        // Fingers that close may begin a hair over 1.
        guard let view, let note, page == nil, pinch.scale < 1.02, !BlockDrag.holding, note.blockSelector?.active != true,
              note.picturePinch?.takes(gesture) != true,
              // Between the fingers is this note, with nothing over it.
              let window = view.window, window.hitTest(gesture.location(in: window), with: nil)?.isDescendant(of: view) == true else { return false }
        return !headings(in: view).isEmpty
    }

    /// The page may have begun to scroll under the first finger (`pinched`
    /// stops it), and a button to be pressed under the other. A pull for the
    /// search lets go by itself (PullToSearch).
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        guard let view else { return false }
        return other === view.panGestureRecognizer || !(other is UIPanGestureRecognizer) && !other.closesPage(over: view)
    }

    /// The system's own pinch closes a page opened from its card: it waits
    /// here, and has the fingers when the note has no headings.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let view else { return false }
        return other.closesPage(over: view)
    }

    /// The note's headings, its title first; none when it has only a title.
    private func headings(in view: NoteTextView) -> [NoteHeading] {
        let text = view.textStorage.string
        let all = NoteHeading.all(in: text)
        guard !NoteHeading.sections(in: text).isEmpty else { return [] }
        guard let zoom = note?.styler.zoom else { return all }
        return all.filter { NSLocationInRange($0.location, zoom) }
    }

    @objc private func pinched() {
        PinchIn.last = .now
        switch pinch.state {
        case .began: begin()
        case .changed: page?.close(to: pinch.scale)
        case .ended, .cancelled, .failed: page?.letGo(at: pinch.velocity)
        default: break
        }
    }

    func begin() {
        guard let view, let host = view.superview else { return }
        // The scroll that had begun ends here, and so does writing.
        view.panGestureRecognizer.isEnabled = false
        view.panGestureRecognizer.isEnabled = true
        let writing = view.isFirstResponder
        _ = view.resignFirstResponder()
        let page = HeadingsPage(over: view, headings: headings(in: view), changed: writing) { [weak self] in self?.open($0) ?? {} }
        host.insertSubview(page, aboveSubview: view)
        self.page = page
    }

    /// The note, out of sight under its headings, goes to the one picked,
    /// opening the fold it is in. The answer shuts that fold again.
    private func open(_ heading: NoteHeading) -> () -> Void {
        guard let view, let note else { return {} }
        let text = view.textStorage.string as NSString
        var opened: [String] = []
        for fold in note.styler.foldableSections(text)
        where note.styler.isShut(fold) && NSLocationInRange(heading.location, fold.body) && !fold.key.hasPrefix(HeadingFolds.listKey) {
            note.toggleFold(fold.key, in: view)
            opened.append(fold.key)
        }
        view.reveal(heading.location, arriving: true)
        view.layoutIfNeeded()
        return { [weak view, weak note] in
            guard let view, let note else { return }
            for key in opened.reversed() { note.toggleFold(key, in: view) }
        }
    }
}

/// The note as the list of its headings, over its page.
final class HeadingsPage: UIScrollView, UIGestureRecognizerDelegate {
    /// How far the fingers go from page to headings, as a part of where they began.
    private static let travel: CGFloat = 0.55

    private final class Row {
        /// The heading as the page shows it; nil when it is out of sight.
        var drawn: UIView?
        /// Where the page shows it, in the list's own coordinates.
        var from: CGRect?
        let label = UILabel()
        let count = UILabel()
        /// What a tap lands on, in the row's place from the start.
        var button = UIButton()
    }

    /// The words between two headings in sight, or a heading and the page's edge.
    private struct Words {
        let view: UIView
        let height: CGFloat
        let upper: Int?
        let lower: Int?
    }

    private let note: NoteTextView
    private let headings: [NoteHeading]
    private let text: String
    private let open: (NoteHeading) -> () -> Void
    /// Shuts the folds the last landing opened.
    private var shutAgain: () -> Void = {}
    private var rows: [Row] = []
    private var words: [Words] = []
    private var rowTop: CGFloat = 0
    private var rowHeight: CGFloat = 44
    private var shallowest = 1
    /// The page at 0, its headings at 1.
    private(set) var progress: CGFloat = 0
    /// Where the note stood when the fingers began to open it elsewhere.
    private var left: CGPoint?
    /// The note is going to a heading picked here.
    private var isLanding = false
    /// The size of the page it was cut from.
    private var madeFor: CGSize
    private let spread = UIPinchGestureRecognizer()

    /// `changed`: the page was just drawn anew, the keyboard gone
    init(over note: NoteTextView, headings: [NoteHeading], changed: Bool, open: @escaping (NoteHeading) -> () -> Void) {
        self.note = note
        self.headings = headings
        self.open = open
        text = note.textStorage.string
        madeFor = note.bounds.size
        super.init(frame: note.frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = Tokens.surfaceApp
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        accessibilityIdentifier = "note-headings"
        spread.addTarget(self, action: #selector(spreading))
        spread.delegate = self
        addGestureRecognizer(spread)
        shallowest = headings.map(\.level).min() ?? 1
        note.layoutIfNeeded()
        makeRows()
        scrollToReading()
        cut(redrawn: changed)
        place(0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The keyboard that goes as the fingers close leaves a higher page; a
    /// page of another width has its lines elsewhere, and takes it away.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard superview != nil, madeFor != note.bounds.size else { return }
        guard madeFor.width == note.bounds.width else { return removeFromSuperview() }
        madeFor = note.bounds.size
        // A picture of the page can't be taken while it is being laid out.
        DispatchQueue.main.async { [weak self] in self?.cutAnew() }
    }

    private func cutAnew() {
        guard superview != nil else { return }
        frame = note.frame
        rows = []
        makeRows()
        // On the way back to the note it stays under the fingers.
        if progress < 1, left == nil, isUserInteractionEnabled { scrollToReading() }
        cut(redrawn: true)
        place(progress)
    }

    /// VoiceOver finds the headings where it found the note: SwiftUI tells it
    /// only of the view it made.
    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        note.isAccessibilityElement = superview == nil
        note.accessibilityElements = superview == nil ? nil : [self]
    }

    // MARK: Fingers

    /// The fingers closed to `scale` of where they began.
    func close(to scale: CGFloat) { follow((1 - scale) / Self.travel) }

    /// Past the middle, or thrown there, it goes on; else it goes back.
    func letGo(at velocity: CGFloat) {
        let thrown = progress - velocity * 0.1 / Self.travel
        if thrown >= 0.5 { return settle() }
        leave()
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        gesture === spread ? progress == 1 && spread.scale > 0.98 : super.gestureRecognizerShouldBegin(gesture)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other === panGestureRecognizer
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other.closesPage(over: self)
    }

    @objc private func spreading() {
        PinchIn.last = .now
        switch spread.state {
        case .began:
            panGestureRecognizer.isEnabled = false
            panGestureRecognizer.isEnabled = true
            left = note.contentOffset
            let row = Int(floor((spread.location(in: self).y - rowTop) / rowHeight))
            land(on: min(max(0, row), headings.count - 1))
        case .changed: follow(1 - (spread.scale - 1) / Self.travel)
        case .ended, .cancelled, .failed:
            letGo(at: spread.velocity)
            // Not opened after all: the note stands where it was.
            if progress == 1, let left {
                shutAgain()
                note.setContentOffset(left, animated: false)
            }
            left = nil
        default: break
        }
    }

    private func pick(_ row: Int) {
        guard progress == 1 else { return }
        Haptics.selection()
        land(on: row)
        leave()
    }

    override func accessibilityPerformEscape() -> Bool {
        leave()
        return true
    }

    // MARK: Between the page and its headings

    private func follow(_ next: CGFloat) {
        let next = min(1, max(0, next))
        if (progress < 0.5) != (next < 0.5) { Haptics.selection() }
        progress = next
        place(next)
    }

    /// Goes on to the headings, which answer from here on.
    private func settle() {
        progress = 1
        let spring = KoreTokensGen.Motion.smooth
        UIView.koreAnimate(springDuration: spring.duration, bounce: 1 - spring.damping, options: .allowUserInteraction) { self.place(1) }
        UIAccessibility.post(notification: .screenChanged, argument: rows.first?.button)
    }

    /// Goes back to the page, which answers from here on.
    private func leave() {
        isUserInteractionEnabled = false
        progress = 0
        let spring = KoreTokensGen.Motion.smooth
        UIView.koreAnimate(springDuration: spring.duration, bounce: 1 - spring.damping) { self.place(0) } completion: { _ in
            self.removeFromSuperview()
            UIAccessibility.post(notification: .screenChanged, argument: self.note)
        }
    }

    /// The note goes to a heading under its list, and the page is cut again
    /// from there: the list opens into where it lands.
    private func land(on row: Int) {
        let picked = headings[row]
        // A sync may have changed the note since: the heading is found by its words.
        let now = note.textStorage.string == text ? picked : NoteHeading.all(in: note.textStorage.string).first { $0.text == picked.text && $0.level == picked.level }
        isLanding = true
        shutAgain = now.map(open) ?? {}
        isLanding = false
        cut(redrawn: true)
        place(1)
    }

    /// The note went somewhere under its headings (a section picked in the
    /// bar): it opens there.
    func noteWent() {
        guard progress == 1, !isLanding else { return }
        cut(redrawn: true)
        place(1)
        leave()
    }

    // MARK: Geometry

    private func makeRows() {
        rowTop = note.adjustedContentInset.top + Tokens.space3
        let room = bounds.height - rowTop - note.adjustedContentInset.bottom - Tokens.space8
        rowHeight = min(54, max(44, room / CGFloat(headings.count)))
        contentSize = CGSize(width: bounds.width, height: rowTop + rowHeight * CGFloat(headings.count) + note.adjustedContentInset.bottom + Tokens.space8)
        let counts = NoteHeading.words(under: headings, in: text)
        for (index, heading) in headings.enumerated() {
            let row = Row(), x = indent(index)
            row.count.font = Tokens.role(.meta)
            row.count.textColor = Tokens.textMuted
            row.count.text = counts[index] == 1 ? "1 word" : "\(counts[index].formatted()) words"
            row.count.sizeToFit()
            row.count.isAccessibilityElement = false
            let look = MarkdownStyler.headingWords(heading.level)
            row.label.attributedText = NSAttributedString(string: heading.name, attributes: look.merging([.foregroundColor: Tokens.text]) { $1 })
            row.label.lineBreakMode = .byTruncatingTail
            row.label.bounds.size = CGSize(width: bounds.width - x - row.count.bounds.width - Tokens.space4 - Tokens.space3, height: ceil(row.label.font.lineHeight))
            row.label.isAccessibilityElement = false
            var pressed = UIButton.Configuration.plain()
            pressed.background.cornerRadius = Tokens.radiusXl
            row.button = UIButton(configuration: pressed, primaryAction: UIAction { [weak self] _ in self?.pick(index) })
            row.button.configurationUpdateHandler = { button in
                button.configuration?.background.backgroundColor = button.isHighlighted ? Tokens.surfaceActive : .clear
            }
            row.button.frame = CGRect(x: Tokens.space2, y: rowTop + CGFloat(index) * rowHeight, width: bounds.width - 2 * Tokens.space2, height: rowHeight)
            row.button.accessibilityLabel = heading.name
            row.button.accessibilityValue = row.count.text
            row.button.accessibilityIdentifier = "note-heading-row"
            rows.append(row)
        }
    }

    private func indent(_ index: Int) -> CGFloat {
        Tokens.space4 + CGFloat(min(headings[index].level - shallowest, 3)) * Tokens.space4
    }

    private func middle(_ index: Int) -> CGFloat { rowTop + (CGFloat(index) + 0.5) * rowHeight }

    /// A list longer than the screen opens around the heading being read.
    private func scrollToReading() {
        let seen = note.headingFrames(headings.map(\.location))
        let first = seen.keys.min() ?? NoteHeading.reading(headings, at: note.firstOffsetInSight)
        let y = middle(first) - (seen[first]?.midY ?? bounds.height / 3)
        contentOffset.y = min(max(0, y), max(0, contentSize.height - bounds.height))
    }

    /// Takes the page as it stands, cut at the headings in sight.
    private func cut(redrawn: Bool) {
        subviews.forEach { $0.removeFromSuperview() }
        rows.forEach { addSubview($0.button) }
        words = []
        let seen = note.headingFrames(headings.map(\.location)), order = seen.keys.sorted()
        let shift = contentOffset.y
        func cut(from top: CGFloat, to bottom: CGFloat) -> UIView {
            let page = CGRect(x: note.bounds.minX, y: note.bounds.minY + top, width: bounds.width, height: bottom - top)
            let piece = note.resizableSnapshotView(from: page, afterScreenUpdates: redrawn, withCapInsets: .zero) ?? UIView()
            piece.accessibilityElementsHidden = true
            piece.isUserInteractionEnabled = false
            piece.bounds.size = page.size
            addSubview(piece)
            return piece
        }
        var edges: [(upper: Int?, lower: Int?)] = [(nil, order.first)]
        edges += zip(order, order.dropFirst()).map { ($0, $1) }
        if let last = order.last { edges.append((last, nil)) }
        for edge in edges {
            let top = edge.upper.flatMap { seen[$0]?.maxY } ?? 0, bottom = edge.lower.flatMap { seen[$0]?.minY } ?? bounds.height
            guard bottom - top > 1 else { continue }
            words.append(Words(view: cut(from: top, to: bottom), height: bottom - top, upper: edge.upper, lower: edge.lower))
        }
        for (index, row) in rows.enumerated() {
            row.from = seen[index]?.offsetBy(dx: 0, dy: shift)
            row.drawn = seen[index].map { cut(from: $0.minY, to: $0.maxY) }
            addSubview(row.label)
            addSubview(row.count)
        }
    }

    /// Where a heading's middle is on the way from its line to its row. One
    /// out of sight comes from past the edge, in order: none passes another.
    private func middle(_ index: Int, at progress: CGFloat, first: Int, last: Int) -> CGFloat {
        let from: CGFloat
        if let line = rows[index].from { from = line.midY }
        else if index < first { from = bounds.minY - CGFloat(first - index) * rowHeight }
        else { from = bounds.maxY + CGFloat(index - last) * rowHeight }
        return from + (middle(index) - from) * progress
    }

    private func place(_ asked: CGFloat) {
        // Less motion: the list stands still and shows over the page.
        let progress = ReduceMotion.isOn ? 1 : asked
        alpha = ReduceMotion.isOn ? asked : 1
        let reading = NoteHeading.reading(headings, at: note.firstOffsetInSight)
        let first = rows.firstIndex { $0.from != nil } ?? reading + 1, last = rows.lastIndex { $0.from != nil } ?? reading
        let middles = rows.indices.map { middle($0, at: progress, first: first, last: last) }
        // The page's own line gives way to its row, the row there before the line goes.
        let named = min(1, max(0, (progress - 0.4) / 0.3)), drawn = 1 - min(1, max(0, (progress - 0.6) / 0.3))
        for (index, row) in rows.enumerated() {
            let y = middles[index], x = indent(index)
            // A heading of two lines is higher than its row: the first lines stay one over the other.
            let line = row.label.bounds.height, taller = row.from.map { $0.height > line * 1.6 ? ($0.height - line) / 2 : 0 } ?? 0
            row.drawn?.center = CGPoint(x: bounds.width / 2 + (x - Tokens.space4) * progress, y: y + taller * progress)
            row.drawn?.alpha = drawn
            row.label.center = CGPoint(x: x + row.label.bounds.width / 2 - (row.from == nil ? 0 : (x - Tokens.space4) * (1 - progress)), y: y - taller * (1 - progress))
            row.label.alpha = row.from == nil ? 1 : named
            row.count.center = CGPoint(x: bounds.width - Tokens.space4 - row.count.bounds.width / 2, y: y - taller * (1 - progress))
            row.count.alpha = max(0, (progress - 0.45) / 0.55)
        }
        for piece in words {
            let top = piece.upper.map { middles[$0] + height($0, at: progress) / 2 } ?? bounds.minY
            let bottom = piece.lower.map { middles[$0] - height($0, at: progress) / 2 } ?? bounds.maxY
            let scale = min(1, max(0.001, (bottom - top) / piece.height))
            piece.view.transform = CGAffineTransform(scaleX: 1, y: scale)
            piece.view.center = CGPoint(x: bounds.width / 2, y: top + piece.height * scale / 2)
            piece.view.alpha = max(0, 1 - progress * 1.8)
        }
    }

    private func height(_ index: Int, at progress: CGFloat) -> CGFloat {
        let row = rows[index].label.bounds.height
        return (rows[index].from?.height ?? row) * (1 - progress) + row * progress
    }
}

private extension UIGestureRecognizer {
    /// The system's own gesture that closes the page `view` is on, neither a
    /// drag nor a press: the pinch of a page opened from its card.
    func closesPage(over view: UIView) -> Bool {
        guard !(self is UIPanGestureRecognizer), !(self is UITapGestureRecognizer), !(self is UILongPressGestureRecognizer),
              let owner = self.view, owner !== view, !(owner is UIWindow), view.isDescendant(of: owner) else { return false }
        return Bundle(for: type(of: self)) == Bundle(for: UIGestureRecognizer.self)
    }
}

extension NoteTextView {
    /// The first character of the line at the top of the page.
    var firstOffsetInSight: Int {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return 0 }
        return content.offset(from: content.documentRange.location, to: viewport.location)
    }

    /// Where the lines at `offsets` stand on the page, from its top, those
    /// wholly in sight. Read from what is laid out: nothing else is placed.
    func headingFrames(_ offsets: [Int]) -> [Int: CGRect] {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return [:] }
        let start = content.documentRange.location
        let shown = content.offset(from: start, to: viewport.location)..<max(content.offset(from: start, to: viewport.location), content.offset(from: start, to: viewport.endLocation))
        var frames: [Int: CGRect] = [:]
        for (index, offset) in offsets.enumerated() where shown.contains(offset) {
            guard let place = content.location(start, offsetBy: offset) else { continue }
            layout.enumerateTextLayoutFragments(from: place, options: []) { fragment in
                let origin = fragment.layoutFragmentFrame.origin
                let line = fragment.textLineFragments.reduce(CGRect.null) { $0.union($1.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)) }
                let frame = CGRect(x: 0, y: line.minY + textContainerInset.top - contentOffset.y, width: bounds.width, height: line.height)
                // A folded line keeps a sliver of height.
                if !line.isNull, frame.height > 6, frame.minY >= adjustedContentInset.top, frame.maxY <= bounds.height { frames[index] = frame }
                return false
            }
        }
        return frames
    }
}
