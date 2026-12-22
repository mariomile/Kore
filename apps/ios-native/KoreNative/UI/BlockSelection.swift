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
    case heading(Int), text, quote, task, bullet, numbered, callout, code

    /// The marker its line gets; nil for the kinds that take the blocks
    /// together (`BlockOps.numbered`, `callouts`, `fenced`).
    var prefix: String? {
        switch self {
        case .heading(let level): String(repeating: "#", count: level) + " "
        case .text: ""
        case .quote: "> "
        case .task: "- [ ] "
        case .bullet: "- "
        case .numbered, .callout, .code: nil
        }
    }

    /// One of a list's kinds: it keeps its depth and can nest.
    var isItem: Bool { [.task, .bullet, .numbered].contains(self) }

    static func of(_ line: String) -> BlockKind {
        let rest = line.drop { $0 == " " || $0 == "\t" }
        if rest.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) != nil { return .task }
        if rest.range(of: #"^[-*+] "#, options: .regularExpression) != nil { return .bullet }
        if rest.range(of: #"^\d+\. "#, options: .regularExpression) != nil { return .numbered }
        if let hashes = rest.range(of: #"^#{1,6}(?= )"#, options: .regularExpression) { return .heading(rest[hashes].count) }
        if rest.hasPrefix("```"), !EmbedSyntax.isCardFence(rest.trimmingCharacters(in: .newlines)) { return .code }
        if rest.hasPrefix(">") { return EditorSyntax.isCalloutHead(line) ? .callout : .quote }
        return .text
    }
}

/// The editing a selection needs from the note's editor.
@MainActor protocol BlockEditing: AnyObject {
    /// The block starting on the line at `location`: that line and the deeper lines under it.
    func blockRange(at location: Int) -> NSRange
    /// The table, code block, post card or callout `location` is anywhere in.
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
    /// Opens the words of the X post at `start` for editing, in its card.
    func editWords(at start: Int)
}

/// "The editor with selected blocks", for the action bar (block-selection-store.ts).
/// The daily pager keeps several editors alive; a new selection in one drops the other's.
@MainActor
@Observable
final class BlockSelectionModel {
    static let shared = BlockSelectionModel()

    struct State: Equatable {
        var count = 0
        /// The shared kind, nil when the selection mixes kinds or is none of
        /// them (a table, a post card, a diagram).
        var kind: BlockKind?
        var canIndent = false
        var canOutdent = false
        var canMoveUp = false
        var canMoveDown = false
        /// The only selected block is a page (it opens; any other zooms).
        var isPage = false
        var hasPage = false
        /// The only selected block is a saved X post, and whether it has words.
        var isPost = false
        var hasWords = false
        /// The date every selected block carries (`YYYY-MM-DD`), else nil.
        var date: String?
    }

    private(set) var state = State()
    var active: Bool { state.count > 0 }
    /// The sheet open over the selection (Turn into, Move, Date, More), from
    /// the bar or the block's hold menu; `BlockActionSheets` presents it. It
    /// ends with the selection, so the next one never opens on a sheet.
    var sheet: BlockActionBar.Sheet?
    @ObservationIgnored private(set) weak var owner: BlockSelector?

    func publish(_ state: State, from selector: BlockSelector) {
        if let owner, owner !== selector { owner.clear() }
        owner = state.count > 0 ? selector : nil
        if owner == nil { sheet = nil }
        withAnimation(.smooth(duration: 0.3)) { self.state = state }
    }

    func release(_ selector: BlockSelector) {
        guard owner === selector else { return }
        owner = nil
        sheet = nil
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
        if let box = lineText.range(of: #"^\s*[-*+] \#(TaskMarks.box) "#, options: .regularExpression) {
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
        // A finger scrolling the page wins: the hold never pulls it back.
        guard let view, let held, CACurrentMediaTime() < holdUntil, !view.isDragging, !view.isDecelerating else {
            holdLink?.invalidate()
            holdLink = nil
            held = nil
            return
        }
        let now = view.convert(bandRect(of: NSRange(location: held.start, length: 0), in: view), to: nil).minY
        let delta = now - held.anchor
        guard abs(delta) > 0.25 else { return }
        // Never above the page's top: a block near it moves with the lines above.
        let top = -view.adjustedContentInset.top
        var y = max(view.contentOffset.y + delta, top)
        let most = view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
        if y > most {
            // Room below grows only for a selection: one that just ended
            // settles within the page it has.
            if active {
                heldInset += y - most
                view.contentInset.bottom += y - most
            } else {
                y = max(most, top)
            }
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
        let kinds = Set(starts.map { kind(at: $0, in: text) })
        let dates = Set(lines.map { line -> String? in
            guard let m = line.range(of: #"\[\[(\d{4}-\d{2}-\d{2})\]\]"#, options: .regularExpression) else { return nil }
            return String(line[m].dropFirst(2).dropLast(2))
        })
        let post = starts.count == 1 ? PostBlock.at(starts[0], in: text) : nil
        let width = { (line: String) in line.prefix { $0 == " " || $0 == "\t" }.count }
        let canIndent = starts.allSatisfy { start in
            let line = text.substring(with: text.lineRange(for: NSRange(location: start, length: 0)))
            guard BlockKind.of(line).isItem, start > 0 else { return false }
            let above = text.substring(with: text.lineRange(for: NSRange(location: start - 1, length: 0)))
            return BlockKind.of(above).isItem && width(above) >= width(line)
        }
        return .init(count: starts.count,
                     kind: kinds.count == 1 ? kinds.first ?? nil : nil,
                     canIndent: canIndent,
                     canOutdent: lines.contains { width($0) > 0 },
                     canMoveUp: starts.first.map { editor.canMoveBlock(at: $0, up: true) } ?? false,
                     canMoveDown: starts.last.map { editor.canMoveBlock(at: $0, up: false) } ?? false,
                     isPage: starts.count == 1 && lines.first.map { EmbedSyntax.pageId($0.trimmingCharacters(in: .newlines)) != nil } == true,
                     hasPage: lines.contains { EmbedSyntax.pageId($0.trimmingCharacters(in: .newlines)) != nil },
                     isPost: post != nil,
                     hasWords: post.map { !PostBlock.words(of: $0, in: text).isEmpty } ?? false,
                     date: dates.count == 1 ? dates.first ?? nil : nil)
    }

    /// What the block starting at `start` is; nil for a table or another card.
    private func kind(at start: Int, in text: NSString) -> BlockKind? {
        let kind = BlockKind.of(text.substring(with: text.lineRange(for: NSRange(location: start, length: 0))))
        return kind == .callout || kind == .code || editor?.wholeBlock(at: start) == nil ? kind : nil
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
            // Settled at once, not a frame later: what opens as the selection
            // ends (the link lens over its word) measures the page now.
            UIView.performWithoutAnimation { self.holdStep() }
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
        let frames = BlockCards.seamed(tints.map { cardRect(of: editor.blockRange(at: $0.tag - 1), in: view) }, gap: Tokens.space1)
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
              let card = view.textStorage.attribute(.koreCard, at: start, effectiveRange: nil) as? CardPart, card.filled else { return Tokens.radiusXl }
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

    /// What a table, a code block or a callout says: its cells, its code, its words.
    private static func spoken(_ block: String) -> String {
        if block.hasPrefix(">") {
            let text = block as NSString
            return "Callout: " + RichText.plain(BlockOps.turned(NSRange(location: 0, length: text.length), into: "", keepIndent: true, in: text).replacement)
        }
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
    /// table, a code block or a callout: it is left alone, and says so.
    private func staysAsIs(_ start: Int) -> Bool {
        guard let view, let block = editor?.wholeBlock(at: start) else { return false }
        let isCallout = BlockKind.of((view.textStorage.string as NSString).substring(with: block)) == .callout
        IntentInbox.shared.notice = isCallout ? "A callout stays as it is." : Self.atomsStay
        return true
    }

    private static let atomsStay = "Tables and code blocks stay as they are."

    /// Turn into: `kind` for every selected block. What a block becomes stays
    /// selected: the callout around neighbours, the blocks a callout opens into.
    func setKind(_ kind: BlockKind) {
        guard let view, let editor else { return }
        let text = view.textStorage.string as NSString
        let blocks = starts.map { editor.blockRange(at: $0) }
        let edits: [BlockOps.Edit]
        switch kind {
        case .callout: edits = BlockOps.callouts(from: blocks, in: text)
        case .code: edits = BlockOps.fenced(from: blocks, in: text)
        case .numbered: edits = BlockOps.numbered(blocks, in: text)
        default:
            edits = starts.compactMap { start -> BlockOps.Edit? in
                switch self.kind(at: start, in: text) {
                case nil: nil
                // Code opens back into its lines as they are, so only as text.
                case .code: kind == .text ? editor.wholeBlock(at: start).map { BlockOps.unfenced($0, in: text) } : nil
                default: BlockOps.turned(NSRange(location: start, length: 0), into: kind.prefix ?? "", keepIndent: kind == .text || kind.isItem, in: text)
                }
            }
        }
        switch kind {
        case .callout, .code:
            if edits.isEmpty, state(in: view).kind != kind {
                IntentInbox.shared.notice = kind == .code ? "Blocks with a table, a page or code in them can't become code." : "Tables, code blocks and pages can't go in a callout."
            }
        default:
            let stays = { (now: BlockKind?) in now == nil || now == .code && kind != .text }
            if starts.contains(where: { stays(self.kind(at: $0, in: text)) }) { IntentInbox.shared.notice = Self.atomsStay }
        }
        // A fence that comes or goes changes how every line after it reads.
        let isFence = edits.contains { $0.replacement.contains("```") || text.substring(with: $0.range).contains("```") }
        for edit in edits.reversed() {
            if isFence { view.onFullEdit?() }
            view.edit(edit.range, edit.replacement, whole: isFence)
        }
        starts = Self.starts(starts, after: edits, in: view.textStorage.string as NSString)
        if kind == .numbered { renumber(in: view) }
        editor.blocksEdited()
        refresh()
    }

    /// The numbered lists the selected blocks are in count by position again.
    private func renumber(in view: NoteTextView) {
        let edits: [BlockOps.Edit] = BlockOps.renumbered(around: starts, in: view.textStorage.string as NSString).map { ($0.range, $0.number) }
        for edit in edits.reversed() { view.edit(edit.range, edit.replacement) }
        starts = starts.map { Self.moved($0, by: edits) }
    }

    /// `start` once `edits` are in: moved by what those above it added or took.
    private static func moved(_ start: Int, by edits: [BlockOps.Edit]) -> Int {
        start + edits.filter { $0.range.location < start }.map(gain).reduce(0, +)
    }

    private static func gain(_ edit: BlockOps.Edit) -> Int { (edit.replacement as NSString).length - edit.range.length }

    /// The selected blocks once `edits` are in `text`: one outside them moves
    /// by what the edits above it added or took, one inside gives way to the
    /// blocks written in its place.
    private static func starts(_ starts: [Int], after edits: [BlockOps.Edit], in text: NSString) -> [Int] {
        // A marker's edit may replace nothing, right where its block starts.
        let isIn = { (start: Int, edit: BlockOps.Edit) in start >= edit.range.location && start < max(edit.range.location + 1, NSMaxRange(edit.range)) }
        let moved = starts.filter { start in !edits.contains { isIn(start, $0) } }.map { Self.moved($0, by: edits) }
        var gained = 0
        let fences = BlockModel.fences(in: text)
        let written = edits.flatMap { edit -> [Int] in
            let range = NSRange(location: edit.range.location + gained, length: max(1, (edit.replacement as NSString).length))
            gained += gain(edit)
            let blocks = BlockModel.blocks(in: range, of: text) { line in
                BlockModel.isBlank(text.substring(with: line)) ? nil : BlockModel.block(at: line, in: text, fences: fences)
            }
            return blocks.isEmpty ? [min(range.location, text.length)] : blocks.map(\.location)
        }
        return (moved + written).sorted()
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

    /// Copy text, for the one selected post: what it says, not its Markdown card.
    func copyWords() {
        guard let view, let start = starts.first else { return }
        let text = view.textStorage.string as NSString
        guard let post = PostBlock.at(start, in: text) else { return }
        RichText.copy(PostBlock.words(of: post, in: text).map(\.text).joined(separator: "\n\n"))
        Haptics.notify(.success)
    }

    /// Edit text, for the one selected post.
    func editWords() {
        guard let editor, let start = starts.first else { return }
        clear()
        editor.editWords(at: start)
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

    /// A saved post's card as it is drawn.
    func postCard(_ post: PostBlock.Post) -> CGRect? {
        guard let view, post.range.location < view.textStorage.length,
              let card = view.textStorage.attribute(.koreCard, at: post.range.location, effectiveRange: nil) as? CardPart else { return nil }
        let rows = rect(of: post.item, in: view).insetBy(dx: 0, dy: Tokens.space2)
        let padding = view.textContainer.lineFragmentPadding
        return CGRect(x: view.textContainerInset.left + padding + card.inset, y: rows.minY,
                      width: view.textContainer.size.width - 2 * padding - card.inset, height: rows.height)
    }

    /// The rows `range` shows and a little room around them: from its first
    /// line's top to its last line's bottom, centred on the letters, or
    /// around the whole card a block draws.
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
        let part = { (offset: Int) in view.textStorage.attribute(.koreCard, at: offset, effectiveRange: nil) as? CardPart }
        var above = Tokens.space1, below = Tokens.space1
        // A callout or an X post sits on its own card: the selection's goes
        // around that one, the same inset on every side.
        if range.location < text.length, let card = part(range.location), card.filled, card.first {
            top += card.marginAbove
            above = Tokens.space2
        // A table's border stands a little outside its first and last rows' letters.
        } else if range.location < text.length, let card = part(range.location), card.grid, card.first {
            top += Tokens.space2
        // A card (a page, an embedded note) is drawn in room reserved above its line.
        } else if range.location >= text.length || view.textStorage.attribute(.koreBlock, at: range.location, effectiveRange: nil) == nil,
           let line = head.ownLines.first {
            top += line.typographicBounds.minY + Self.drop(line)
        }
        // Never the empty line TextKit hangs on a note's last paragraph.
        let end: CGFloat
        if let card = part(lastOffset), card.filled, card.last, let row = tail as? MarkerFragment {
            end = row.cardHeight(card)
            below = Tokens.space2
        } else if let card = part(lastOffset), card.grid, card.last, let row = tail as? MarkerFragment {
            end = row.cardHeight(card) - Tokens.space2
        } else {
            end = tail.ownLines.last.map { $0.typographicBounds.maxY + Self.drop($0) } ?? tail.layoutFragmentFrame.height
        }
        let bottom = max(tail.layoutFragmentFrame.minY + end + inset, top)
        return CGRect(x: 0, y: top - above, width: view.bounds.width, height: bottom - top + above + below)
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
