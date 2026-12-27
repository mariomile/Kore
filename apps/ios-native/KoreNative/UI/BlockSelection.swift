import UIKit

// Craft-style block handling, as the Kore iPhone app has it
// (editor/block-swipe.tsx, mobile/block-action-bar.tsx): swipe a block left
// (or hold it and let go) and it shows selected; the action bar takes the
// tab bar's place. Swipe right completes a task or nests the block under the
// one above. While blocks are selected the page stays still, the card alone
// marks a selected block, the keyboard stays down and a tap on a block adds
// it to the selection or drops it. A hold-and-drag (BlockDrag)
// carries every selected block at once.

/// One editor's block selection and its swipe.
@MainActor
final class BlockSelector: NSObject, UIGestureRecognizerDelegate {
    private(set) weak var view: NoteTextView?
    private(set) weak var editor: BlockEditing?
    /// On the daily pager a page at rest gives up its drags to the right.
    var isDaily = false

    /// With nobody typing and nothing selected, a drag to the right on a day
    /// goes to the day before; one to the left is the block's, as in any note.
    private var rightIsTheDayBefore: Bool { isDaily && !active && view?.isFirstResponder == false }

    /// The selected blocks' starts, top to bottom. No start lies inside
    /// another selected block: every start is one card and one count.
    private(set) var starts: [Int] = []
    /// The selected blocks, whole, as the last `refresh` read them.
    private var covered: [NSRange] = []
    /// The cards over them, by block start: only those near the screen.
    private var tints: [Int: Card] = [:]

    /// A card and its block's frame, before the seams with the cards beside it.
    private struct Card {
        let view: UIView
        let block: CGRect
    }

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
    private lazy var hold = BlockHold(self)

    var active: Bool { !starts.isEmpty }

    /// Whether the note takes typing at all, blocks selected or not.
    var editable = true { didSet { allowTyping() } }

    /// No caret, no keyboard and no text selection while blocks are selected.
    private func allowTyping() {
        guard let view else { return }
        let types = editable && !active
        if view.isEditable != types { view.isEditable = types }
        if view.isSelectable == active { view.isSelectable = !active }
    }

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
        if velocity.x > 0, rightIsTheDayBefore { return false }
        // A wide table or board in the note scrolls under the finger.
        if pan.startsOnSidewaysScroller { return false }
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
        // A drag that went left and came back past its start does nothing there.
        let dx = rightIsTheDayBefore ? min(0, g.translation(in: view).x) : g.translation(in: view).x
        switch g.state {
        case .began: begin(at: g.location(in: view), in: view)
        case .changed: follow(dx)
        case .ended: end(dx, commit: true)
        case .cancelled, .failed: end(0, commit: false)
        default: break
        }
    }

    private func begin(at point: CGPoint, in view: NoteTextView) {
        guard let line = blockLine(at: point), let editor else { return }
        let range = editor.blockRange(at: line.location)
        // The whole band's height, so a selected block's card slides away
        // entire: never its top and bottom edges left behind as strips.
        let rect = rect(of: range, in: view)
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
        let blocks = editor.blockRanges(at: starts)
        return starts.indices.first { NSLocationInRange(location, blocks[$0]) || starts[$0] == location }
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

    /// Adds the block at `location` (a swipe, a hold), the keyboard going
    /// down. It must not move the page: the block stays where the finger left
    /// it (Tauri's page keeps still too).
    func select(_ location: Int) {
        guard let view else { return }
        let start = editor?.wholeBlock(at: location)?.location
            ?? (view.textStorage.string as NSString).lineRange(for: NSRange(location: location, length: 0)).location
        guard index(of: start) == nil else { return }
        let typing = view.isFirstResponder
        if typing {
            hold.keep(start, in: view)
            _ = view.resignFirstResponder()
        }
        add(start)
        Haptics.impact(starts.count == 1 ? .medium : .light)
        refresh(keyboardLeaves: typing)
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
        guard active else { return nil }
        if index(of: range.location) == nil {
            add(range.location)
            Haptics.impact(.light)
            refresh()
        }
        return covered
    }

    func clear() {
        guard active else { return }
        starts = []
        refresh()
    }

    /// The text changed with nobody typing (a sync, another writer): the
    /// selection goes on with its blocks, and one that was rewritten leaves it.
    func textChanged(_ change: TextChange) {
        guard active else { return }
        starts = starts.filter { !NSLocationInRange($0, change.range) }.map(change.moved)
        refresh()
    }

    /// Redraws the cards and tells the bar what the selection allows.
    /// `keyboardLeaves`: the keyboard was just sent down, the block already held.
    func refresh(keyboardLeaves: Bool = false) {
        guard let view, let editor else { return }
        let length = view.textStorage.length
        let before = Set(covered.map(\.location))
        // A start inside another selected block is that block's: one card, one count.
        var kept: [(start: Int, block: NSRange)] = []
        let inText = Set(starts.filter { $0 < max(length, 1) }).sorted()
        for (start, block) in zip(inText, editor.blockRanges(at: inText)) {
            if let last = kept.last, NSLocationInRange(start, last.block) { continue }
            kept.append((start, block))
        }
        starts = kept.map(\.start)
        covered = kept.map(\.block)
        // A card that leaves fades out whole, as a new one fades in, and the
        // rings with the selection.
        let keep = Set(covered.map(\.location))
        var leaving: [UIView] = active ? [] : Array(marks.values)
        for (start, tint) in tints where !keep.contains(start) {
            leaving.append(tint.view)
            tints[start] = nil
        }
        allowTyping()
        // No line shows its Markdown as the caret's.
        if active { editor.hideCaretLine() }
        watch(active, view)
        let offset = view.contentOffset.y
        guard active else {
            let motion = narrow(false, in: view)
            send(motion, leaving: leaving, from: offset, in: view)
            BlockSelectionModel.shared.release(self)
            return
        }
        lastFirst = starts.first
        let motion = narrow(true, keyboardLeaves: keyboardLeaves, in: view)
        placeCards(in: view, arriving: keep.subtracting(before))
        placeMarks(in: view)
        send(motion, leaving: leaving, from: offset, in: view)
        BlockSelectionModel.shared.publish(state(in: view), from: self)
    }

    private func state(in view: NoteTextView) -> BlockSelectionModel.State {
        guard let editor else { return .init() }
        let text = view.textStorage.string as NSString
        let lines = starts.map { text.substring(with: text.lineRange(for: NSRange(location: $0, length: 0))) }
        let kind = Self.common(starts) { self.kind(at: $0, in: text) }
        let date = Self.common(lines) { line -> String? in
            guard let m = line.range(of: #"\[\[(\d{4}-\d{2}-\d{2})\]\]"#, options: .regularExpression) else { return nil }
            return String(line[m].dropFirst(2).dropLast(2))
        }
        let post = starts.count == 1 ? PostBlock.at(starts[0], in: text) : nil
        let width = { (line: String) in line.prefix { $0 == " " || $0 == "\t" }.count }
        // One item nests under the one above, words go into it; several blocks,
        // or words that hold items, move what has a level, whatever is among them.
        let item = starts.count == 1 && BlockModel.isItem(lines[0]) ? text.lineRange(for: NSRange(location: starts[0], length: 0)) : nil
        let canStep = { BlockOps.canStep(self.covered, by: $0, in: text, fences: editor.fences) }
        return .init(count: starts.count,
                     kind: kind,
                     canIndent: item.map { BlockModel.canIndent($0, in: text) } ?? canStep(1),
                     canOutdent: item.map { _ in width(lines[0]) > 0 } ?? canStep(-1),
                     canMoveUp: starts.first.map { editor.canMoveBlock(at: $0, up: true) } ?? false,
                     canMoveDown: starts.last.map { editor.canMoveBlock(at: $0, up: false) } ?? false,
                     isPage: starts.count == 1 && lines.first.map { EmbedSyntax.pageId($0.trimmingCharacters(in: .newlines)) != nil } == true,
                     hasPage: lines.contains { EmbedSyntax.pageId($0.trimmingCharacters(in: .newlines)) != nil },
                     isPost: post != nil,
                     hasWords: post.map { !PostBlock.words(of: $0, in: text).isEmpty } ?? false,
                     date: date)
    }

    /// What `value` reads in every one of `items`; nil as soon as two differ,
    /// so a long selection is not read to its end.
    private static func common<Item, Value: Equatable>(_ items: [Item], _ value: (Item) -> Value?) -> Value? {
        guard let first = items.first.flatMap(value) else { return nil }
        return items.dropFirst().allSatisfy { value($0) == first } ? first : nil
    }

    /// What the block starting at `start` is; nil for a table or another card.
    private func kind(at start: Int, in text: NSString) -> BlockKind? {
        let kind = BlockKind.of(text.substring(with: text.lineRange(for: NSRange(location: start, length: 0))))
        return kind == .callout || kind == .code || editor?.wholeBlock(at: start) == nil ? kind : nil
    }

    /// The text gives the rings their room on the right while blocks are
    /// selected, and takes it back after, the block under the finger held
    /// where it is. The page is in its new layout when this returns: what
    /// opens as the selection ends (the link lens over its word) measures it
    /// next. Gives back the lines' way there; nil when nothing is to move.
    private func narrow(_ on: Bool, keyboardLeaves: Bool = false, in view: NoteTextView) -> RewrapMotion? {
        guard on != narrowed else { return nil }
        narrowed = on
        // Held since before the keyboard moved, or from here: never by the
        // block of a selection that just ended.
        if !on { hold.catchUp() }
        if !keyboardLeaves, let start = anchor(in: view) { hold.keep(start, in: view) }
        var motion: RewrapMotion?
        UIView.performWithoutAnimation {
            if view.window != nil, !UIAccessibility.isReduceMotionEnabled {
                // The caret's line hid its Markdown just now: the lines leave
                // from where they are, not from a line still to be laid out.
                hold.land(view)
                motion = RewrapMotion(view, keepsLeaving: !keyboardLeaves)
            }
            view.selectionGutter = on ? Self.ringGutter : 0
            if !on { hold.giveRoomBack(view) }
            hold.land(view)
        }
        return motion
    }

    /// The block the page rewraps around: the first selected one, or what is
    /// read now when the page was scrolled away from it.
    private func anchor(in view: NoteTextView) -> Int? {
        guard let shown = view.textOnScreen(around: 0) else { return lastFirst }
        if let lastFirst, NSLocationInRange(lastFirst, shown) { return lastFirst }
        return view.place()?.offset
    }

    /// Sends the lines to their places, and fades out the cards and rings that
    /// go, where they stood on the screen: the page was at `offset` then.
    private func send(_ motion: RewrapMotion?, leaving: [UIView], from offset: CGFloat, in view: NoteTextView) {
        for piece in leaving {
            piece.frame.origin.y += view.contentOffset.y - offset
            // Gone for VoiceOver at once.
            piece.isAccessibilityElement = false
            piece.accessibilityIdentifier = nil
            let fade = UIViewPropertyAnimator(duration: Tokens.durationBase, timingParameters: Tokens.easeSwift)
            fade.addAnimations { piece.alpha = 0 }
            fade.addCompletion { _ in piece.removeFromSuperview() }
            fade.startAnimation()
        }
        motion?.run(still: leaving)
    }

    /// The page laid out again under the cards (its header, a line that
    /// wrapped anew, the type size): every card goes back on its block,
    /// never left where the block used to be.
    func relayout() {
        // Being narrowed, the page is not where it will be yet (`refresh` places them then).
        guard active, let view, !hold.isLanding else { return }
        placeCards(in: view)
        placeMarks(in: view)
    }

    /// Every card on its block, from a screen above to a screen below: a long
    /// note selected whole is laid out only where it is read. Two that meet
    /// keep a seam between them instead of overlapping: each card stays its
    /// own. A scroll (`anew` false) places only the missing ones: the rest
    /// move with the page. Those of the blocks `arriving` fade in.
    private func placeCards(in view: NoteTextView, anew: Bool = true, arriving: Set<Int> = []) {
        let reach = reach(in: view), length = view.textStorage.length
        var near: [(start: Int, frame: CGRect)] = []
        for block in covered.drop(while: { NSMaxRange($0) <= reach.start }) {
            // An edit under way may have cut the note shorter.
            guard block.location < max(length, 1) else { break }
            let held = anew ? nil : tints[block.location]?.block
            let frame = held ?? cardRect(of: NSIntersectionRange(block, NSRange(location: 0, length: length)), in: view)
            // Folded away it takes no room, as for the rings.
            guard Self.takesRoom(frame) else { continue }
            if frame.minY > reach.bottom { break }
            near.append((block.location, frame))
        }
        for ((start, block), frame) in zip(near, BlockCards.seamed(near.map(\.frame), gap: Tokens.space1)) {
            let tint = tints[start]?.view ?? addCard(fadesIn: arriving.contains(start), in: view)
            tints[start] = Card(view: tint, block: block)
            guard anew || tint.frame != frame else { continue }
            tint.frame = frame
            tint.layer.cornerRadius = Self.cardRadius(at: start, in: view)
        }
        let kept = Set(near.map(\.start))
        for (start, tint) in tints where !kept.contains(start) {
            tint.view.removeFromSuperview()
            tints[start] = nil
        }
    }

    /// Whether a card's `frame` holds any row, over the room around it.
    private static func takesRoom(_ frame: CGRect) -> Bool { frame.height > 2 * Tokens.space1 + 2 }

    /// A new card, over the text as Craft's: a block's own card (code, a
    /// callout, a table) sits inside it, never over it.
    private func addCard(fadesIn: Bool, in view: NoteTextView) -> UIView {
        let tint = UIView()
        tint.backgroundColor = Tokens.surfaceHover
        tint.layer.cornerCurve = .continuous
        tint.isUserInteractionEnabled = false
        tint.accessibilityIdentifier = "selected-block"
        // Under the rings, which may be there already when the page scrolls to it.
        if let ring = view.subviews.first(where: { $0 is BlockMark }) { view.insertSubview(tint, belowSubview: ring) } else { view.addSubview(tint) }
        if fadesIn {
            tint.alpha = 0
            let fade = UIViewPropertyAnimator(duration: Tokens.durationBase, timingParameters: Tokens.easeSwift)
            fade.addAnimations { tint.alpha = 1 }
            fade.isUserInteractionEnabled = true
            fade.startAnimation()
        }
        return tint
    }

    /// What cards and rings are placed for: the screen and one more on each
    /// side, in the page, and the paragraph at its top (the note's start above the text).
    private func reach(in view: NoteTextView) -> (start: Int, bottom: CGFloat) {
        let height = view.bounds.height, top = view.contentOffset.y - height - view.textContainerInset.top
        let bottom = view.contentOffset.y + 2 * height
        guard top > 0, let layout = view.textLayoutManager, let content = layout.textContentManager,
              let fragment = layout.textLayoutFragment(for: CGPoint(x: 0, y: top)) else { return (0, bottom) }
        return (content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location), bottom)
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
            // They fade out with the cards (`send`).
            marks = [:]
            return
        }
        guard scrollWatch == nil else { return }
        scrollWatch = view.observe(\.contentOffset, options: [.new]) { [weak self] view, _ in
            MainActor.assumeIsolated {
                guard let self, !self.hold.isLanding else { return }
                self.placeCards(in: view, anew: false)
                self.placeMarks(in: view, anew: false)
            }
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
        let reach = reach(in: view), bottom = reach.bottom
        var location = reach.start
        let front = BlockModel.frontmatter(text).map(NSMaxRange) ?? 0
        let selected = covered.drop { NSMaxRange($0) <= reach.start }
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
            guard Self.takesRoom(frame) else { continue }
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
        editor.leavePage(changedBy: edits)
        // A fence that comes or goes changes how every line after it reads.
        let isFence = edits.contains { $0.replacement.contains("```") || text.substring(with: $0.range).contains("```") }
        for edit in edits.reversed() {
            if isFence { view.onFullEdit?() }
            view.edit(edit.range, edit.replacement)
        }
        starts = Self.starts(starts, after: edits, in: view.textStorage.string as NSString)
        if kind == .numbered { renumber(in: view, after: .moved) }
        editor.blocksEdited()
        refresh()
    }

    /// The numbered lists the selected blocks are in count by position again.
    private func renumber(in view: NoteTextView, after change: BlockOps.ListChange) {
        let edits: [BlockOps.Edit] = BlockOps.renumbered(around: starts, after: change, in: view.textStorage.string as NSString).map { ($0.range, $0.number) }
        guard let whole = BlockOps.merged(edits, in: view.textStorage.string as NSString) else { return }
        view.edit(whole.range, whole.replacement)
        starts = BlockOps.moved(starts, by: edits)
    }

    /// The selected blocks once `edits` are in `text`: one outside them moves
    /// by what the edits above it added or took, one inside gives way to the
    /// blocks written in its place.
    private static func starts(_ starts: [Int], after edits: [BlockOps.Edit], in text: NSString) -> [Int] {
        // A marker's edit may replace nothing, right where its block starts.
        let isIn = { (start: Int, edit: BlockOps.Edit) in start >= edit.range.location && start < max(edit.range.location + 1, NSMaxRange(edit.range)) }
        let moved = BlockOps.moved(starts.filter { start in !edits.contains { isIn(start, $0) } }, by: edits)
        var gained = 0
        let fences = BlockModel.fences(in: text)
        let written = edits.flatMap { edit -> [Int] in
            let range = NSRange(location: edit.range.location + gained, length: max(1, (edit.replacement as NSString).length))
            gained += BlockOps.gain(edit)
            // What moved along under a selected block is no selection of its own.
            guard starts.contains(where: { isIn($0, edit) }) else { return [] }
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
        let date = CivilDay(day).stored
        eachBlock { start in
            if staysAsIs(start) { return }
            let text = view.textStorage.string as NSString
            let edit = BlockOps.dated(text.lineRange(for: NSRange(location: start, length: 0)), day: date, in: text)
            view.edit(edit.range, edit.replacement)
        }
        Haptics.notify(.success)
    }

    func indent(_ step: Int) {
        guard let view, let editor else { return }
        let text = view.textStorage.string as NSString, unit = BlockModel.indentUnit(text)
        // What a title folded shut hides goes with it, and is picked no more than before.
        let shut = editor.shut
        let (moving, edits, _) = BlockOps.steps(of: covered.map { BlockOps.reach($0, shut: shut) }, by: step, unit: unit, in: text, fences: editor.fences)
        let picked = moving.map(\.location).filter { start in !shut.contains { $0.location < start && start < NSMaxRange($0) } }
        guard let whole = BlockOps.merged(edits, in: text) else { return }
        view.keepingPlace {
            view.edit(whole.range, whole.replacement)
            // Items that nested under selected words are in their block: they
            // are picked again, for when they come out of it. So is all that
            // came out with a block: a step in puts everything back.
            starts = BlockOps.moved(Set(starts + picked).sorted(), by: edits)
            renumber(in: view, after: .shifted)
            editor.blocksEdited()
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

    func copyBlocks() {
        guard let view, let editor else { return }
        let text = view.textStorage.string as NSString
        RichText.copy(BlockOps.markdown(of: starts.map { editor.blockRange(at: $0) }, in: text))
        Haptics.notify(.success)
    }

    func remove() {
        guard let view, let editor else { return }
        let text = view.textStorage.string as NSString
        let edits = PostBlock.removals(of: starts.map { editor.blockRange(at: $0) }, in: text)
        starts = []
        for edit in edits.reversed() { view.edit(edit.range, edit.replacement) }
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

    /// Turn into: Page, one for all the selected blocks. A table or a code
    /// block can go in one, but is none by itself.
    func makePage() {
        guard let editor, let start = starts.first, starts.count > 1 || !staysAsIs(start) else { return }
        let blocks = editor.blockRanges(at: starts)
        clear()
        editor.makePage(of: blocks)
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
        if let front = BlockModel.frontmatter(text).map(NSMaxRange), line.location < front { return nil }
        return line
    }

    /// A selected block's card: its rows, from one inset left of the text
    /// column to one inset from the page's right edge, its ring inside.
    func cardRect(of range: NSRange, in view: UITextView) -> CGRect {
        let band = rect(of: range, in: view)
        let left = view.textContainerInset.left + view.textContainer.lineFragmentPadding - Tokens.space2
        let right = view.bounds.width - Tokens.space2
        return CGRect(x: left, y: band.minY, width: right - left, height: band.height)
    }

    /// Where the block at `start` begins, in the window.
    func top(of start: Int, in view: UITextView) -> CGFloat {
        view.convert(rect(of: NSRange(location: start, length: 0), in: view), to: nil).minY
    }

    /// The rows `range` shows and a little room around them: from its first
    /// line's top to its last line's bottom, centred on the letters, or
    /// around the whole card a block draws.
    func rect(of range: NSRange, in view: UITextView) -> CGRect {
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
        // A closed page is all on its title's line.
        } else if let row = head as? MarkerFragment, row.page?.closed == true, let card = row.blockFrame {
            return CGRect(x: 0, y: top + card.minY - Tokens.space1, width: view.bounds.width, height: card.height + 2 * Tokens.space1)
        // A card (an embedded note) is drawn in room reserved above its line.
        } else if range.location >= text.length || view.textStorage.attribute(.koreBlock, at: range.location, effectiveRange: nil) == nil,
           let line = head.ownLines.first {
            top += line.typographicBounds.minY + (line.lettersDrop ?? 0)
        }
        // Never the empty line TextKit hangs on a note's last paragraph.
        let end: CGFloat
        if let card = part(lastOffset), card.filled, card.last, let row = tail as? MarkerFragment {
            end = row.cardHeight(card)
            below = Tokens.space2
        } else if let card = part(lastOffset), card.grid, card.last, let row = tail as? MarkerFragment {
            end = row.cardHeight(card) - Tokens.space2
        } else {
            end = tail.ownLines.last.map { $0.typographicBounds.maxY + ($0.lettersDrop ?? 0) } ?? tail.layoutFragmentFrame.height
        }
        let bottom = max(tail.layoutFragmentFrame.minY + end + inset, top)
        return CGRect(x: 0, y: top - above, width: view.bounds.width, height: bottom - top + above + below)
    }
}

extension NSTextLineFragment {
    /// How far the letters sit below the middle of the line's box: a set line
    /// height puts the extra room above them. Nil without letters, or in a
    /// line as tall as the picture it holds.
    var lettersDrop: CGFloat? {
        var font: UIFont?
        attributedString.enumerateAttribute(.font, in: characterRange) { value, _, _ in
            if let value = value as? UIFont, value.pointSize > font?.pointSize ?? 1 { font = value }
        }
        let bounds = typographicBounds
        guard let font, bounds.height < 2 * font.lineHeight else { return nil }
        return glyphOrigin.y - (font.ascender + font.descender) / 2 - bounds.height / 2
    }

    /// The middle of the letters, in the fragment's coordinates: where what
    /// follows the last word is centred. The box's own middle is above them.
    var lettersMidY: CGFloat { typographicBounds.midY + (lettersDrop ?? 0) }
}
