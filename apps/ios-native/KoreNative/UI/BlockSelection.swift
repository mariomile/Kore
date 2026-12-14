import SwiftUI
import UIKit

// Craft-style block handling, as the Kore iPhone app has it
// (editor/block-swipe.tsx, mobile/block-action-bar.tsx): swipe a block left
// and it follows the finger, ticks past the commit point and shows selected;
// the action bar takes the tab bar's place. Swipe right completes a task or
// nests the block under the one above. While blocks are selected the keyboard
// stays down and a tap on a block adds it to the selection or drops it.
// Reordering stays the hold-and-drag (BlockDrag).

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
    /// Moves the text at `range` (a branch) to the end of `note`.
    func moveBranch(_ range: NSRange, to note: NoteSummary)
    /// The text changed under the editor: restyle, save, refresh.
    func blocksEdited()
    func notes(matching query: String) -> [NoteSummary]
    /// Zooms the page into the block at `location` (a page opens).
    func zoomBlock(at location: Int)
    /// Turns the block at `location` into a page (a bullet ending in `^page-…`).
    func makePage(at location: Int)
    /// Asks the AI about the text of the blocks starting at `starts`.
    func askAI(blocks starts: [Int])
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

    /// The selected blocks' starts, top to bottom.
    private(set) var starts: [Int] = []
    private var tints: [UIView] = []
    private let pan = UIPanGestureRecognizer()

    // Swipe constants (block-swipe-gestures.ts).
    private static let commit: CGFloat = 44
    private static let uncommit: CGFloat = 32
    private static let followMax: CGFloat = 88
    private static let resistance: CGFloat = 0.3

    private var swipe: (range: NSRange, rect: CGRect, snapshot: UIView, cover: UIView, mark: SwipeMark, committed: Bool)?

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
        // The whole card's height, so a selected block's card slides away
        // entire: never its top and bottom edges left behind as strips.
        let rect = cardRect(of: range, in: view)
        guard let snapshot = view.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero) else { return }
        let cover = UIView(frame: rect)
        cover.backgroundColor = view.backgroundColor
        snapshot.frame = rect
        view.addSubview(cover)
        view.addSubview(snapshot)
        // A selected block's ring starts filled: the swipe takes it away.
        let mark = SwipeMark(selected: index(of: range.location) != nil)
        mark.center = CGPoint(x: rect.maxX, y: rect.minY + 4 + min(rect.height - 8, 44) / 2)
        view.addSubview(mark)
        swipe = (range, rect, snapshot, cover, mark, false)
    }

    private func follow(_ dx: CGFloat) {
        guard var current = swipe else { return }
        let travel = abs(dx)
        let shown = travel <= Self.commit ? travel : min(Self.followMax, Self.commit + (travel - Self.commit) * Self.resistance)
        current.snapshot.frame.origin.x = current.rect.minX + (dx < 0 ? -shown : shown)
        let committed = current.committed ? travel > Self.uncommit : travel >= Self.commit
        // Only a selecting swipe (to the left) uncovers the ring.
        current.mark.update(travel: dx < 0 ? shown : 0, committed: dx < 0 && committed, at: current.rect.maxX)
        if committed != current.committed {
            Haptics.impact(committed ? .medium : .light)
            current.committed = committed
        }
        swipe = current
    }

    private func end(_ dx: CGFloat, commit: Bool) {
        guard let current = swipe else { return }
        swipe = nil
        let selecting = commit && current.committed && dx < 0
        UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0) {
            current.snapshot.frame = current.rect
            current.mark.alpha = 0
        } completion: { _ in
            current.snapshot.removeFromSuperview()
            current.cover.removeFromSuperview()
            current.mark.removeFromSuperview()
            // Once the block is back in place, so its card shows whole at
            // once: never as strips around a sliding copy of the line.
            if selecting { self.swiped(current.range.location) }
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
            let done = text.substring(with: mark) != " "
            view.edit(mark, done ? " " : "x")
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

    /// Adds the block at `location` (a swipe), the keyboard going down.
    func select(_ location: Int) {
        guard let view else { return }
        let start = (view.textStorage.string as NSString).lineRange(for: NSRange(location: location, length: 0)).location
        guard !starts.contains(start) else { return }
        if view.isFirstResponder {
            // The keyboard going down must not move the page: the block stays
            // where the finger left it (Tauri's page keeps still too).
            let anchor = view.convert(cardRect(of: NSRange(location: start, length: 0), in: view), to: nil).minY
            _ = view.resignFirstResponder()
            hold(start, at: anchor)
        }
        starts.append(start)
        starts.sort()
        Haptics.impact(starts.count == 1 ? .medium : .light)
        refresh()
    }

    /// A tap while selecting: a selected block leaves, another block joins
    /// (as on Tauri), and a tap off the blocks clears them all, as Done does.
    func toggle(at point: CGPoint) {
        // The margins beside the text column are blank page too.
        let inColumn = view.map { point.x >= $0.textContainerInset.left - Tokens.space2 && point.x <= $0.bounds.width - $0.textContainerInset.right + Tokens.space2 } ?? false
        guard inColumn, let line = blockLine(at: point) else {
            Haptics.selection()
            clear()
            return
        }
        if let index = index(of: line.location) {
            starts.remove(at: index)
            Haptics.selection()
        } else {
            starts.append(line.location)
            starts.sort()
            Haptics.impact(.light)
        }
        refresh()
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
        let now = view.convert(cardRect(of: NSRange(location: held.start, length: 0), in: view), to: nil).minY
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

    /// Redraws the tints and tells the bar what the selection allows.
    func refresh() {
        guard let view, let editor else { return }
        let length = view.textStorage.length
        starts = starts.filter { $0 < max(length, 1) }
        let shown = Set(tints.map(\.tag))
        let kept = Set(starts.map { $0 + 1 })
        // A card that leaves fades out whole, as a new one fades in.
        for tint in tints {
            guard !kept.contains(tint.tag) else { tint.removeFromSuperview(); continue }
            let fade = UIViewPropertyAnimator(duration: Tokens.durationBase, timingParameters: Tokens.easeSwift)
            fade.addAnimations { tint.alpha = 0 }
            fade.addCompletion { _ in tint.removeFromSuperview() }
            fade.startAnimation()
        }
        tints = []
        // No caret, no keyboard and no text selection while blocks are selected.
        view.isEditable = !active
        view.isSelectable = !active
        guard active else {
            if heldInset > 0 {
                view.contentInset.bottom -= heldInset
                heldInset = 0
            }
            BlockSelectionModel.shared.release(self)
            return
        }
        for start in starts {
            let tint = UIView(frame: cardRect(of: editor.blockRange(at: start), in: view).insetBy(dx: Tokens.space2, dy: 0))
            tint.backgroundColor = Tokens.accentSoft
            tint.layer.cornerRadius = 10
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

    /// Moves the first selected block, with its children (a heading with its
    /// section), to the end of `note`.
    func moveToNote(_ note: NoteSummary) {
        guard let view, let editor, let first = starts.first else { return }
        var range = editor.blockRange(at: first)
        let text = view.textStorage.string as NSString
        let head = text.substring(with: text.lineRange(for: NSRange(location: first, length: 0)))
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
        starts = []
        refresh()
        editor.moveBranch(range, to: note)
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

    /// The rows `range` covers, the text column's full width.
    /// The band a selected block's card fills, full width: the swipe's
    /// copy and cover use it whole, the card insets it at the sides.
    private func cardRect(of range: NSRange, in view: UITextView) -> CGRect {
        rect(of: range, in: view).insetBy(dx: 0, dy: -2)
    }

    private func rect(of range: NSRange, in view: UITextView) -> CGRect {
        let start = view.position(from: view.beginningOfDocument, offset: range.location) ?? view.beginningOfDocument
        var endOffset = NSMaxRange(range)
        let text = view.textStorage.string as NSString
        if endOffset > range.location, endOffset <= text.length, text.substring(with: NSRange(location: endOffset - 1, length: 1)) == "\n" { endOffset -= 1 }
        let end = view.position(from: view.beginningOfDocument, offset: endOffset) ?? start
        var top = view.caretRect(for: start).minY
        // A card (a page, an embedded note) is drawn in room reserved above its line.
        if range.location < text.length, view.textStorage.attribute(.koreBlock, at: range.location, effectiveRange: nil) != nil,
           let style = view.textStorage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle {
            top -= style.paragraphSpacingBefore
        }
        let bottom = max(view.caretRect(for: end).maxY, top + 20)
        return CGRect(x: 0, y: top - 2, width: view.bounds.width, height: bottom - top + 4)
    }
}

// MARK: - The swipe mark

/// The ring a selecting swipe uncovers beside its block (block-swipe-mark.ts):
/// empty, it fills with the accent and a check at the commit point; on a
/// selected block it starts filled and empties there.
private final class SwipeMark: UIView {
    private let selected: Bool
    private let check = UIImageView(image: UIImage(named: KoreIcon.asset("Check", size: 14))?.withRenderingMode(.alwaysTemplate))
    private var shownFilled: Bool?

    /// Travel before the ring shows; its size at first showing.
    private static let showFrom: CGFloat = 8
    private static let minScale: CGFloat = 0.6
    private static let commit: CGFloat = 44

    init(selected: Bool) {
        self.selected = selected
        super.init(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        layer.cornerRadius = 12
        isUserInteractionEnabled = false
        alpha = 0
        check.tintColor = Tokens.textOnAccent
        check.frame = bounds.insetBy(dx: 5, dy: 5)
        addSubview(check)
        accessibilityIdentifier = "swipe-mark"
        paint(filled: selected, animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Centred in the strip the block uncovered at the right edge `edge`.
    func update(travel: CGFloat, committed: Bool, at edge: CGFloat) {
        let progress = min(1, max(0, (travel - Self.showFrom) / (Self.commit - Self.showFrom)))
        center.x = edge - travel / 2
        alpha = progress
        let scale = Self.minScale + (1 - Self.minScale) * (committed ? 1 : progress)
        transform = CGAffineTransform(scaleX: scale, y: scale)
        paint(filled: selected != committed, animated: true)
    }

    private func paint(filled: Bool, animated: Bool) {
        guard filled != shownFilled else { return }
        shownFilled = filled
        let apply = {
            self.backgroundColor = filled ? Tokens.accentFill : .clear
            self.layer.borderWidth = filled ? 0 : 2
            self.layer.borderColor = Tokens.textMuted.resolvedColor(with: self.traitCollection).cgColor
            self.check.alpha = filled ? 1 : 0
        }
        guard animated else { apply(); return }
        let animator = UIViewPropertyAnimator(duration: Tokens.durationFast, timingParameters: Tokens.easeSwift)
        animator.addAnimations(apply)
        animator.startAnimation()
    }
}

// MARK: - The action bar

/// Takes the tab bar's place while blocks are selected: the verbs in the wide
/// capsule, Done where the "+" sits (mobile/block-action-bar.tsx).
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
        GlassEffectContainer(spacing: Tokens.space4) {
            HStack(spacing: Tokens.space3) {
                HStack(spacing: 0) {
                    button("Turn into", icon: "Replace") { sheet = .turn }
                    button("Date", icon: "CalendarClock", disabled: state.hasPage) { sheet = .date }
                    button("Move", icon: "FolderMove", disabled: state.count != 1) { sheet = .move }
                    button(state.isPage ? "Open" : "Zoom", icon: state.isPage ? "Note" : "Locate", disabled: state.count != 1) { model.owner?.zoom() }
                    button("Ask AI", icon: "Sparkles") { model.owner?.askAI() }
                    button("Delete", icon: "Trash", danger: true) { model.owner?.remove() }
                }
                .padding(Tokens.space1)
                .glassEffect(.regular.interactive(), in: .capsule)

                Button { model.owner?.clear() } label: {
                    KoreIcon(name: "Check", size: 18)
                        .foregroundStyle(Color(token: Tokens.textOnAccent))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color(token: Tokens.accentFill)))
                        .frame(width: 48, height: 48)
                        .overlay(alignment: .topTrailing) {
                            if state.count > 1 {
                                Text("\(state.count)")
                                    .font(.inter(11, .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Color(token: Tokens.surface))
                                    .padding(.horizontal, 5)
                                    .frame(minWidth: 20, minHeight: 20)
                                    .background(Capsule().fill(Color(token: Tokens.text)))
                                    .offset(x: 2, y: -2)
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle())
                .padding(Tokens.space1)
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityLabel(state.count == 1 ? "Done, 1 block selected" : "Done, \(state.count) blocks selected")
            }
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.bottom, Tokens.space1)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .turn: TurnIntoSheet(model: model)
            case .date: BlockDateSheet(model: model)
            case .move: MoveBlockSheet(notes: { model.owner?.notes(matching: $0) ?? [] }, pick: { model.owner?.moveToNote($0) })
            }
        }
    }

    private func button(_ title: String, icon: String, disabled: Bool = false, danger: Bool = false, action: @escaping () -> Void) -> some View {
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
