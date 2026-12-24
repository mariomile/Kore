import UIKit

/// Moving blocks by hold-and-drag, the Kore iPhone way: no drop line. The
/// held block lifts under the finger with a soft shadow, and the lines around
/// it make room with a spring as it passes. A block is one line, a list item
/// with the indented lines under it, or a whole code fence; the frontmatter
/// never moves. While reading, hold anywhere on a line; while typing, hold in
/// the left margin, so a press in the text still moves the caret.
///
/// The lines on screen are drawn as snapshots over a cover while the finger
/// moves; the text itself changes once, on drop, and saves like any edit.
final class BlockDrag: NSObject, UIGestureRecognizerDelegate {
    private struct Unit {
        var range: NSRange
        /// Where it sits in the text view at rest, full width.
        var rect: CGRect
        var snapshot: UIView?
    }

    private weak var view: UITextView?
    private let onMoved: () -> Void
    private let press = UILongPressGestureRecognizer()
    /// A block is held or being dragged: pull to search and the page's
    /// other pulls stay out of it.
    private(set) static var holding = false
    /// Points a hold leaves alone (a link's own menu).
    var skip: ((CGPoint) -> Bool)?
    /// Points whose block lifts wherever it is held, also while typing.
    var liftsAnywhere: ((CGPoint) -> Bool)?
    /// Takes off what a finger or a selection draws over the blocks, before
    /// their pictures are taken; true when there was something.
    var clearForLift: (() -> Bool)?
    /// The lifted block is back on the page.
    var didLand: (() -> Void)?
    /// The selected blocks a hold on `range` carries, the held one among
    /// them, in text order; nil when nothing is selected and it moves alone.
    var group: ((NSRange) -> [NSRange]?)?
    /// The carried blocks landed: their new starts, top to bottom.
    var groupMoved: (([Int]) -> Void)?
    /// A hold let go where it started: the held block's start.
    var heldStill: ((Int) -> Void)?
    /// The block's menu, for a hold that rests (`BlockHoldMenu`); a move sends it away.
    var holdMenu: BlockHoldMenu?

    /// The movable lines on screen, top to bottom, the held one included.
    private var units: [Unit] = []
    private var held = 0
    /// Where the held block would land among the others.
    private var slot = 0
    private var startSlot = 0
    /// The selected blocks moving with the held one (all of them, wherever
    /// they are in the note), and the units on screen that ride under its card.
    private var carried: [NSRange] = []
    private var riders: Set<Int> = []
    private var travel: CGFloat = 0
    private var liftY: CGFloat = 0
    private var liftX: CGFloat = 0
    private var grab: CGFloat = 0
    private var lifted: UIView?
    private var cover: UIView?
    private var tint: UIColor?
    /// The held block is on Daily: it may leave the page for a day
    /// on the week strip (`DayDrop`).
    private var toDay = false
    /// The card has left the text for the strip, riding in the window.
    private var overStrip = false
    /// The finger's offset from the card's centre while over the strip.
    private var grabPoint: CGPoint = .zero
    /// Held near the top or bottom of the page, it scrolls on its own:
    /// the finger's height on screen, and the frame clock that scrolls.
    private var fingerOnScreen: CGFloat?
    private var edgeScroll: CADisplayLink?
    /// How close to the page's edge the scroll starts, and its top speed per frame.
    private static let edgeZone: CGFloat = 56
    private static let edgeSpeed: CGFloat = 14

    init(view: UITextView, onMoved: @escaping () -> Void) {
        self.view = view
        self.onMoved = onMoved
        super.init()
        press.minimumPressDuration = 0.35
        press.delegate = self
        press.addTarget(self, action: #selector(pressed(_:)))
        view.addGestureRecognizer(press)
        // A held selection would otherwise start a system text drag.
        view.textDragInteraction?.isEnabled = false
    }

    // MARK: Gesture

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let view else { return false }
        let point = g.location(in: view)
        if view.isFirstResponder, point.x > view.textContainerInset.left + 20, liftsAnywhere?(point) != true { return false }
        // A hold on a link previews its note or asks how it reads (LinkLookMenu), never lifts its block.
        if skip?(point) == true { return false }
        return collect(at: point, in: view)
    }

    /// The text view's own long presses (loupe, selection) wait for this one.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UILongPressGestureRecognizer && other.view === view && other !== press
    }

    @objc private func pressed(_ g: UILongPressGestureRecognizer) {
        guard let view else { return }
        track(g.state, at: g.location(in: view))
    }

    /// Lifts the block under `point` as a hold there does, with no finger
    /// (how tests hold a block); false when there is nothing to move.
    func begin(at point: CGPoint) -> Bool {
        guard let view, collect(at: point, in: view) else { return false }
        track(.began, at: point)
        return true
    }

    /// The carry, one finger step at a time.
    func track(_ state: UIGestureRecognizer.State, at point: CGPoint) {
        guard let view else { return }
        let y = point.y
        switch state {
        case .began: Self.holding = true; liftX = point.x; lift(at: y, in: view)
        case .changed:
            if strip(point, in: view) {
                // Headed for a day: a carry, never the block's menu.
                stopEdgeScroll()
                travel = max(travel, Tokens.space2)
                holdMenu?.cancel()
            } else {
                travel = max(travel, abs(point.x - liftX))
                follow(y)
                // A finger at rest near an edge holds for the menu: only a carry scrolls the page.
                if travel >= Tokens.space2 { edgeScrollIfNeeded(finger: y, in: view) }
            }
        case .ended:
            Self.holding = false
            let still = lifted != nil && !overStrip && travel < Tokens.space2 && carried.isEmpty
            if still {
                // Selected now, once, not when the card has settled: the menu
                // takes taps from this moment and may move or delete the block.
                heldStill?(units[held].range.location)
                holdMenu?.settle()
            } else {
                holdMenu?.cancel()
            }
            if overStrip { land(in: view) } else { drop(in: view, commit: !still) }
        case .cancelled, .failed:
            Self.holding = false
            holdMenu?.cancel()
            if overStrip { leaveStrip(in: view) }
            drop(in: view, commit: false)
        default: break
        }
    }

    // MARK: Lines on screen

    /// Gathers the visible movable lines and the block under `point`; false
    /// when there is nothing there to move.
    private func collect(at point: CGPoint, in view: UITextView) -> Bool {
        guard let layout = view.textLayoutManager, let content = layout.textContentManager else { return false }
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return false }
        let protected = BlockModel.protectedRanges(text)
        let visible = CGRect(origin: view.contentOffset, size: view.bounds.size)
        let inset = view.textContainerInset
        let start = content.documentRange.location

        var lines: [Unit] = []
        let viewport = layout.textViewportLayoutController.viewportRange ?? content.documentRange
        layout.enumerateTextLayoutFragments(from: viewport.location, options: [.ensuresLayout]) { fragment in
            let r = fragment.rangeInElement
            let location = content.offset(from: start, to: r.location)
            let length = content.offset(from: r.location, to: r.endLocation)
            let frame = fragment.layoutFragmentFrame
            let rect = CGRect(x: 0, y: frame.minY + inset.top, width: view.bounds.width, height: frame.height)
            if length > 0, rect.intersects(visible) {
                lines.append(Unit(range: NSRange(location: location, length: length), rect: rect))
            }
            return rect.minY < visible.maxY
        }

        var units = Self.whole(lines, in: text, protected)
        guard let index = units.firstIndex(where: { $0.rect.minY <= point.y && point.y < $0.rect.maxY }) else { return false }
        let heldText = text.substring(with: units[index].range)
        guard !heldText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

        // The block takes the lines under it along (BlockModel): an item its
        // children, blank lines between them too.
        let block = BlockModel.block(at: text.lineRange(for: NSRange(location: units[index].range.location, length: 0)),
                                     in: text, fences: protected.fences)
        var end = index + 1
        while end < units.count, units[end].range.location < NSMaxRange(block) { end += 1 }
        // A block running on below the screen can't move as a whole.
        if NSMaxRange(units[end - 1].range) < NSMaxRange(block) { return false }
        if end > index + 1 {
            let merged = Unit(range: NSUnionRange(units[index].range, units[end - 1].range),
                              rect: units[index].rect.union(units[end - 1].rect))
            units.replaceSubrange(index..<end, with: [merged])
        }
        self.units = units
        held = index
        slot = index
        return true
    }

    /// A list item takes the depth of where it lands, as Tauri's block move
    /// (block-move.test.ts, "nests an item dropped among another item's
    /// children"): set before a list item it becomes that item's sibling;
    /// among lines that are no list it stands at the margin. Its own
    /// children keep their depth under it.
    static func reindented(_ piece: String, next: String?, previous: String?) -> String {
        guard listIndent(piece) != nil else { return piece }
        let lead = { (line: String) in String(line.prefix { $0 == " " || $0 == "\t" }) }
        let own = lead(piece)
        let target: String
        if let next, listIndent(next) != nil {
            target = lead(next)
        } else if let previous, listIndent(previous) != nil {
            return piece
        } else {
            target = ""
        }
        guard target != own else { return piece }
        return piece.components(separatedBy: "\n").map { line in
            line.hasPrefix(own) && !line.isEmpty ? target + line.dropFirst(own.count) : line
        }.joined(separator: "\n")
    }

    private static func listIndent(_ line: String) -> Int? {
        BlockModel.isItem(line) ? BlockModel.width(of: line) : nil
    }

    // MARK: Lift, follow, drop

    private func lift(at y: CGFloat, in view: UITextView) {
        guard !units.isEmpty else { return }
        travel = 0
        liftY = y
        carried = []
        riders = []
        if let ranges = group?(units[held].range) {
            carried = ranges.sorted { $0.location < $1.location }
            riders = Set(units.indices.filter { i in i != held && carried.contains { NSLocationInRange(units[i].range.location, $0) } })
            // Where the stack sits among the blocks that stay.
            slot = rest.filter { $0 < held }.count
        }
        startSlot = slot
        let area = units.dropFirst().reduce(units[0].rect) { $0.union($1.rect) }
        // Without a fresh drawing the pictures would still hold what was cleared.
        let redrawn = clearForLift?() ?? false
        for i in units.indices {
            units[i].snapshot = view.resizableSnapshotView(from: units[i].rect, afterScreenUpdates: redrawn, withCapInsets: .zero)
        }
        let cover = UIView(frame: area)
        cover.backgroundColor = view.backgroundColor
        cover.isUserInteractionEnabled = false
        view.addSubview(cover)
        self.cover = cover
        for unit in units where unit.snapshot != nil {
            unit.snapshot!.frame = unit.rect
            view.addSubview(unit.snapshot!)
        }
        tint = view.tintColor
        view.tintColor = .clear

        // The held block: a card with a soft shadow, a touch larger.
        let rect = units[held].rect
        let card = UIView(frame: rect)
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0
        card.layer.shadowRadius = 18
        card.layer.shadowOffset = CGSize(width: 0, height: 8)
        card.layer.shadowPath = UIBezierPath(roundedRect: card.bounds.insetBy(dx: Tokens.space2, dy: 0), cornerRadius: Tokens.radiusXl).cgPath
        let face = UIView(frame: card.bounds.insetBy(dx: Tokens.space2, dy: 0))
        face.backgroundColor = view.backgroundColor
        face.layer.cornerRadius = Tokens.radiusXl
        face.layer.cornerCurve = .continuous
        face.clipsToBounds = true
        card.addSubview(face)
        if let snapshot = units[held].snapshot {
            snapshot.frame.origin = CGPoint(x: -Tokens.space2, y: 0)
            face.addSubview(snapshot)
        }
        if carried.count > 1 {
            stack(card, count: carried.count, face: face)
        }
        view.addSubview(card)
        lifted = card
        // Alone, the block may rest for its menu; a carried selection only moves.
        if carried.isEmpty { holdMenu?.arm(card: card, at: CGPoint(x: liftX, y: y)) }
        grab = y - rect.midY
        // The other carried blocks gather under the card, the rest close up.
        if !riders.isEmpty {
            let positions = layout()
            UIView.animate(springDuration: 0.3, bounce: 0.1) {
                for i in self.riders { self.units[i].snapshot?.alpha = 0 }
                for i in self.rest { self.units[i].snapshot?.frame.origin.y = positions[i] ?? self.units[i].rect.minY }
            }
        }

        // Any block goes to a day from Daily, as on Tauri, not only tasks.
        toDay = DayDrop.shared.enabled
        if toDay { DayDrop.shared.begin() }

        Haptics.impact(.medium)
        let reduce = UIAccessibility.isReduceMotionEnabled
        UIView.animate(springDuration: 0.3, bounce: 0.2) {
            card.transform = reduce ? .identity : CGAffineTransform(scaleX: 1.03, y: 1.03)
        }
        let shadow = CABasicAnimation(keyPath: "shadowOpacity")
        shadow.fromValue = 0
        shadow.toValue = 0.16
        shadow.duration = 0.2
        card.layer.add(shadow, forKey: "lift")
        card.layer.shadowOpacity = 0.16
    }

    private func follow(_ y: CGFloat) {
        guard let card = lifted else { return }
        let area = cover?.frame ?? card.frame
        card.center.y = min(max(y - grab, area.minY), area.maxY)
        travel = max(travel, abs(y - liftY))
        if travel >= Tokens.space2 { holdMenu?.cancel() }
        // The slot whose top is nearest the card's top: the gaps between the
        // others as they sit without the held block.
        let others = rest
        let cardTop = card.center.y - units[held].rect.height / 2
        var top = units[0].rect.minY
        var nearest = 0
        var distance = abs(cardTop - top)
        for (k, i) in others.enumerated() {
            top += units[i].rect.height
            if abs(cardTop - top) < distance { distance = abs(cardTop - top); nearest = k + 1 }
        }
        guard nearest != slot else { return }
        slot = nearest
        Haptics.selection()
        let positions = layout()
        UIView.animate(springDuration: 0.35, bounce: 0.15) {
            for i in others { self.units[i].snapshot?.frame.origin.y = positions[i] ?? self.units[i].rect.minY }
        }
    }

    // MARK: Edge scroll

    /// Starts the frame clock when the finger is near the page's top or bottom.
    /// The finger itself, not the card: a post cut by the screen's edge stops
    /// the card above it, and only the scroll brings the rest of it in.
    private func edgeScrollIfNeeded(finger y: CGFloat, in view: UITextView) {
        guard lifted != nil else { return }
        fingerOnScreen = y - view.contentOffset.y
        guard edgeScroll == nil, edgeSpeed(in: view) != 0 else { return }
        let link = CADisplayLink(target: self, selector: #selector(edgeTick))
        link.add(to: .main, forMode: .common)
        edgeScroll = link
    }

    private func stopEdgeScroll() {
        edgeScroll?.invalidate()
        edgeScroll = nil
        fingerOnScreen = nil
    }

    /// Points per frame: up is negative, faster the deeper into the zone.
    private func edgeSpeed(in view: UITextView) -> CGFloat {
        guard let finger = fingerOnScreen else { return 0 }
        let top = view.adjustedContentInset.top + Self.edgeZone
        let bottom = view.bounds.height - view.adjustedContentInset.bottom - Self.edgeZone
        if finger < top { return -Self.edgeSpeed * min(1, (top - finger) / Self.edgeZone) }
        if finger > bottom { return Self.edgeSpeed * min(1, (finger - bottom) / Self.edgeZone) }
        return 0
    }

    @objc private func edgeTick() {
        guard let view, let finger = fingerOnScreen, lifted != nil else { return stopEdgeScroll() }
        let speed = edgeSpeed(in: view)
        guard speed != 0 else { return stopEdgeScroll() }
        let minY = -view.adjustedContentInset.top
        let maxY = max(minY, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
        let y = min(max(view.contentOffset.y + speed, minY), maxY)
        guard y != view.contentOffset.y else { return }
        view.contentOffset.y = y
        // The lines the scroll brings in join the ones that make room.
        extendUnits(in: view)
        follow(finger + y)
    }

    /// `lines` as the blocks a drag moves: the frontmatter left out, and a
    /// fence, a table, a post's card or a callout one piece. A piece the screen cuts
    /// stays out: moving around part of it would split it.
    private static func whole(_ lines: [Unit], in text: NSString, _ protected: (frontmatter: NSRange?, fences: [NSRange])) -> [Unit] {
        var pieces = protected.fences
        for line in lines where !pieces.contains(where: { NSLocationInRange(line.range.location, $0) }) {
            if let piece = BlockModel.whole(at: line.range, in: text, fences: protected.fences) { pieces.append(piece) }
        }
        var units: [Unit] = []
        for line in lines {
            if let frontmatter = protected.frontmatter, line.range.location < NSMaxRange(frontmatter) { continue }
            if let piece = pieces.first(where: { NSLocationInRange(line.range.location, $0) }),
               let last = units.last, NSLocationInRange(last.range.location, piece) {
                units[units.count - 1].range = NSUnionRange(last.range, line.range)
                units[units.count - 1].rect = last.rect.union(line.rect)
                continue
            }
            units.append(line)
        }
        let whole = { (unit: Unit) -> Bool in
            guard let piece = pieces.first(where: { NSLocationInRange(unit.range.location, $0) }) else { return true }
            return NSEqualRanges(NSIntersectionRange(piece, unit.range), piece)
        }
        while let first = units.first, !whole(first) { units.removeFirst() }
        while let last = units.last, !whole(last) { units.removeLast() }
        return units
    }

    /// Adds the lines now wholly on screen above the first unit or below
    /// the last, snapshotted as the others were, the cover grown under them.
    private func extendUnits(in view: UITextView) {
        guard let layout = view.textLayoutManager, let content = layout.textContentManager, let cover, !units.isEmpty else { return }
        let text = view.textStorage.string as NSString
        let protected = BlockModel.protectedRanges(text)
        let visible = CGRect(origin: view.contentOffset, size: view.bounds.size)
        let inset = view.textContainerInset
        let start = content.documentRange.location
        var above: [Unit] = [], below: [Unit] = []
        let first = units[0].range.location, last = NSMaxRange(units[units.count - 1].range)
        let viewport = layout.textViewportLayoutController.viewportRange ?? content.documentRange
        layout.enumerateTextLayoutFragments(from: viewport.location, options: [.ensuresLayout]) { fragment in
            let r = fragment.rangeInElement
            let location = content.offset(from: start, to: r.location)
            let length = content.offset(from: r.location, to: r.endLocation)
            let frame = fragment.layoutFragmentFrame
            let rect = CGRect(x: 0, y: frame.minY + inset.top, width: view.bounds.width, height: frame.height)
            guard length > 0, visible.contains(CGRect(x: visible.minX, y: rect.minY, width: 1, height: rect.height)) else { return rect.minY < visible.maxY }
            let range = NSRange(location: location, length: length)
            if NSMaxRange(range) <= first { above.append(Unit(range: range, rect: rect)) }
            if location >= last { below.append(Unit(range: range, rect: rect)) }
            return rect.minY < visible.maxY
        }
        above = Self.whole(above, in: text, protected)
        below = Self.whole(below, in: text, protected)
        // Only blocks that touch the units, so the run stays unbroken.
        var joinAbove: [Unit] = []
        for unit in above.reversed() where NSMaxRange(unit.range) == (joinAbove.first?.range.location ?? first) { joinAbove.insert(unit, at: 0) }
        var joinBelow: [Unit] = []
        for unit in below where unit.range.location == (joinBelow.last.map { NSMaxRange($0.range) } ?? last) { joinBelow.append(unit) }
        guard !joinAbove.isEmpty || !joinBelow.isEmpty else { return }
        for i in joinAbove.indices + joinBelow.indices.map({ $0 + joinAbove.count }) {
            let unit = i < joinAbove.count ? joinAbove[i] : joinBelow[i - joinAbove.count]
            let snapshot = view.resizableSnapshotView(from: unit.rect, afterScreenUpdates: false, withCapInsets: .zero)
            snapshot?.frame = unit.rect
            if let snapshot { view.insertSubview(snapshot, aboveSubview: cover) }
            if i < joinAbove.count { joinAbove[i].snapshot = snapshot } else { joinBelow[i - joinAbove.count].snapshot = snapshot }
        }
        cover.frame = (joinAbove + joinBelow).reduce(cover.frame) { $0.union($1.rect) }
        units = joinAbove + units + joinBelow
        held += joinAbove.count
        slot += joinAbove.count
    }

    /// The units that stay where they are: not the held one, not its riders.
    private var rest: [Int] { units.indices.filter { $0 != held && !riders.contains($0) } }

    /// Each unit's top with the held block in `slot`; riders sit under it.
    private func layout() -> [Int: CGFloat] {
        var order = rest
        order.insert(held, at: min(slot, order.count))
        var top = units[0].rect.minY
        var positions: [Int: CGFloat] = [:]
        for i in order {
            positions[i] = top
            top += units[i].rect.height
        }
        for i in riders { positions[i] = positions[held] }
        return positions
    }

    /// The lifted card reads as a stack: a second sheet peeks under it and
    /// a badge counts the blocks it carries.
    private func stack(_ card: UIView, count: Int, face: UIView) {
        let under = UIView(frame: face.frame.offsetBy(dx: 0, dy: Tokens.space1).insetBy(dx: Tokens.space2, dy: 0))
        under.backgroundColor = Tokens.surfaceHover
        under.layer.cornerRadius = Tokens.radiusXl
        under.layer.cornerCurve = .continuous
        card.insertSubview(under, belowSubview: face)
        let label = UILabel()
        label.text = "\(count)"
        label.font = Tokens.role(.meta, .semibold)
        label.textColor = Tokens.textOnAccent
        label.textAlignment = .center
        label.accessibilityIdentifier = "drag-count"
        let size: CGFloat = 22
        let side = max(size, label.intrinsicContentSize.width + Tokens.space2)
        label.frame = CGRect(x: face.frame.maxX - side + Tokens.space1, y: face.frame.minY - Tokens.space2, width: side, height: size)
        label.backgroundColor = Tokens.accentFill
        label.layer.cornerRadius = size / 2
        label.layer.cornerCurve = .continuous
        label.clipsToBounds = true
        card.addSubview(label)
    }

    private func drop(in view: UITextView, commit: Bool) {
        stopEdgeScroll()
        guard let card = lifted else { units = []; return }
        if !commit { slot = startSlot }
        let target = layout()[held] ?? units[held].rect.minY
        let others = units.indices.filter { $0 != held }
        let riders = riders
        let originals = Dictionary(uniqueKeysWithValues: others.map { ($0, units[$0].rect.minY) })
        UIView.animate(springDuration: 0.3, bounce: 0.1, animations: {
            card.transform = .identity
            card.frame.origin.y = target
            if !commit || !riders.isEmpty && self.slot == self.startSlot {
                for i in others { self.units[i].snapshot?.frame.origin.y = originals[i] ?? 0 }
                for i in riders { self.units[i].snapshot?.alpha = 1 }
            }
        }, completion: { _ in
            let moved = commit && self.slot != self.startSlot
            if moved { self.carried.isEmpty ? self.apply(in: view) : self.applyGroup(in: view) }
            // Let the new text lay out under the snapshots before they go.
            DispatchQueue.main.async { self.tearDown(in: view) }
        })
        let shadow = CABasicAnimation(keyPath: "shadowOpacity")
        shadow.fromValue = card.layer.shadowOpacity
        shadow.toValue = 0
        shadow.duration = 0.25
        card.layer.add(shadow, forKey: "drop")
        card.layer.shadowOpacity = 0
        Haptics.impact(.light)
    }

    /// Rewrites the span of text the units cover in the new order, as one edit.
    private func apply(in view: UITextView) {
        let text = view.textStorage.string as NSString
        let span = NSUnionRange(units[0].range, units[units.count - 1].range)
        let endsWithNewline = text.substring(with: span).hasSuffix("\n")
        var order = units.indices.filter { $0 != held }
        order.insert(held, at: min(slot, order.count))
        var pieces = order.map { text.substring(with: units[$0].range) }
        pieces = pieces.map { $0.hasSuffix("\n") ? $0 : $0 + "\n" }
        if let at = order.firstIndex(of: held) {
            pieces[at] = Self.reindented(pieces[at], next: at + 1 < pieces.count ? pieces[at + 1] : nil,
                                         previous: at > 0 ? pieces[at - 1] : nil)
        }
        var joined = pieces.joined()
        if !endsWithNewline, joined.hasSuffix("\n") { joined.removeLast() }
        let heldStart = span.location + pieces.prefix(order.firstIndex(of: held) ?? 0).reduce(0) { $0 + ($1 as NSString).length }
        let editing = view.isFirstResponder
        view.edit(span, joined)
        if editing {
            let now = view.textStorage.string as NSString
            let line = now.lineRange(for: NSRange(location: min(heldStart, max(0, now.length - 1)), length: 0))
            let end = now.substring(with: line).hasSuffix("\n") ? NSMaxRange(line) - 1 : NSMaxRange(line)
            view.selectedRange = NSRange(location: end, length: 0)
        }
        onMoved()
    }

    /// Takes every carried block out of the text and sets them down together,
    /// in their order, where the stack landed: one edit, so one Undo puts
    /// them all back.
    private func applyGroup(in view: UITextView) {
        let text = view.textStorage.string as NSString
        let stay = rest
        guard !stay.isEmpty else { return }
        let target = slot < stay.count ? units[stay[slot]].range.location : NSMaxRange(units[stay[stay.count - 1]].range)
        let ranges = carried
        guard let firstRange = ranges.first, let lastRange = ranges.last else { return }
        let low = min(firstRange.location, target), high = max(NSMaxRange(lastRange), target)
        // The note's last line has no newline of its own, and keeps none.
        let trimEnd = high == text.length && text.character(at: text.length - 1) != 10
        // The span without the carried blocks, and where in it they land.
        var kept = ""
        var at: Int?
        var cursor = low
        for range in ranges {
            if at == nil, target >= cursor, target <= range.location {
                kept += text.substring(with: NSRange(location: cursor, length: target - cursor))
                at = (kept as NSString).length
                kept += text.substring(with: NSRange(location: target, length: range.location - target))
            } else {
                kept += text.substring(with: NSRange(location: cursor, length: range.location - cursor))
            }
            cursor = NSMaxRange(range)
        }
        if at == nil {
            kept += text.substring(with: NSRange(location: cursor, length: target - cursor))
            at = (kept as NSString).length
            kept += text.substring(with: NSRange(location: target, length: high - target))
        } else {
            kept += text.substring(with: NSRange(location: cursor, length: high - cursor))
        }
        guard var at else { return }
        let keptText = kept as NSString
        if at > 0, keptText.character(at: at - 1) != 10 {
            kept = keptText.substring(to: at) + "\n" + keptText.substring(from: at)
            at += 1
        }
        let now = kept as NSString
        let next = at < now.length ? now.substring(with: now.lineRange(for: NSRange(location: at, length: 0))) : nil
        let previous = at > 0 ? now.substring(with: now.lineRange(for: NSRange(location: at - 1, length: 0))) : nil
        let pieces = ranges.map { range -> String in
            let piece = text.substring(with: range)
            return Self.reindented(piece.hasSuffix("\n") ? piece : piece + "\n", next: next, previous: previous)
        }
        var joined = now.substring(to: at) + pieces.joined() + now.substring(from: at)
        if trimEnd, joined.hasSuffix("\n") { joined.removeLast() }
        var starts: [Int] = []
        var start = low + at
        for piece in pieces {
            starts.append(start)
            start += (piece as NSString).length
        }
        guard joined != text.substring(with: NSRange(location: low, length: high - low)) else { return }
        view.edit(NSRange(location: low, length: high - low), joined)
        onMoved()
        groupMoved?(starts)
    }

    // MARK: To a day

    /// Over the strip, the card rides with the finger in the window; back
    /// on the page it drops into the lines again. True while it is up there.
    private func strip(_ point: CGPoint, in view: UITextView) -> Bool {
        guard toDay, let card = lifted, let window = view.window else { return false }
        let inWindow = view.convert(point, to: window)
        // The top of the page as it shows on screen.
        let top = view.convert(CGPoint(x: 0, y: view.contentOffset.y), to: window).y
        if !overStrip, inWindow.y < top {
            overStrip = true
            let center = view.convert(card.center, to: window)
            window.addSubview(card)
            card.center = center
            grabPoint = CGPoint(x: inWindow.x - center.x, y: inWindow.y - center.y)
            // The lines below settle back where they were: the block is leaving.
            slot = held
            let originals = Dictionary(uniqueKeysWithValues: units.indices.map { ($0, units[$0].rect.minY) })
            UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                for i in self.units.indices where i != self.held { self.units[i].snapshot?.frame.origin.y = originals[i] ?? 0 }
                card.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(scaleX: 0.9, y: 0.9)
                // Off the page it is a raised card, readable over whatever it crosses.
                card.subviews.first?.backgroundColor = Tokens.surfaceHover
                card.layer.shadowOpacity = 0.28
            }
        } else if overStrip, inWindow.y > top + Tokens.space4 {
            leaveStrip(in: view)
            return false
        }
        guard overStrip else { return false }
        // Toward the finger, so the grab point shrinks as it goes up: the
        // card never covers the day it is aiming at.
        // The card hangs under the finger, below the days, so the one it
        // aims at is never covered.
        card.center = CGPoint(x: inWindow.x - grabPoint.x * 0.5, y: max(inWindow.y + 64, DayDrop.shared.stripBottom + 48) + card.bounds.height * 0.45)
        if DayDrop.shared.track(inWindow), DayDrop.shared.hover != nil { Haptics.impact(.rigid) }
        return true
    }

    /// Back down on the page: the card returns to the lines.
    private func leaveStrip(in view: UITextView) {
        guard overStrip, let card = lifted, let window = card.superview else { return }
        overStrip = false
        DayDrop.shared.track(CGPoint(x: -1000, y: -1000))
        let center = window.convert(card.center, to: view)
        view.addSubview(card)
        card.center = center
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            card.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(scaleX: 1.03, y: 1.03)
            card.subviews.first?.backgroundColor = view.backgroundColor
            card.layer.shadowOpacity = 0.16
        }
    }

    /// Let go over the strip: onto a day, the block goes into its note;
    /// anywhere else, it goes back.
    private func land(in view: UITextView) {
        let drop = DayDrop.shared
        guard let card = lifted, let day = drop.hover, let target = drop.hoverRect,
              day != drop.source, let move = drop.move else {
            leaveStrip(in: view)
            self.drop(in: view, commit: false)
            return
        }
        overStrip = false
        let range = units[held].range
        let text = view.textStorage.string as NSString
        var cut = range
        // The last line has no newline of its own: take the one before it.
        if NSMaxRange(cut) == text.length, !text.substring(with: cut).hasSuffix("\n"), cut.location > 0 { cut = NSRange(location: cut.location - 1, length: cut.length + 1) }
        let block = DayMove.block(text.substring(with: range), for: day)
        let removed = text.substring(with: cut)
        let reduce = UIAccessibility.isReduceMotionEnabled
        let location = cut.location
        let saved = onMoved
        // The lines leave this page only once they are in the day's note.
        let moving = Task { await move(block, day) }
        UIView.animate(withDuration: reduce ? 0.15 : 0.28, delay: 0, options: [.curveEaseIn]) {
            card.alpha = 0
            if !reduce {
                card.center = CGPoint(x: target.midX, y: target.midY)
                card.transform = CGAffineTransform(scaleX: 0.12, y: 0.12)
            }
        } completion: { _ in
            Task { @MainActor in
                let landed = await moving.value
                defer { DispatchQueue.main.async { self.tearDown(in: view) } }
                let now = view.textStorage.string as NSString
                guard let landed, NSMaxRange(cut) <= now.length, now.substring(with: cut) == removed else {
                    Haptics.notify(.error)
                    return
                }
                Haptics.notify(.success)
                view.edit(cut, "")
                saved()
                drop.moved = DayDrop.Moved(text: "Moved to \(DayMove.name(of: day)): \(DayMove.words(of: block))") { [weak view] in
                    guard let view else { return Haptics.notify(.error) }
                    Self.putBack(removed, at: location, in: view, from: landed, saved: saved)
                }
            }
        }
        drop.end()
    }

    /// Undo of a move to a day: the lines return here, then leave the day's
    /// note. When they can't leave it, they stay there and not here as well.
    private static func putBack(_ removed: String, at location: Int, in view: UITextView, from landed: VaultStore.MovedBlock, saved: @escaping () -> Void) {
        let at = min(location, (view.textStorage.string as NSString).length)
        view.edit(NSRange(location: at, length: 0), removed)
        saved()
        Task { @MainActor in
            guard let takeBack = DayDrop.shared.takeBack, await !takeBack(landed) else { return }
            Haptics.notify(.error)
            let back = NSRange(location: at, length: (removed as NSString).length)
            let now = view.textStorage.string as NSString
            guard NSMaxRange(back) <= now.length, now.substring(with: back) == removed else { return }
            view.edit(back, "")
            saved()
        }
    }

    private func tearDown(in view: UITextView) {
        stopEdgeScroll()
        if toDay { DayDrop.shared.end() }
        toDay = false
        overStrip = false
        lifted?.removeFromSuperview()
        lifted = nil
        cover?.removeFromSuperview()
        cover = nil
        for unit in units { unit.snapshot?.removeFromSuperview() }
        units = []
        carried = []
        riders = []
        if let tint { view.tintColor = tint }
        tint = nil
        didLand?()
    }
}
