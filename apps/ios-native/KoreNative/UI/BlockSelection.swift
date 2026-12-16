import SwiftUI
import UIKit

// Craft-style block handling, as the Kore iPhone app has it
// (editor/block-swipe.tsx, mobile/block-action-bar.tsx): swipe a block left
// (or hold it and let go) and it shows selected; the action bar takes the
// tab bar's place. Swipe right completes a task or nests the block under the
// one above. While blocks are selected the page slides right and every block
// shows a round circle in the gutter, the keyboard stays down and a tap on a
// block adds it to the selection or drops it. A hold-and-drag (BlockDrag)
// carries every selected block at once.

/// What a block reads as, as the Turn into sheet offers it.
enum BlockKind: Hashable {
    case heading, text, quote, task, bullet

    var prefix: String {
        switch self {
        case .heading: "## "
        case .text: ""
        case .quote: "> "
        case .task: "- [ ] "
        case .bullet: "- "
        }
    }

    static func of(_ line: String) -> BlockKind {
        let rest = line.drop { $0 == " " || $0 == "\t" }
        if rest.range(of: #"^[-*+] \[[ xX]\] "#, options: .regularExpression) != nil { return .task }
        if rest.range(of: #"^([-*+]|\d+\.) "#, options: .regularExpression) != nil { return .bullet }
        if rest.range(of: #"^#{1,6} "#, options: .regularExpression) != nil { return .heading }
        if rest.hasPrefix(">") { return .quote }
        return .text
    }
}

/// The editing a selection needs from the note's editor.
@MainActor protocol BlockEditing: AnyObject {
    /// The block starting on the line at `location`: that line and the deeper lines under it.
    func blockRange(at location: Int) -> NSRange
    func canMoveBlock(at location: Int, up: Bool) -> Bool
    /// Runs a keyboard-toolbar action on the block at `location`; the block's start after it.
    func runOnBlock(_ action: FormatBar.Action, at location: Int) -> Int
    /// Moves the text at `ranges` (branches, in text order) to the end of `note`, in that order.
    func moveBranches(_ ranges: [NSRange], to note: NoteSummary)
    /// The text changed under the editor: restyle, save, refresh.
    func blocksEdited()
    func setDone(_ box: NSRange, in view: UITextView) -> Bool
    func notes(matching query: String) -> [NoteSummary]
    /// Zooms the page into the block at `location` (a page opens).
    func zoomBlock(at location: Int)
    /// Turns the block at `location` into a page (a bullet ending in `^page-…`).
    func makePage(at location: Int)
    /// Asks the AI about the text of the blocks starting at `starts`.
    func askAI(blocks starts: [Int])
    /// No line is the caret's while blocks are selected: its Markdown hides.
    func hideCaretLine()
}

/// "The editor with selected blocks", for the action bar (block-selection-store.ts).
/// The daily pager keeps several editors alive; a new selection in one drops the other's.
@MainActor
@Observable
final class BlockSelectionModel {
    static let shared = BlockSelectionModel()

    struct State: Equatable {
        var count = 0
        /// The shared kind, nil when the selection mixes kinds.
        var kind: BlockKind?
        var canIndent = false
        var canOutdent = false
        var canMoveUp = false
        var canMoveDown = false
        /// The only selected block is a page (it opens; any other zooms).
        var isPage = false
        var hasPage = false
        /// The date every selected block carries (`YYYY-MM-DD`), else nil.
        var date: String?
    }

    private(set) var state = State()
    var active: Bool { state.count > 0 }
    @ObservationIgnored private(set) weak var owner: BlockSelector?

    func publish(_ state: State, from selector: BlockSelector) {
        if let owner, owner !== selector { owner.clear() }
        owner = state.count > 0 ? selector : nil
        withAnimation(.smooth(duration: 0.3)) { self.state = state }
    }

    func release(_ selector: BlockSelector) {
        guard owner === selector else { return }
        owner = nil
        withAnimation(.smooth(duration: 0.3)) { state = State() }
    }
}

/// One editor's block selection and its swipe.
@MainActor
final class BlockSelector: NSObject, UIGestureRecognizerDelegate {
    private weak var view: NoteTextView?
    private weak var editor: BlockEditing?
    /// On the daily pager a sideways drag turns the day while the keyboard
    /// is down; the block swipe waits for the editor to have focus.
    var needsFocus = false

    /// The selected blocks' starts, top to bottom. No start lies inside
    /// another selected block: every start is one card and one count.
    private(set) var starts: [Int] = []
    private var tints: [UIView] = []
    /// The select circles in the gutter, by the line start they belong to.
    private var circles: [Int: SelectCircle] = [:]
    private var scrollWatch: NSKeyValueObservation?
    private var sizeWatch: NSKeyValueObservation?
    /// How far the page has slid right to make room for the circles.
    private(set) var gutter: CGFloat = 0
    private let pan = UIPanGestureRecognizer()

    // Swipe constants (block-swipe-gestures.ts).
    private static let commit: CGFloat = 44
    private static let uncommit: CGFloat = 32
    private static let followMax: CGFloat = 88
    private static let resistance: CGFloat = 0.3

    private var swipe: (range: NSRange, rect: CGRect, snapshot: UIView, cover: UIView, committed: Bool)?

    var active: Bool { !starts.isEmpty }

    init(view: NoteTextView, editor: BlockEditing) {
        self.view = view
        self.editor = editor
        super.init()
        pan.delegate = self
        pan.addTarget(self, action: #selector(panned(_:)))
        view.addGestureRecognizer(pan)
        // The page scrolls once the drag has shown it is not sideways.
        view.panGestureRecognizer.require(toFail: pan)
    }

    // MARK: Swipe

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === pan, let view else { return true }
        let velocity = pan.velocity(in: view)
        guard abs(velocity.x) > abs(velocity.y) * 1.3 else { return false }
        let point = pan.location(in: view)
        // The left edge is the system's swipe back.
        guard pan.location(in: view.window).x > 24 else { return false }
        if needsFocus, !view.isFirstResponder, !active { return false }
        return blockLine(at: point) != nil
    }

    /// The navigation stack's swipe back from the page content, made to wait
    /// for the block swipe; tied on the first touch, once the page is on screen.
    private var tiedPop = false

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if g === pan, !tiedPop, let view {
            var responder: UIResponder? = view
            while let next = responder?.next, !(next is UINavigationController) { responder = next }
            if let nav = responder?.next as? UINavigationController {
                nav.interactiveContentPopGestureRecognizer?.require(toFail: pan)
                tiedPop = true
            }
        }
        return true
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { false }

    /// A sideways drag on a block is the block's: the navigation stack's
    /// swipe back from the content and the daily pager wait for this one to
    /// fail (it does at once off a block, at the screen's edge, or when the
    /// drag is not sideways).
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard g === pan, let view, other is UIPanGestureRecognizer, !(other is UIScreenEdgePanGestureRecognizer),
              other !== view.panGestureRecognizer, let host = other.view, host !== view else { return false }
        return view.isDescendant(of: host)
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        guard let view else { return }
        switch g.state {
        case .began: begin(at: g.location(in: view), in: view)
        case .changed: follow(g.translation(in: view).x)
        case .ended: end(g.translation(in: view).x, commit: true)
        case .cancelled, .failed: end(0, commit: false)
        default: break
        }
    }

    private func begin(at point: CGPoint, in view: NoteTextView) {
        guard let line = blockLine(at: point), let editor else { return }
        let range = editor.blockRange(at: line.location)
        // The whole band's height, so a selected block's card slides away
        // entire: never its top and bottom edges left behind as strips.
        let rect = bandRect(of: range, in: view)
        guard let snapshot = view.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero) else { return }
        let cover = UIView(frame: rect)
        cover.backgroundColor = view.backgroundColor
        cover.isUserInteractionEnabled = false
        snapshot.isUserInteractionEnabled = false
        snapshot.frame = rect
        view.addSubview(cover)
        view.addSubview(snapshot)
        swipe = (range, rect, snapshot, cover, false)
    }

    private func follow(_ dx: CGFloat) {
        guard var current = swipe else { return }
        let travel = abs(dx)
        let shown = travel <= Self.commit ? travel : min(Self.followMax, Self.commit + (travel - Self.commit) * Self.resistance)
        current.snapshot.frame.origin.x = current.rect.minX + (dx < 0 ? -shown : shown)
        let committed = current.committed ? travel > Self.uncommit : travel >= Self.commit
        if committed != current.committed {
            Haptics.impact(committed ? .medium : .light)
            current.cover.backgroundColor = committed && dx < 0 ? Tokens.surfaceHover : view?.backgroundColor
            current.committed = committed
        }
        swipe = current
    }

    private func end(_ dx: CGFloat, commit: Bool) {
        guard let current = swipe else { return }
        swipe = nil
        let selecting = commit && current.committed && dx < 0
        // Selection already slides the gutter into place. Start that motion
        // on release and uncover the whole card before the keyboard moves.
        if selecting || UIAccessibility.isReduceMotionEnabled {
            current.snapshot.removeFromSuperview()
            current.cover.removeFromSuperview()
            if selecting { self.swiped(current.range.location) }
        } else {
            UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0) {
                current.snapshot.frame = current.rect
            } completion: { _ in
                current.snapshot.removeFromSuperview()
                current.cover.removeFromSuperview()
            }
        }
        guard commit, current.committed, !selecting else { return }
        quickAction(at: current.range.location)
    }

    /// Swiped right: a task completes or reopens, any other block steps in one level.
    private func quickAction(at location: Int) {
        guard let view, let editor else { return }
        let text = view.textStorage.string as NSString
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        let lineText = text.substring(with: line)
        if let box = lineText.range(of: #"^\s*[-*+] \[([ xX])\] "#, options: .regularExpression) {
            let prefix = String(lineText[box])
            let mark = NSRange(location: line.location + (prefix as NSString).length - 3, length: 1)
            let done = editor.setDone(mark, in: view)
            view.animateTick(at: line.location)
            if done { Haptics.impact(.light) } else { Haptics.notify(.success) }
            editor.blocksEdited()
            return
        }
        _ = editor.runOnBlock(.indent, at: location)
        refresh()
    }

    // MARK: Selection

    /// Swiped left: the block joins, or leaves when it is already selected.
    private func swiped(_ location: Int) {
        if let index = index(of: location) {
            starts.remove(at: index)
            Haptics.selection()
            refresh()
        } else {
            select(location)
        }
    }

    /// The selected block holding `location`.
    private func index(of location: Int) -> Int? {
        guard let editor else { return nil }
        return starts.firstIndex { NSLocationInRange(location, editor.blockRange(at: $0)) || $0 == location }
    }

    /// Whether the block at `location` is selected (it, or a block holding it).
    func isSelected(_ location: Int) -> Bool { index(of: location) != nil }

    /// Puts the block starting at `start` in the selection; selected blocks
    /// inside it leave, as it carries them.
    private func add(_ start: Int) {
        guard let editor else { return }
        let range = editor.blockRange(at: start)
        starts.removeAll { NSLocationInRange($0, range) }
        starts.append(start)
        starts.sort()
    }

    /// Adds the block at `location` (a swipe, a hold), the keyboard going down.
    func select(_ location: Int) {
        guard let view else { return }
        let start = (view.textStorage.string as NSString).lineRange(for: NSRange(location: location, length: 0)).location
        guard index(of: start) == nil else { return }
        if view.isFirstResponder {
            // The keyboard going down must not move the page: the block stays
            // where the finger left it (Tauri's page keeps still too).
            let anchor = view.convert(bandRect(of: NSRange(location: start, length: 0), in: view), to: nil).minY
            _ = view.resignFirstResponder()
            hold(start, at: anchor)
        }
        add(start)
        Haptics.impact(starts.count == 1 ? .medium : .light)
        refresh()
    }

    /// A tap while selecting: on a circle (its 44 pt target) or on a block,
    /// that block joins or leaves; off the blocks the selection ends, as Done does.
    func toggle(at point: CGPoint) {
        guard let line = circleLine(at: point) ?? blockLine(at: point)?.location else {
            Haptics.selection()
            clear()
            return
        }
        if let index = index(of: line) {
            starts.remove(at: index)
            Haptics.selection()
        } else {
            add(line)
            Haptics.impact(.light)
        }
        refresh()
    }

    /// The new starts of the selected blocks after a drag moved them.
    func moved(to newStarts: [Int]) {
        starts = []
        for start in newStarts { add(start) }
        refresh()
    }

    /// The blocks a hold on `range` carries: every selected block, in text
    /// order, the held one joining when it was not selected yet. Nil when
    /// nothing is selected (the block moves alone).
    func group(holding range: NSRange) -> [NSRange]? {
        guard active, let editor else { return nil }
        if index(of: range.location) == nil {
            add(range.location)
            Haptics.impact(.light)
            refresh()
        }
        return starts.map { editor.blockRange(at: $0) }
    }

    /// Bottom inset added so a block held in place can sit lower than a
    /// short page would otherwise scroll; given back when the selection ends.
    private var heldInset: CGFloat = 0
    private var holdLink: CADisplayLink?
    private var holdUntil: CFTimeInterval = 0
    private var held: (start: Int, anchor: CGFloat)?

    /// Keeps the block at `start` at window y `anchor` while the keyboard
    /// slides down and the page's room below grows.
    private func hold(_ start: Int, at anchor: CGFloat) {
        held = (start, anchor)
        holdUntil = CACurrentMediaTime() + 0.8
        guard holdLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(holdStep))
        link.add(to: .main, forMode: .common)
        holdLink = link
    }

    @objc private func holdStep() {
        guard let view, let held, CACurrentMediaTime() < holdUntil else {
            holdLink?.invalidate()
            holdLink = nil
            held = nil
            return
        }
        let now = view.convert(bandRect(of: NSRange(location: held.start, length: 0), in: view), to: nil).minY
        let delta = now - held.anchor
        guard abs(delta) > 0.25 else { return }
        let y = view.contentOffset.y + delta
        let most = view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
        if y > most {
            heldInset += y - most
            view.contentInset.bottom += y - most
        }
        view.contentOffset.y = y
    }

    func clear() {
        guard active else { return }
        starts = []
        refresh()
    }

    /// Redraws the cards and the circles and tells the bar what the selection allows.
    func refresh() {
        guard let view, let editor else { return }
        let length = view.textStorage.length
        // A start inside another selected block is that block's: one card, one count.
        var kept: [Int] = []
        for start in Set(starts.filter { $0 < max(length, 1) }).sorted() {
            if let last = kept.last, NSLocationInRange(start, editor.blockRange(at: last)) { continue }
            kept.append(start)
        }
        starts = kept
        let shown = Set(tints.map(\.tag))
        let keep = Set(starts.map { $0 + 1 })
        // A card that leaves fades out whole, as a new one fades in.
        for tint in tints {
            guard !keep.contains(tint.tag) else { tint.removeFromSuperview(); continue }
            let fade = UIViewPropertyAnimator(duration: Tokens.durationBase, timingParameters: Tokens.easeSwift)
            fade.addAnimations { tint.alpha = 0 }
            fade.addCompletion { _ in tint.removeFromSuperview() }
            fade.startAnimation()
        }
        tints = []
        // No caret, no keyboard and no text selection while blocks are selected,
        // and no line shows its Markdown as the caret's.
        view.isEditable = !active
        view.isSelectable = !active
        if active { editor.hideCaretLine() }
        slide(open: active, in: view)
        guard active else {
            if heldInset > 0 {
                view.contentInset.bottom -= heldInset
                heldInset = 0
            }
            BlockSelectionModel.shared.release(self)
            return
        }
        for start in starts {
            let tint = UIView(frame: cardRect(of: editor.blockRange(at: start), in: view))
            tint.backgroundColor = Tokens.surfaceHover
            tint.layer.cornerRadius = Tokens.radiusXl
            tint.layer.cornerCurve = .continuous
            tint.isUserInteractionEnabled = false
            tint.accessibilityIdentifier = "selected-block"
            tint.tag = start + 1
            view.insertSubview(tint, at: 0)
            tints.append(tint)
            // A new card fades in whole, one shape at once.
            if !shown.contains(tint.tag) {
                tint.alpha = 0
                let fade = UIViewPropertyAnimator(duration: Tokens.durationBase, timingParameters: Tokens.easeSwift)
                fade.addAnimations { tint.alpha = 1 }
                fade.isUserInteractionEnabled = true
                fade.startAnimation()
            }
        }
        placeCircles(in: view)
        BlockSelectionModel.shared.publish(state(in: view), from: self)
    }

    private func state(in view: NoteTextView) -> BlockSelectionModel.State {
        guard let editor else { return .init() }
        let text = view.textStorage.string as NSString
        let lines = starts.map { text.substring(with: text.lineRange(for: NSRange(location: $0, length: 0))) }
        let kinds = Set(lines.map(BlockKind.of))
        let dates = Set(lines.map { line -> String? in
            guard let m = line.range(of: #"\[\[(\d{4}-\d{2}-\d{2})\]\]"#, options: .regularExpression) else { return nil }
            return String(line[m].dropFirst(2).dropLast(2))
        })
        let width = { (line: String) in line.prefix { $0 == " " || $0 == "\t" }.count }
        let canIndent = starts.allSatisfy { start in
            let line = text.substring(with: text.lineRange(for: NSRange(location: start, length: 0)))
            guard [.task, .bullet].contains(BlockKind.of(line)), start > 0 else { return false }
            let above = text.substring(with: text.lineRange(for: NSRange(location: start - 1, length: 0)))
            return [.task, .bullet].contains(BlockKind.of(above)) && width(above) >= width(line)
        }
        return .init(count: starts.count,
                     kind: kinds.count == 1 ? kinds.first : nil,
                     canIndent: canIndent,
                     canOutdent: lines.contains { width($0) > 0 },
                     canMoveUp: starts.first.map { editor.canMoveBlock(at: $0, up: true) } ?? false,
                     canMoveDown: starts.last.map { editor.canMoveBlock(at: $0, up: false) } ?? false,
                     isPage: starts.count == 1 && lines.first.map { EmbedSyntax.pageId($0.trimmingCharacters(in: .newlines)) != nil } == true,
                     hasPage: lines.contains { EmbedSyntax.pageId($0.trimmingCharacters(in: .newlines)) != nil },
                     date: dates.count == 1 ? dates.first ?? nil : nil)
    }

    /// The page laid out again under the cards (its header, a line that
    /// wrapped anew, the type size): every card and circle goes back on its
    /// block, never left where the block used to be.
    func relayout() {
        guard active, let view, let editor else { return }
        for tint in tints {
            let start = tint.tag - 1
            guard starts.contains(start) else { continue }
            tint.frame = cardRect(of: editor.blockRange(at: start), in: view)
        }
        placeCircles(in: view)
    }

    // MARK: The gutter and its circles

    /// Selecting, the page slides right by its own right margin, so the
    /// circles get a column at the left and the text column still ends on
    /// screen. It moves as a scroll does (the bounds' origin): no line
    /// wraps again and every subview moves with the text.
    private func slide(open: Bool, in view: NoteTextView) {
        let target = open ? view.textContainerInset.right + view.textContainer.lineFragmentPadding : 0
        guard target != gutter else { return }
        let grow = target - gutter
        gutter = target
        view.contentInset.left += grow
        let reduce = UIAccessibility.isReduceMotionEnabled
        let move = { view.contentOffset.x = -view.adjustedContentInset.left }
        if reduce { move() } else { UIView.animate(springDuration: 0.3, bounce: 0.1, animations: move) }
        if open {
            // A drag of the page keeps the column: the offset stays put sideways
            // and the circles follow the lines coming on screen.
            scrollWatch = view.observe(\.contentOffset, options: [.new]) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    guard let self, self.gutter > 0 else { return }
                    let x = -view.adjustedContentInset.left
                    if abs(view.contentOffset.x - x) > 0.5 { view.contentOffset.x = x }
                    self.placeCircles(in: view)
                }
            }
            // The text laid out anew (a line's syntax, the header): cards follow.
            sizeWatch = view.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.relayout() }
            }
        } else {
            scrollWatch = nil
            sizeWatch = nil
            for (_, circle) in circles { circle.leave(animated: !reduce) }
            circles = [:]
        }
    }

    /// One circle per block line on screen (and a screen beyond), each on
    /// its line's first row, filled when its block is selected.
    private func placeCircles(in view: NoteTextView) {
        guard active, let editor else { return }
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return }
        let reach = view.bounds.height
        let top = view.contentOffset.y - reach, bottom = view.contentOffset.y + view.bounds.height + reach
        // From the paragraph at the reach's top (the note's start above the text).
        var location = 0
        if top > view.textContainerInset.top, let layout = view.textLayoutManager, let content = layout.textContentManager,
           let fragment = layout.textLayoutFragment(for: CGPoint(x: 0, y: top - view.textContainerInset.top)) {
            location = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        }
        let front = frontmatterEnd(text) ?? 0
        let selected = starts.map { editor.blockRange(at: $0) }
        var seen = Set<Int>()
        let x = (textLeft(view) - Tokens.space1 - gutter) / 2
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(line)
            guard line.location >= front,
                  !text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let row = firstRow(of: line.location, in: view), row.height > 2 else { continue }
            if row.minY > bottom { break }
            seen.insert(line.location)
            let circle = circles[line.location] ?? {
                let made = SelectCircle()
                made.onActivate = { [weak self] in self?.toggle(line: line.location) }
                view.addSubview(made)
                circles[line.location] = made
                made.enter(animated: !UIAccessibility.isReduceMotionEnabled)
                return made
            }()
            circle.center = CGPoint(x: x, y: row.midY)
            circle.on = selected.contains { NSLocationInRange(line.location, $0) }
        }
        for (start, circle) in circles where !seen.contains(start) {
            circle.removeFromSuperview()
            circles[start] = nil
        }
    }

    /// VoiceOver activating a circle.
    private func toggle(line start: Int) {
        if let index = index(of: start) { starts.remove(at: index) } else { add(start) }
        Haptics.selection()
        refresh()
    }

    /// The line whose circle's 44 pt target holds `point`.
    private func circleLine(at point: CGPoint) -> Int? {
        circles.first { $0.value.frame.contains(point) }?.key
    }

    // MARK: Commands (block-selection-commands.ts)

    /// Runs `step` on each selected block, last first so the earlier starts
    /// hold, then moves each start by what the edits above it added or took
    /// (a Turn into rewrites markers), so the selection still names its blocks.
    private func eachBlock(_ step: (Int) -> Void) {
        var deltas: [Int: Int] = [:]
        for start in starts.reversed() {
            let before = view?.textStorage.length ?? 0
            step(start)
            deltas[start] = (view?.textStorage.length ?? 0) - before
        }
        starts = starts.map { start in start + deltas.filter { $0.key < start }.values.reduce(0, +) }
        editor?.blocksEdited()
        refresh()
    }

    func setKind(_ kind: BlockKind) {
        guard let view else { return }
        eachBlock { start in
            let text = view.textStorage.string as NSString
            let line = text.lineRange(for: NSRange(location: start, length: 0))
            var lineText = text.substring(with: line)
            if lineText.hasSuffix("\n") { lineText.removeLast() }
            let indent = lineText.prefix { $0 == " " || $0 == "\t" }
            let rest = lineText.dropFirst(indent.count)
            var marker = 0
            if let m = rest.range(of: #"^(#{1,6} |[-*+] \[[ xX]\] |[-*+] |\d+\. |> ?)"#, options: .regularExpression) {
                marker = (String(rest[m]) as NSString).length
            }
            // A heading or a quote stands at the left margin; a list keeps its depth.
            let keepIndent = kind == .task || kind == .bullet || kind == .text
            let replaced = NSRange(location: line.location, length: (String(indent) as NSString).length + marker)
            view.edit(replaced, (keepIndent ? String(indent) : "") + kind.prefix)
        }
    }

    /// The blocks become to-dos due on `day`, listed in Tasks.
    func remind(_ day: Date) {
        guard let view else { return }
        let date = day.formatted(.iso8601.year().month().day())
        eachBlock { start in
            let text = view.textStorage.string as NSString
            var line = text.lineRange(for: NSRange(location: start, length: 0))
            if BlockKind.of(text.substring(with: line)) != .task {
                var lineText = text.substring(with: line)
                if lineText.hasSuffix("\n") { lineText.removeLast() }
                let indent = lineText.prefix { $0 == " " || $0 == "\t" }
                let rest = lineText.dropFirst(indent.count)
                var marker = 0
                if let m = rest.range(of: #"^([-*+] |\d+\. |> ?|#{1,6} )"#, options: .regularExpression) {
                    marker = (String(rest[m]) as NSString).length
                }
                view.edit(NSRange(location: line.location + (String(indent) as NSString).length, length: marker), "- [ ] ")
                line = (view.textStorage.string as NSString).lineRange(for: NSRange(location: start, length: 0))
            }
            let now = view.textStorage.string as NSString
            var lineText = now.substring(with: line)
            let newline = lineText.hasSuffix("\n")
            if newline { lineText.removeLast() }
            if let existing = lineText.range(of: #"\[\[\d{4}-\d{2}-\d{2}\]\]"#, options: .regularExpression) {
                let r = NSRange(existing, in: lineText)
                view.edit(NSRange(location: line.location + r.location, length: r.length), "[[\(date)]]")
                return
            }
            // Before a trailing `^id`, which stays last on the line.
            var at = (lineText as NSString).length
            if let tail = lineText.range(of: #"\s\^[A-Za-z0-9-]+\s*$"#, options: .regularExpression) {
                at = NSRange(tail, in: lineText).location
            }
            let before = (lineText as NSString).substring(to: at)
            let lead = before.hasSuffix(" ") || before.isEmpty ? "" : " "
            view.edit(NSRange(location: line.location + at, length: 0), "\(lead)[[\(date)]]")
        }
        Haptics.notify(.success)
    }

    func indent(_ step: Int) {
        guard let editor else { return }
        for start in starts.reversed() { _ = editor.runOnBlock(step > 0 ? .indent : .outdent, at: start) }
        if let view {
            let text = view.textStorage.string as NSString
            starts = starts.map { text.lineRange(for: NSRange(location: min($0, max(0, text.length - 1)), length: 0)).location }
        }
        refresh()
    }

    func move(up: Bool) {
        guard let editor else { return }
        var moved = starts
        let order = up ? Array(moved.indices) : Array(moved.indices.reversed())
        for i in order {
            guard editor.canMoveBlock(at: moved[i], up: up) else { return }
            let old = moved[i]
            let new = editor.runOnBlock(up ? .moveUp : .moveDown, at: old)
            moved[i] = new
        }
        starts = moved.sorted()
        refresh()
    }

    func duplicate() {
        guard let view, let editor else { return }
        eachBlock { start in
            let range = editor.blockRange(at: start)
            var copy = (view.textStorage.string as NSString).substring(with: range)
            var at = NSMaxRange(range)
            if !copy.hasSuffix("\n") { copy = "\n" + copy } else if at == view.textStorage.length && !copy.hasSuffix("\n") { at += 0 }
            view.edit(NSRange(location: at, length: 0), copy)
        }
        Haptics.impact(.light)
    }

    func copy() {
        guard let view, let editor else { return }
        let text = view.textStorage.string as NSString
        RichText.copy(starts.map { text.substring(with: editor.blockRange(at: $0)) }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines))
        Haptics.notify(.success)
    }

    func remove() {
        guard let view, let editor else { return }
        let length = view.textStorage.length
        let ranges = starts.map { start -> NSRange in
            let range = editor.blockRange(at: start)
            // The note's last block has no newline of its own: the one
            // before it goes too, so no empty line is left behind.
            let text = view.textStorage.string as NSString
            if NSMaxRange(range) == length, range.location > 0, !text.substring(with: range).hasSuffix("\n") {
                return NSRange(location: range.location - 1, length: range.length + 1)
            }
            return range
        }
        // Blocks next to each other go as one span.
        var spans: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) {
            if let last = spans.last, range.location <= NSMaxRange(last) { spans[spans.count - 1] = NSUnionRange(last, range) } else { spans.append(range) }
        }
        starts = []
        for range in spans.reversed() { view.edit(range, "") }
        editor.blocksEdited()
        refresh()
        Haptics.impact(.medium)
    }

    /// Moves the selected blocks, each with its children (a heading with its
    /// section), to the end of `note`, in their order here.
    func moveToNote(_ note: NoteSummary) {
        guard let view, let editor, !starts.isEmpty else { return }
        let text = view.textStorage.string as NSString
        let ranges = starts.map { start -> NSRange in
            var range = editor.blockRange(at: start)
            let head = text.substring(with: text.lineRange(for: NSRange(location: start, length: 0)))
            if let hashes = head.range(of: #"^#{1,6}(?= )"#, options: .regularExpression) {
                let level = head[hashes].count
                var end = NSMaxRange(range)
                while end < text.length {
                    let next = text.lineRange(for: NSRange(location: end, length: 0))
                    let line = text.substring(with: next)
                    if let h = line.range(of: #"^#{1,6}(?= )"#, options: .regularExpression), line[h].count <= level { break }
                    end = NSMaxRange(next)
                }
                range = NSRange(location: range.location, length: end - range.location)
            }
            return range
        }
        // A section that already holds a later selected block takes it along once.
        var spans: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) {
            if let last = spans.last, range.location < NSMaxRange(last) { spans[spans.count - 1] = NSUnionRange(last, range) } else { spans.append(range) }
        }
        starts = []
        refresh()
        editor.moveBranches(spans, to: note)
    }

    func notes(matching query: String) -> [NoteSummary] { editor?.notes(matching: query) ?? [] }

    /// Zoom (or, on a page, Open) the one selected block.
    func zoom() {
        guard let editor, starts.count == 1, let start = starts.first else { return }
        clear()
        editor.zoomBlock(at: start)
    }

    /// Turn into: Page, for the one selected block.
    func makePage() {
        guard let editor, starts.count == 1, let start = starts.first else { return }
        clear()
        editor.makePage(at: start)
    }

    func askAI() {
        guard let editor else { return }
        let picked = starts
        clear()
        editor.askAI(blocks: picked)
    }

    // MARK: Geometry

    /// The line under `point`, when it holds text.
    private func blockLine(at point: CGPoint) -> NSRange? {
        guard let view, let position = view.closestPosition(to: point) else { return nil }
        let location = view.offset(from: view.beginningOfDocument, to: position)
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        // The point must be on the line's own rows, not below the last one.
        let rect = self.rect(of: line, in: view)
        guard point.y >= rect.minY - 4, point.y <= rect.maxY + 4 else { return nil }
        guard !text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        // The frontmatter never moves.
        if let front = frontmatterEnd(text), line.location < front { return nil }
        return line
    }

    private func frontmatterEnd(_ text: NSString) -> Int? {
        guard text.hasPrefix("---\n") else { return nil }
        let rest = text.range(of: "\n---", options: [], range: NSRange(location: 3, length: text.length - 3))
        guard rest.location != NSNotFound else { return nil }
        return NSMaxRange(text.lineRange(for: NSRange(location: rest.location + 1, length: 0)))
    }

    /// The band `range` covers, the view's full width: the swipe's copy and
    /// cover use it whole.
    private func bandRect(of range: NSRange, in view: UITextView) -> CGRect {
        rect(of: range, in: view).insetBy(dx: 0, dy: -2)
    }

    /// A selected block's card: the band, at the text column's sides
    /// (Tokens.space2 outside them, as the lifted card of a drag), and kept
    /// on screen while the page has slid right for the circles.
    func cardRect(of range: NSRange, in view: UITextView) -> CGRect {
        // The rows and a little room, never into the next block's card.
        let band = rect(of: range, in: view)
        let pad = view.textContainer.lineFragmentPadding
        let left = textLeft(view) - (gutter > 0 ? Tokens.space1 : Tokens.space2)
        let right = min(view.bounds.width - view.textContainerInset.right - pad + Tokens.space2, view.bounds.width - gutter - Tokens.space1)
        return CGRect(x: left, y: band.minY, width: right - left, height: band.height)
    }

    /// Where the text column starts, in the view.
    private func textLeft(_ view: UITextView) -> CGFloat { view.textContainerInset.left + view.textContainer.lineFragmentPadding }

    /// The first row of the line at `location`, from its layout: the text's own
    /// height, whatever its hidden syntax.
    private func firstRow(of location: Int, in view: UITextView) -> CGRect? {
        guard let layout = view.textLayoutManager, let content = layout.textContentManager,
              let at = content.location(content.documentRange.location, offsetBy: location),
              let fragment = layout.textLayoutFragment(for: at) else { return nil }
        let frame = fragment.layoutFragmentFrame
        let line = fragment.textLineFragments.first?.typographicBounds ?? CGRect(origin: .zero, size: frame.size)
        return CGRect(x: 0, y: frame.minY + line.minY + view.textContainerInset.top, width: view.bounds.width, height: line.height)
    }

    /// The rows `range` covers: from its first line's top to its last line's
    /// bottom, as the layout lays them out.
    private func rect(of range: NSRange, in view: UITextView) -> CGRect {
        let text = view.textStorage.string as NSString
        guard let layout = view.textLayoutManager, let content = layout.textContentManager, text.length > 0,
              let first = content.location(content.documentRange.location, offsetBy: min(range.location, text.length - 1)),
              let head = layout.textLayoutFragment(for: first) else {
            return CGRect(x: 0, y: 0, width: view.bounds.width, height: 20)
        }
        var lastOffset = max(range.location, NSMaxRange(range) - 1)
        if lastOffset > range.location, text.character(at: lastOffset) == 10 { lastOffset -= 1 }
        lastOffset = min(lastOffset, text.length - 1)
        let tail = content.location(content.documentRange.location, offsetBy: lastOffset).flatMap { layout.textLayoutFragment(for: $0) } ?? head
        let inset = view.textContainerInset.top
        var top = head.layoutFragmentFrame.minY + (head.textLineFragments.first?.typographicBounds.minY ?? 0) + inset
        // A card (a page, an embedded note) is drawn in room reserved above its line.
        if range.location < text.length, view.textStorage.attribute(.koreBlock, at: range.location, effectiveRange: nil) != nil {
            top = head.layoutFragmentFrame.minY + inset
        }
        let lastLine = tail.textLineFragments.last?.typographicBounds
        let bottom = max(tail.layoutFragmentFrame.minY + (lastLine?.maxY ?? tail.layoutFragmentFrame.height) + inset, top + 20)
        return CGRect(x: 0, y: top - 2, width: view.bounds.width, height: bottom - top + 4)
    }
}

// MARK: - The select circle

/// The round mark in the gutter while selecting (Craft): an empty ring, or
/// the accent filled with a check when its block is selected. 22 pt to the
/// eye, 44 pt to the finger.
final class SelectCircle: UIView {
    static let size: CGFloat = 22
    private let ring = UIView()
    private let check = UIImageView(image: UIImage(named: KoreIcon.asset("Check", size: 14))?.withRenderingMode(.alwaysTemplate))
    var onActivate: (() -> Void)?

    var on = false {
        didSet {
            guard on != oldValue else { return }
            let animator = UIViewPropertyAnimator(duration: Tokens.durationFast, timingParameters: Tokens.easeSwift)
            animator.addAnimations { self.paint() }
            animator.startAnimation()
        }
    }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: KoreLayout.target, height: KoreLayout.target))
        isUserInteractionEnabled = false
        ring.frame = bounds.insetBy(dx: (KoreLayout.target - Self.size) / 2, dy: (KoreLayout.target - Self.size) / 2)
        ring.layer.cornerRadius = Self.size / 2
        ring.isUserInteractionEnabled = false
        addSubview(ring)
        check.tintColor = Tokens.textOnAccent
        check.frame = ring.bounds.insetBy(dx: 4, dy: 4)
        ring.addSubview(check)
        isAccessibilityElement = true
        accessibilityLabel = "Select block"
        accessibilityIdentifier = "block-select-circle"
        paint()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (circle: SelectCircle, _) in circle.paint() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var accessibilityTraits: UIAccessibilityTraits {
        get { on ? [.button, .selected] : .button }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        onActivate?()
        return true
    }


    private func paint() {
        ring.backgroundColor = on ? Tokens.accentFill : .clear
        ring.layer.borderWidth = on ? 0 : 1.5
        ring.layer.borderColor = Tokens.textMuted.resolvedColor(with: traitCollection).cgColor
        check.alpha = on ? 1 : 0
    }

    /// In with a short spring, from a little smaller.
    func enter(animated: Bool) {
        guard animated else { return }
        alpha = 0
        transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        UIView.animate(springDuration: 0.3, bounce: 0.2) {
            self.alpha = 1
            self.transform = .identity
        }
    }

    func leave(animated: Bool) {
        guard animated else { return removeFromSuperview() }
        UIView.animate(springDuration: 0.25, bounce: 0, animations: {
            self.alpha = 0
            self.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        }, completion: { _ in self.removeFromSuperview() })
    }
}

// MARK: - The action bar

/// Takes the tab bar's place while blocks are selected: how many and Done
/// above, the verbs in the wide capsule below (mobile/block-action-bar.tsx).
/// A swipe down on it ends the selection, as Done does.
struct BlockActionBar: View {
    @State private var model = BlockSelectionModel.shared
    @State private var sheet: Sheet?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Sheet: Identifiable {
        case turn, date, move
        var id: Self { self }
    }

    var body: some View {
        let state = model.state
        // Close enough to read as one bar, apart enough never to melt into one.
        GlassEffectContainer(spacing: Tokens.space1) {
            VStack(spacing: Tokens.space2) {
                HStack(spacing: Tokens.space3) {
                    Text("\(state.count) selected")
                        .font(.kore(.control, .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color(token: Tokens.text))
                        .contentTransition(.numericText())
                        .padding(.horizontal, Tokens.space4)
                        .frame(minHeight: KoreLayout.target)
                        .glassEffect(.regular, in: .capsule)
                        .accessibilityIdentifier("block-selection-count")
                    Spacer(minLength: 0)
                    Button { model.owner?.clear() } label: {
                        Text("Done")
                            .font(.kore(.control, .semibold))
                            .foregroundStyle(Color(token: Tokens.accent))
                            .padding(.horizontal, Tokens.space4)
                            .frame(minHeight: KoreLayout.target)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .accessibilityLabel(state.count == 1 ? "Done, 1 block selected" : "Done, \(state.count) blocks selected")
                }
                HStack(spacing: 0) {
                    button("Turn into", icon: "Replace") { sheet = .turn }
                    button("Date", icon: "CalendarClock", disabled: state.hasPage) { sheet = .date }
                    button("Move", icon: "FolderMove") { sheet = .move }
                    // Zoom opens one block as its page: with more selected it
                    // says so instead of doing nothing.
                    button(state.isPage ? "Open" : "Zoom", icon: state.isPage ? "Note" : "Locate", dimmed: state.count != 1,
                           hint: "Zooms into one block. Select only one to zoom.") {
                        if state.count == 1 { model.owner?.zoom() } else { IntentInbox.shared.notice = "Zoom opens one block. Select only one to zoom into it." }
                    }
                    button("Ask AI", icon: "Sparkles") { model.owner?.askAI() }
                    button("Delete", icon: "Trash", danger: true) { model.owner?.remove() }
                }
                .padding(Tokens.space1)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: state.count)
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.bottom, Tokens.space1)
        .gesture(DragGesture(minimumDistance: Tokens.space3).onEnded { drag in
            if drag.translation.height > Tokens.space6, abs(drag.translation.height) > abs(drag.translation.width) { model.owner?.clear() }
        })
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .turn: TurnIntoSheet(model: model)
            case .date: BlockDateSheet(model: model)
            case .move: MoveBlockSheet(notes: { model.owner?.notes(matching: $0) ?? [] }, pick: { model.owner?.moveToNote($0) })
            }
        }
    }

    /// `dimmed` reads as unavailable and still answers a tap (with why).
    private func button(_ title: String, icon: String, disabled: Bool = false, dimmed: Bool = false, hint: String? = nil, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            VStack(spacing: 2) {
                KoreIcon(name: icon, size: 20)
                Text(title).font(.inter(10, .medium)).lineLimit(1).opacity(0.7)
            }
            .foregroundStyle(Color(token: danger ? Tokens.destructive : Tokens.text))
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(disabled)
        .opacity(disabled || dimmed ? 0.3 : 1)
        .accessibilityLabel(title)
        .accessibilityHint(dimmed ? hint ?? "" : "")
    }
}

/// The sheets' shared header: title and a one-line caption.
private struct BlockSheetHeader: View {
    let title: String
    let caption: String

    var body: some View {
        VStack(spacing: Tokens.space1) {
            Text(title).font(.inter(17, .semibold)).foregroundStyle(Color(token: Tokens.text))
            Text(caption).font(.inter(14)).foregroundStyle(Color(token: Tokens.textSecondary)).multilineTextAlignment(.center)
        }
        .padding(.top, Tokens.space5)
        .padding(.bottom, Tokens.space3)
        .padding(.horizontal, Tokens.space6)
    }
}

/// Turn into: the style row, the list kinds, position steps, duplicate and copy.
private struct TurnIntoSheet: View {
    let model: BlockSelectionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let state = model.state
        VStack(spacing: Tokens.space2) {
            BlockSheetHeader(title: "Turn into", caption: state.count == 1 ? "1 block" : "\(state.count) blocks")
            HStack(spacing: Tokens.space1) {
                segment("Heading", .heading, font: .inter(15, .bold))
                segment("Text", .text, font: .inter(15))
                segment("Quote", .quote, font: .system(size: 15, design: .serif).italic())
                pageSegment
            }
            .padding(Tokens.space1)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
            HStack(spacing: Tokens.space2) {
                wide("To-do", icon: "Circle", pressed: !state.isPage && state.kind == .task) { set(.task) }
                wide("Bulleted list", icon: "List", pressed: !state.isPage && state.kind == .bullet) { set(.bullet) }
            }
            // Position steps keep the sheet open: a block often moves more than one place.
            HStack(spacing: Tokens.space2) {
                tile("Move up", icon: "ArrowUp", disabled: !state.canMoveUp) { model.owner?.move(up: true) }
                tile("Move down", icon: "ArrowDown", disabled: !state.canMoveDown) { model.owner?.move(up: false) }
                tile("Outdent", icon: "IndentDecrease", disabled: !state.canOutdent) { model.owner?.indent(-1) }
                tile("Indent", icon: "IndentIncrease", disabled: !state.canIndent) { model.owner?.indent(1) }
            }
            HStack(spacing: Tokens.space2) {
                wide("Duplicate", icon: "Layers") { model.owner?.duplicate(); dismiss() }
                wide("Copy", icon: "Copy") { model.owner?.copy(); dismiss() }
            }
        }
        .padding(.horizontal, Tokens.space4)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(380)])
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .onChange(of: model.active) { _, active in if !active { dismiss() } }
    }

    private func set(_ kind: BlockKind) {
        Haptics.selection()
        model.owner?.setKind(kind)
        dismiss()
    }

    /// Page: the block becomes a page of this note (one block at a time).
    private var pageSegment: some View {
        let pressed = model.state.isPage
        let single = model.state.count == 1
        return Button {
            Haptics.selection()
            model.owner?.makePage()
            dismiss()
        } label: {
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: "Note", size: 16)
                Text("Page").font(.inter(15))
            }
            .foregroundStyle(Color(token: Tokens.text).opacity(pressed ? 1 : 0.8))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(pressed ? Color(token: Tokens.surfaceApp) : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!single)
        .opacity(single ? 1 : 0.3)
        .accessibilityAddTraits(pressed ? .isSelected : [])
    }

    private func segment(_ title: String, _ kind: BlockKind, font: Font) -> some View {
        let pressed = !model.state.isPage && model.state.kind == kind
        return Button { set(kind) } label: {
            Text(title)
                .font(font)
                .foregroundStyle(Color(token: Tokens.text).opacity(pressed ? 1 : 0.8))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(pressed ? Color(token: Tokens.surfaceApp) : .clear))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(pressed ? .isSelected : [])
    }

    private func wide(_ title: String, icon: String, pressed: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: icon, size: 20)
                Text(title).font(.inter(15, .medium))
            }
            .foregroundStyle(Color(token: pressed ? Tokens.accentSoftText : Tokens.text))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(token: pressed ? Tokens.accentSoft : Tokens.surfaceHover)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(pressed ? .isSelected : [])
    }

    private func tile(_ title: String, icon: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            KoreIcon(name: icon, size: 22)
                .foregroundStyle(Color(token: Tokens.text))
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
        .accessibilityLabel(title)
    }
}

/// Date: the block becomes a to-do with this date, listed in Tasks.
private struct BlockDateSheet: View {
    let model: BlockSelectionModel
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var picked = Date()
    private let today = Date()

    var body: some View {
        VStack(spacing: Tokens.space1) {
            BlockSheetHeader(title: "Date", caption: "Becomes a to-do with this date, listed in Tasks")
            if picking {
                DatePicker("Date", selection: $picked, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(Color(token: Tokens.accent))
                    .labelsHidden()
                Button {
                    model.owner?.remind(picked)
                    dismiss()
                } label: {
                    Text("Set date")
                        .font(.inter(16, .semibold))
                        .foregroundStyle(Color(token: Tokens.textOnAccent))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Capsule().fill(Color(token: Tokens.accentFill)))
                }
                .buttonStyle(PressScaleStyle())
            } else {
                row("Today", days: 0)
                row("Tomorrow", days: 1)
                row("In a week", days: 7)
                Button { withAnimation(.smooth) { picking = true } } label: {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "Calendar", size: 18)
                            .foregroundStyle(Color(token: Tokens.text))
                            .frame(width: 32, height: 32)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                        Text("Pick a date").font(.inter(17)).foregroundStyle(Color(token: Tokens.text))
                        Spacer()
                        KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                    .padding(.horizontal, Tokens.space3)
                    .frame(minHeight: 52)
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(RowPressStyle())
            }
        }
        .padding(.horizontal, Tokens.space2)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(picking ? 560 : 330)])
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .onAppear {
            if let date = model.state.date, let day = try? Date(date, strategy: .iso8601.year().month().day()) { picked = day }
        }
    }

    private func row(_ title: String, days: Int) -> some View {
        let day = Calendar.current.date(byAdding: .day, value: days, to: today) ?? today
        return Button {
            model.owner?.remind(day)
            dismiss()
        } label: {
            HStack(spacing: Tokens.space3) {
                Text(day.formatted(.dateTime.day()))
                    .font(.inter(13, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                Text(title).font(.inter(17)).foregroundStyle(Color(token: Tokens.text))
                Spacer()
                Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.inter(15))
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 52)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(RowPressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(day.formatted(date: .complete, time: .omitted))
    }
}

/// Move to…: the block (with its children) leaves this note for the end of the picked one.
struct MoveBlockSheet: View {
    let notes: (String) -> [NoteSummary]
    let pick: (NoteSummary) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List(notes(query)) { note in
                Button {
                    pick(note)
                    dismiss()
                } label: {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "Note", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(note.title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            if !note.folder.isEmpty {
                                Text(note.folder).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                            }
                        }
                    }
                    .frame(minHeight: 48)
                }
                .listRowSeparator(.hidden)
            }
            .koreList()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Move to note…")
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Label("Cancel", image: "Close") }
                }
            }
        }
        .presentationDetents([.large])
    }
}
