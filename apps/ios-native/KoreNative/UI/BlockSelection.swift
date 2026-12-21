import SwiftUI
import UIKit

// Craft-style block handling, as the Kore iPhone app has it
// (editor/block-swipe.tsx, mobile/block-action-bar.tsx): swipe a block left
// (or hold it and let go) and it shows selected; the action bar takes the
// tab bar's place. Swipe right completes a task or nests the block under the
// one above. While blocks are selected the page stays still, the card alone
// marks a selected block, the keyboard stays down and a tap on a block adds
// it to the selection or drops it. A hold-and-drag (BlockDrag)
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
    /// The table or code block `location` is anywhere in.
    func wholeBlock(at location: Int) -> NSRange?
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
    /// Copies a `[[note#^id]]` link to the block at `location`, giving it an
    /// id first when it has none; false for blocks a link can't name.
    func copyLink(at location: Int) -> Bool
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
    /// What VoiceOver reads over each block while selecting, by line start.
    private var marks: [Int: BlockMark] = [:]
    private var scrollWatch: NSKeyValueObservation?
    private var sizeWatch: NSKeyValueObservation?
    private let pan = UIPanGestureRecognizer()

    // Swipe constants (block-swipe-gestures.ts).
    private static let commit: CGFloat = 44
    private static let uncommit: CGFloat = 32
    private static let followMax: CGFloat = 88
    private static let resistance: CGFloat = 0.3

    private var swipe: (range: NSRange, rect: CGRect, snapshot: UIView, cover: UIView, committed: Bool)?

    // The rings (Craft's): one right of every block while selecting, in room
    // the text gives up only then (Mario 2026-12-21).
    static let ringGutter: CGFloat = 20
    static let ringSize: CGFloat = 18
    /// The ring's centre, this far left of the page's right edge.
    static let ringInset: CGFloat = 24
    /// Whether the text has made room for the rings, and the block it rewraps around.
    private var narrowed = false
    private var lastFirst: Int?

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
        // Selecting, the whole card is uncovered before the keyboard moves.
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

    /// Swiped right: a task completes or reopens, any other block steps in one
    /// level; a table or a code block stays.
    func quickAction(at location: Int) {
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
        if staysAsIs(location) { return }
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
        let start = editor?.wholeBlock(at: location)?.location
            ?? (view.textStorage.string as NSString).lineRange(for: NSRange(location: location, length: 0)).location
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

    /// A tap while selecting: on a block, it joins or leaves; off the blocks the selection ends, as Done does.
    func toggle(at point: CGPoint) {
        guard let line = blockLine(at: point)?.location else {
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
        // Never above the page's top: a block near it moves with the lines above.
        let y = max(view.contentOffset.y + delta, -view.adjustedContentInset.top)
        let most = view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
        // Room below grows only for a selection: one that just ended settles
        // within the page it has.
        if y > most, !active {
            view.contentOffset.y = max(most, -view.adjustedContentInset.top)
            return
        }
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

    /// Redraws the cards and tells the bar what the selection allows.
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
        watch(active, view)
        guard active else {
            narrow(false, in: view)
            if heldInset > 0 {
                view.contentInset.bottom -= heldInset
                heldInset = 0
            }
            BlockSelectionModel.shared.release(self)
            return
        }
        for start in starts {
            let tint = UIView()
            tint.backgroundColor = Tokens.surfaceHover
            tint.layer.cornerRadius = Tokens.radiusXl
            tint.layer.cornerCurve = .continuous
            tint.isUserInteractionEnabled = false
            tint.accessibilityIdentifier = "selected-block"
            tint.tag = start + 1
            // Over the text, as Craft's: a block's own card (code, a callout,
            // a table) sits inside it, never over it.
            view.addSubview(tint)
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
        lastFirst = starts.first
        narrow(true, in: view)
        placeCards(in: view)
        placeMarks(in: view)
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

    /// The text gives the rings their room on the right while blocks are
    /// selected, and takes it back after: the lines rewrap in a cross-fade,
    /// the block under the finger held where it is.
    private func narrow(_ on: Bool, in view: NoteTextView) {
        guard on != narrowed else { return }
        narrowed = on
        if held == nil, let start = lastFirst {
            hold(start, at: view.convert(bandRect(of: NSRange(location: start, length: 0), in: view), to: nil).minY)
        }
        let rewrap = {
            view.selectionGutter = on ? Self.ringGutter : 0
            view.layoutIfNeeded()
        }
        guard !UIAccessibility.isReduceMotionEnabled, view.window != nil else { return rewrap() }
        UIView.transition(with: view, duration: Tokens.durationBase, options: [.transitionCrossDissolve, .allowUserInteraction], animations: rewrap)
    }

    /// The page laid out again under the cards (its header, a line that
    /// wrapped anew, the type size): every card goes back on its block,
    /// never left where the block used to be.
    func relayout() {
        guard active, let view else { return }
        placeCards(in: view)
        placeMarks(in: view)
    }

    /// Every card on its block. Two that meet keep a seam between them
    /// instead of overlapping: each card stays its own.
    private func placeCards(in view: NoteTextView) {
        guard let editor else { return }
        var frames = tints.map { cardRect(of: editor.blockRange(at: $0.tag - 1), in: view) }
        for i in frames.indices.dropFirst() {
            let above = frames[i - 1], below = frames[i]
            guard above.maxY + Tokens.space1 > below.minY else { continue }
            let seam = (above.maxY + below.minY) / 2
            frames[i - 1].size.height = seam - Tokens.space1 / 2 - above.minY
            frames[i].origin.y = seam + Tokens.space1 / 2
            frames[i].size.height = below.maxY - frames[i].minY
        }
        for (tint, frame) in zip(tints, frames) {
            tint.frame = frame
            tint.layer.cornerRadius = Self.cardRadius(at: tint.tag - 1, in: view)
        }
    }

    /// A selected block's corners: the radius token, or for a block on its
    /// own rounded card (code, an X post, a callout) that card's radius plus the
    /// selection's padding, so the two curves run side by side.
    static func cardRadius(at start: Int, in view: UITextView) -> CGFloat {
        guard start < view.textStorage.length,
              let card = view.textStorage.attribute(.koreCard, at: start, effectiveRange: nil) as? CardPart, !card.rule, !card.grid else { return Tokens.radiusXl }
        return (card.tone == nil ? Tokens.radiusXl : Tokens.radiusMd) + Tokens.space2
    }

    /// While selecting, the cards follow the text laid out anew (a line's
    /// syntax, the header) and the marks the lines coming on screen.
    private func watch(_ on: Bool, _ view: NoteTextView) {
        guard on else {
            scrollWatch = nil
            sizeWatch = nil
            for (_, mark) in marks { mark.removeFromSuperview() }
            marks = [:]
            return
        }
        guard scrollWatch == nil else { return }
        scrollWatch = view.observe(\.contentOffset, options: [.new]) { [weak self] view, _ in
            MainActor.assumeIsolated { self?.placeMarks(in: view, anew: false) }
        }
        sizeWatch = view.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.relayout() }
        }
    }

    // MARK: VoiceOver

    /// One mark over every block line on screen (and a screen beyond). A
    /// scroll (`anew` false) adds only the missing ones: the rest move with
    /// the page.
    private func placeMarks(in view: NoteTextView, anew: Bool = true) {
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
        // The rings come in with the selection, all at once.
        let arriving = marks.isEmpty
        var seen = Set<Int>()
        while location < text.length {
            let whole = editor.wholeBlock(at: location)
            let line = whole ?? text.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(line)
            if !anew, let mark = marks[line.location] {
                if mark.frame.minY > bottom { break }
                seen.insert(line.location)
                continue
            }
            let words = text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.location >= front, !words.isEmpty else { continue }
            let frame = cardRect(of: line, in: view)
            // A line folded or hidden takes no room.
            guard frame.height > 2 * Tokens.space1 + 2 else { continue }
            if frame.minY > bottom { break }
            seen.insert(line.location)
            let mark = marks[line.location] ?? {
                let made = BlockMark()
                made.onToggle = { [weak self] in self?.toggle(line: line.location) }
                if arriving, !UIAccessibility.isReduceMotionEnabled {
                    made.alpha = 0
                    let fade = UIViewPropertyAnimator(duration: Tokens.durationBase, timingParameters: Tokens.easeSwift)
                    fade.addAnimations { made.alpha = 1 }
                    fade.startAnimation()
                }
                view.addSubview(made)
                marks[line.location] = made
                return made
            }()
            mark.frame = frame
            mark.ringCenter = CGPoint(x: view.bounds.width - Self.ringInset - frame.minX, y: frame.height / 2)
            view.bringSubviewToFront(mark)
            let label = whole != nil ? Self.spoken(words) : RichText.plain(words).trimmingCharacters(in: CharacterSet(charactersIn: "-*+•☐☑ "))
            mark.accessibilityLabel = !label.isEmpty ? label : words.contains(where: \.isLetter) ? words : "Empty block"
            mark.on = selected.contains { NSLocationInRange(line.location, $0) }
        }
        for (start, mark) in marks where !seen.contains(start) {
            mark.removeFromSuperview()
            marks[start] = nil
        }
    }

    /// What a table or a code block says: its cells, its code.
    private static func spoken(_ block: String) -> String {
        guard block.hasPrefix("|") else {
            return "Code: " + block.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }.joined(separator: "\n")
        }
        let cells = TableEdit.cells(block).enumerated().filter { $0.offset != 1 }.flatMap(\.element)
        return "Table: " + cells.map(RichText.plain).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// VoiceOver toggling a block: one inside a selected block is that block's.
    private func toggle(line start: Int) {
        if let index = index(of: start) { starts.remove(at: index) } else { add(start) }
        Haptics.selection()
        refresh()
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

    /// A marker or a date on its first line, or a step in, would break a
    /// table or a code block: it is left alone, and says so.
    private func staysAsIs(_ start: Int) -> Bool {
        guard editor?.wholeBlock(at: start) != nil else { return false }
        IntentInbox.shared.notice = "Tables and code blocks stay as they are."
        return true
    }

    func setKind(_ kind: BlockKind) {
        guard let view else { return }
        eachBlock { start in
            if staysAsIs(start) { return }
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
            if staysAsIs(start) { return }
            let text = view.textStorage.string as NSString
            let edit = BlockOps.dated(text.lineRange(for: NSRange(location: start, length: 0)), day: date, in: text)
            view.edit(edit.range, edit.replacement)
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
            let copy = BlockOps.duplicate(editor.blockRange(at: start), in: view.textStorage.string as NSString)
            view.edit(NSRange(location: copy.at, length: 0), copy.text)
        }
        Haptics.impact(.light)
    }

    func copy() {
        guard let view, let editor else { return }
        let text = view.textStorage.string as NSString
        RichText.copy(BlockOps.markdown(of: starts.map { editor.blockRange(at: $0) }, in: text))
        Haptics.notify(.success)
    }

    func remove() {
        guard let view, let editor else { return }
        let text = view.textStorage.string as NSString
        // The note's last block takes the newline before it, so no empty line is left behind.
        let ranges = starts.map { BlockOps.removal(of: editor.blockRange(at: $0), in: text) }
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

    /// Copy link, for the one selected block.
    func copyLink() {
        guard let editor, starts.count == 1, let start = starts.first else { return }
        if editor.copyLink(at: start) { Haptics.notify(.success) } else { IntentInbox.shared.notice = "Code blocks and tables can't be linked to." }
    }

    /// Moves the selected blocks, each with its children (a heading with its
    /// section), to the end of `note`, in their order here.
    func moveToNote(_ note: NoteSummary) {
        guard let view, let editor, !starts.isEmpty else { return }
        let text = view.textStorage.string as NSString
        // A heading takes its section along.
        let ranges = starts.map { BlockModel.branch(at: text.lineRange(for: NSRange(location: $0, length: 0)), in: text) }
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
        guard let editor, starts.count == 1, let start = starts.first, !staysAsIs(start) else { return }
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

    /// The line under `point` (or the table or code block), when it holds text.
    private func blockLine(at point: CGPoint) -> NSRange? {
        guard let view, let position = view.closestPosition(to: point) else { return nil }
        let location = view.offset(from: view.beginningOfDocument, to: position)
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return nil }
        let line = editor?.wholeBlock(at: location) ?? text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        // The point must be on the line's own rows, not below the last one.
        let rect = self.rect(of: line, in: view)
        guard point.y >= rect.minY, point.y <= rect.maxY else { return nil }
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
    private func bandRect(of range: NSRange, in view: UITextView) -> CGRect { rect(of: range, in: view) }

    /// A selected block's card: its rows, from one inset left of the text
    /// column to one inset from the page's right edge, its ring inside.
    func cardRect(of range: NSRange, in view: UITextView) -> CGRect {
        let band = rect(of: range, in: view)
        let left = view.textContainerInset.left + view.textContainer.lineFragmentPadding - Tokens.space2
        let right = view.bounds.width - Tokens.space2
        return CGRect(x: left, y: band.minY, width: right - left, height: band.height)
    }

    /// The rows `range` shows and a little room around them: from its first
    /// line's top to its last line's bottom, centred on the letters.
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
        // A line not laid out yet has no height: it would get no card.
        for fragment in [head, tail] where fragment.state != .layoutAvailable { layout.ensureLayout(for: fragment.rangeInElement) }
        let inset = view.textContainerInset.top
        var top = head.layoutFragmentFrame.minY + inset
        // A table's border stands a little outside its first and last rows' letters.
        let grid = { (offset: Int) in (view.textStorage.attribute(.koreCard, at: offset, effectiveRange: nil) as? CardPart).flatMap { $0.grid ? $0 : nil } }
        if range.location < text.length, let card = grid(range.location), card.first {
            top += Tokens.space2
        // A card (a page, an embedded note) is drawn in room reserved above its line.
        } else if range.location >= text.length || view.textStorage.attribute(.koreBlock, at: range.location, effectiveRange: nil) == nil,
           let line = head.ownLines.first {
            top += line.typographicBounds.minY + Self.drop(line)
        }
        // Never the empty line TextKit hangs on a note's last paragraph.
        let end = if let card = grid(lastOffset), card.last, let row = tail as? MarkerFragment { row.cardHeight(card) - Tokens.space2 } else {
            tail.ownLines.last.map { $0.typographicBounds.maxY + Self.drop($0) } ?? tail.layoutFragmentFrame.height
        }
        let bottom = max(tail.layoutFragmentFrame.minY + end + inset, top)
        return CGRect(x: 0, y: top - Tokens.space1, width: view.bounds.width, height: bottom - top + 2 * Tokens.space1)
    }

    /// How far the letters of `line` sit below the middle of its box: a set
    /// line height puts the extra room above them. None for a picture's line.
    private static func drop(_ line: NSTextLineFragment) -> CGFloat {
        var font: UIFont?
        line.attributedString.enumerateAttribute(.font, in: line.characterRange) { value, _, _ in
            if let value = value as? UIFont, value.pointSize > font?.pointSize ?? 1 { font = value }
        }
        let bounds = line.typographicBounds
        guard let font, bounds.height < 2 * font.lineHeight else { return 0 }
        return line.glyphOrigin.y - (font.ascender + font.descender) / 2 - bounds.height / 2
    }
}

// MARK: - The block mark

/// A block's ring while selecting (Craft's): empty on every block, filled
/// with the accent and a tick once the block is selected. VoiceOver finds
/// the block's words here, and a double tap toggles it; a finger's tap goes
/// to the page (`toggle(at:)`), anywhere on the block, ring included.
final class BlockMark: UIView {
    var onToggle: (() -> Void)?
    var on = false { didSet { if on != oldValue { paint(animated: window != nil) } } }
    /// Where the ring sits, in this mark's coordinates.
    var ringCenter: CGPoint = .zero { didSet { if ringCenter != oldValue { setNeedsLayout() } } }

    private let ring = CAShapeLayer()
    private let tick = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "block-mark"
        ring.lineWidth = 1.5
        tick.lineWidth = 1.75
        tick.lineCap = .round
        tick.lineJoin = .round
        tick.fillColor = nil
        layer.addSublayer(ring)
        layer.addSublayer(tick)
        paint(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = BlockSelector.ringSize
        let box = CGRect(x: ringCenter.x - size / 2, y: ringCenter.y - size / 2, width: size, height: size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = box
        tick.frame = box
        ring.path = UIBezierPath(ovalIn: CGRect(origin: .zero, size: box.size).insetBy(dx: 0.75, dy: 0.75)).cgPath
        let tickPath = UIBezierPath()
        tickPath.move(to: CGPoint(x: size * 0.29, y: size * 0.52))
        tickPath.addLine(to: CGPoint(x: size * 0.44, y: size * 0.66))
        tickPath.addLine(to: CGPoint(x: size * 0.71, y: size * 0.37))
        tick.path = tickPath.cgPath
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        paint(animated: false)
    }

    /// Empty: a muted outline. Selected: an accent disc, its tick drawn in.
    private func paint(animated: Bool) {
        let traits = traitCollection
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || UIAccessibility.isReduceMotionEnabled)
        CATransaction.setAnimationDuration(Tokens.durationFast)
        ring.strokeColor = (on ? Tokens.accentFill : Tokens.textMuted).resolvedColor(with: traits).cgColor
        ring.fillColor = on ? Tokens.accentFill.resolvedColor(with: traits).cgColor : UIColor.clear.cgColor
        tick.strokeColor = Tokens.textOnAccent.resolvedColor(with: traits).cgColor
        tick.strokeEnd = on ? 1 : 0
        CATransaction.commit()
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get { on ? [.button, .selected] : .button }
        set {}
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            [UIAccessibilityCustomAction(name: on ? "Deselect" : "Select") { [weak self] _ in
                self?.accessibilityActivate() ?? false
            }]
        }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        onToggle?()
        return true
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
        case turn, move, date, more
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
                HStack(spacing: Tokens.space1) {
                    HStack(spacing: 0) {
                        // The Mac's block menu order; More holds the rest of
                        // it, Zoom included (Mario 2026-12-21).
                        button("Turn into", icon: "Replace") { sheet = .turn }
                        button("Move", icon: "FolderMove") { sheet = .move }
                        button("Date", icon: "CalendarClock", disabled: state.hasPage) { sheet = .date }
                        button("Ask AI", icon: "Sparkles") { model.owner?.askAI() }
                        button("More", icon: "MoreHorizontal", id: "block-more") { sheet = .more }
                    }
                    .padding(Tokens.space1)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    // Delete on its own, one tap away, as Craft's.
                    button("Delete", icon: "Trash", danger: true, id: "block-delete") { model.owner?.remove() }
                        .frame(width: 64)
                        .padding(Tokens.space1)
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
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
            case .more: BlockMoreSheet(model: model)
            }
        }
    }

    private func button(_ title: String, icon: String, disabled: Bool = false, danger: Bool = false, id: String? = nil, action: @escaping () -> Void) -> some View {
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
        .opacity(disabled ? 0.3 : 1)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id ?? "")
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

/// Turn into: the style row and the list kinds.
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
                BlockSheetWide(title: "To-do", icon: "Circle", pressed: !state.isPage && state.kind == .task) { set(.task) }
                BlockSheetWide(title: "Bulleted list", icon: "List", pressed: !state.isPage && state.kind == .bullet) { set(.bullet) }
            }
        }
        .padding(.horizontal, Tokens.space4)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(244)])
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
}

/// More: the rest of the block menu, in the Mac's order: position steps,
/// Duplicate, Copy, Copy link, Delete.
private struct BlockMoreSheet: View {
    let model: BlockSelectionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let state = model.state
        VStack(spacing: Tokens.space2) {
            BlockSheetHeader(title: "More", caption: state.count == 1 ? "1 block" : "\(state.count) blocks")
            // Position steps keep the sheet open: a block often moves more than one place.
            HStack(spacing: Tokens.space2) {
                BlockSheetTile(title: "Move up", icon: "ArrowUp", disabled: !state.canMoveUp) { model.owner?.move(up: true) }
                BlockSheetTile(title: "Move down", icon: "ArrowDown", disabled: !state.canMoveDown) { model.owner?.move(up: false) }
                BlockSheetTile(title: "Outdent", icon: "IndentDecrease", disabled: !state.canOutdent) { model.owner?.indent(-1) }
                BlockSheetTile(title: "Indent", icon: "IndentIncrease", disabled: !state.canIndent) { model.owner?.indent(1) }
            }
            HStack(spacing: Tokens.space2) {
                BlockSheetWide(title: "Duplicate", icon: "Layers") { model.owner?.duplicate(); dismiss() }
                BlockSheetWide(title: "Copy", icon: "Copy") { model.owner?.copy(); dismiss() }
            }
            HStack(spacing: Tokens.space2) {
                // Zoom opens one block as its page: with more selected it says so.
                BlockSheetWide(title: state.isPage ? "Open" : "Zoom", icon: state.isPage ? "Note" : "Locate", disabled: state.count != 1) {
                    dismiss()
                    model.owner?.zoom()
                }
                .accessibilityIdentifier("block-zoom")
                BlockSheetWide(title: "Copy link", icon: "Link", disabled: state.count != 1) { model.owner?.copyLink(); dismiss() }
            }
        }
        .padding(.horizontal, Tokens.space4)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(300)])
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .onChange(of: model.active) { _, active in if !active { dismiss() } }
    }
}

/// A wide sheet button: icon and title on the surface tone.
private struct BlockSheetWide: View {
    let title: String
    let icon: String
    var pressed = false
    var disabled = false
    var danger = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: icon, size: 20)
                Text(title).font(.inter(15, .medium))
            }
            .foregroundStyle(Color(token: danger ? Tokens.destructive : pressed ? Tokens.accentSoftText : Tokens.text))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(token: pressed ? Tokens.accentSoft : Tokens.surfaceHover)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
        .accessibilityAddTraits(pressed ? .isSelected : [])
    }
}

/// A square sheet step (move, indent): icon only, labelled for VoiceOver.
private struct BlockSheetTile: View {
    let title: String
    let icon: String
    let disabled: Bool
    let action: () -> Void

    var body: some View {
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
