import UIKit

/// Fills a long note in behind the reader: what is on screen is styled and
/// laid out at once, the rest styled and measured over the next frames, a few
/// milliseconds in each. Nothing off screen is laid out by the page itself,
/// so a key costs the same in a long note as in a short one.
@MainActor
final class PageFill: NSObject {
    private weak var view: NoteTextView?
    private let styler: MarkdownStyler
    private let ruler: ParagraphRuler
    private(set) var heights = PageHeights()
    private var link: CADisplayLink?
    /// Off until the note's first frame is on screen, which comes first.
    private var started = false
    /// Off while the note's tab is not the one on screen.
    var isActive = true {
        didSet { if oldValue != isActive { updateVisibility() } }
    }

    func updateVisibility() {
        if isActive, view?.window != nil { run() } else { stop() }
    }

    /// Main-thread time a frame gives to the rest of the note, and how much
    /// text it takes at a time.
    private static let budget: CFTimeInterval = 0.003
    private static let step = 500
    /// Measuring waits for a pause in the typing: what is on screen has its
    /// height from the page itself.
    private static let pause: CFTimeInterval = 0.3
    private var lastEdit: CFTimeInterval = 0
    /// The last frame given away. One note at a time: Daily gets the days
    /// either side ready together, and the budget is the frame's, not theirs.
    private static var taken: CFTimeInterval = 0

    init(view: NoteTextView, styler: MarkdownStyler) {
        self.view = view
        self.styler = styler
        ruler = ParagraphRuler()
        super.init()
        heights.guess = { [styler] count in
            // A blank line between blocks draws as no line at all.
            count < 2 ? 0.01 : ceil(CGFloat(count) * Tokens.bodySize * 0.48 / max(1, styler.contentWidth)) * Tokens.leadingRelaxed * Tokens.bodySize + 0.4 * Tokens.bodySize
        }
        styler.shown = { [weak view] in view?.textOnScreen(around: MarkdownStyler.slice) ?? NSRange(location: 0, length: MarkdownStyler.slice) }
        styler.onEdited = { [weak self] range, delta in self?.edited(range, delta) }
        styler.onStyled = { [weak self] range in
            self?.heights.restyled(range)
            self?.run()
        }
    }

    /// Nothing is left to style or measure.
    var isFull: Bool { styler.pending.isEmpty && !heights.hasUnmeasured }

    func start() {
        started = true
        run()
    }

    private func edited(_ range: NSRange, _ delta: Int) {
        guard let view else { return }
        lastEdit = CACurrentMediaTime()
        heights.edited(range, delta: delta, in: view.textStorage.string as NSString)
    }

    /// The text wraps at another width.
    func widthChanged() {
        heights.invalidate()
        run()
    }

    /// Lines went out of sight or came back. Those measured while hidden have
    /// no height, and kept it until measured again: the page was a screen long
    /// on the way out of a zoom, and no scroll got further down.
    func hiddenLinesChanged() {
        guard started, let view else { return }
        heights.reset(view.textStorage.string as NSString)
        run()
    }

    // MARK: Around the reader

    /// Styles what is on screen and a screen and a half around it, where the
    /// next frame of a fling lands.
    func styleNear() {
        guard isActive, let view, view.markedTextRange == nil, let shown = view.textOnScreen(around: 0) else { return }
        style(around: shown)
    }

    /// Styles the text around `range` before the page moves there.
    func style(around range: NSRange) {
        guard let view, view.markedTextRange == nil, !styler.pending.isEmpty else { return }
        let start = max(0, range.location - MarkdownStyler.slice)
        let end = min(view.textStorage.length, NSMaxRange(range) + MarkdownStyler.slice)
        guard start < end else { return }
        // Only what waits: lines on screen restyled for nothing lose their
        // place in TextKit's layout.
        style(start..<end, in: view)
    }

    /// The paragraphs under `offset`, where the screen ends, measured now when
    /// the note ends soon after them. Lines pushed off the screen by a key keep
    /// a guess until a pause in the typing, an empty line's being no height at
    /// all: the page ended, and its footer stood, over the note's last lines.
    func measureEnd(after offset: Int) {
        guard started, let view, heights.length == view.textStorage.length, let next = heights.unmeasured(after: offset, within: Self.step),
              !styler.pending.intersects(integersIn: next.characters.location..<NSMaxRange(next.characters)) else { return }
        measure(next, in: view)
    }

    private func measure(_ next: (rows: Range<Int>, characters: NSRange), in view: NoteTextView) {
        let container = view.textContainer
        heights.measured(next.rows, ruler.heights(of: next.characters, count: next.rows.count, in: view.textStorage,
                                                  width: container.size.width, padding: container.lineFragmentPadding))
    }

    func styleAll() {
        guard let view else { return }
        style(0..<view.textStorage.length, in: view)
    }

    private func style(_ range: Range<Int>, in view: NoteTextView) {
        guard styler.pending.intersects(integersIn: range) else { return }
        view.scroll.styledAway()
        styler.style(view.textStorage, pendingIn: range)
    }

    // MARK: Slices

    private func run() {
        guard started, isActive, view?.window != nil, link == nil, !isFull else { return }
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let view, view.window != nil else { return stop() }
        // Words being composed (dictation, Japanese): the text stays as it is.
        guard view.markedTextRange == nil, Self.taken != link.timestamp else { return }
        Self.taken = link.timestamp
        let start = CACurrentMediaTime()
        var measured = false
        // Leave most of a short ProMotion frame for input and drawing.
        let budget = min(Self.budget, (link.targetTimestamp - start) * 0.35)
        repeat {
            if let slice = nextSlice(view) {
                style(slice, in: view)
                view.webEmbeds?.textChanged()
            } else if !view.isScrolling, start - lastEdit > Self.pause, let next = heights.unmeasured(Self.step) {
                measure(next, in: view)
                measured = true
            } else {
                break
            }
        } while CACurrentMediaTime() - start < budget
        if measured { view.heightsChanged() }
        if isFull {
            stop()
            // Every line has its height: what stands beside one looks again.
            view.onFollow?()
        }
    }

    /// The next stretch to style: below the page first. Above it only while
    /// the page is still, as the text above changing height moves the offset
    /// (never what is on screen) under a finger or a fling.
    private func nextSlice(_ view: NoteTextView) -> Range<Int>? {
        guard !styler.pending.isEmpty else { return nil }
        let below = view.textOnScreen(around: 0).map { NSMaxRange($0) } ?? 0
        guard let first = styler.pending.integerGreaterThanOrEqualTo(below) ?? (view.isScrolling ? nil : styler.pending.first) else { return nil }
        return first..<first + Self.step
    }
}
