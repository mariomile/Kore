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

    /// The movable lines on screen, top to bottom, the held one included.
    private var units: [Unit] = []
    private var held = 0
    /// Where the held block would land among the others.
    private var slot = 0
    private var grab: CGFloat = 0
    private var lifted: UIView?
    private var cover: UIView?
    private var tint: UIColor?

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
        if view.isFirstResponder, point.x > view.textContainerInset.left + 20 { return false }
        return collect(at: point, in: view)
    }

    /// The text view's own long presses (loupe, selection) wait for this one.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UILongPressGestureRecognizer && other.view === view && other !== press
    }

    @objc private func pressed(_ g: UILongPressGestureRecognizer) {
        guard let view else { return }
        let y = g.location(in: view).y
        switch g.state {
        case .began: Self.holding = true; lift(at: y, in: view)
        case .changed: follow(y)
        case .ended: Self.holding = false; drop(in: view, commit: true)
        case .cancelled, .failed: Self.holding = false; drop(in: view, commit: false)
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
        let protected = Self.protectedRanges(text)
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

        // Frontmatter stays put; a fence moves as one piece.
        var units: [Unit] = []
        for line in lines {
            if let frontmatter = protected.frontmatter, line.range.location < NSMaxRange(frontmatter) { continue }
            if let fence = protected.fences.first(where: { NSLocationInRange(line.range.location, $0) }),
               let last = units.last, NSLocationInRange(last.range.location, fence) {
                units[units.count - 1].range = NSUnionRange(last.range, line.range)
                units[units.count - 1].rect = last.rect.union(line.rect)
                continue
            }
            units.append(line)
        }
        // A fence cut by the screen edge stays out: moving around part of it
        // would split it.
        let whole = { (unit: Unit) -> Bool in
            guard let fence = protected.fences.first(where: { NSLocationInRange(unit.range.location, $0) }) else { return true }
            return NSEqualRanges(NSIntersectionRange(fence, unit.range), fence)
        }
        while let first = units.first, !whole(first) { units.removeFirst() }
        while let last = units.last, !whole(last) { units.removeLast() }
        guard let index = units.firstIndex(where: { $0.rect.minY <= point.y && point.y < $0.rect.maxY }) else { return false }
        let heldText = text.substring(with: units[index].range)
        guard !heldText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

        // A list item takes the indented lines under it along.
        if let itemIndent = Self.listIndent(heldText) {
            var end = index + 1
            while end < units.count {
                let child = text.substring(with: units[end].range)
                guard !child.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      Self.indent(child) > itemIndent else { break }
                end += 1
            }
            // Children running on below the screen: it can't move as a whole.
            if end == units.count {
                let after = NSMaxRange(units[end - 1].range)
                if after < text.length {
                    let next = text.substring(with: text.lineRange(for: NSRange(location: after, length: 0)))
                    if !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, Self.indent(next) > itemIndent { return false }
                }
            }
            if end > index + 1 {
                let merged = Unit(range: NSUnionRange(units[index].range, units[end - 1].range),
                                  rect: units[index].rect.union(units[end - 1].rect))
                units.replaceSubrange(index..<end, with: [merged])
            }
        }
        self.units = units
        held = index
        slot = index
        return true
    }

    private static func indent(_ line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private static func listIndent(_ line: String) -> Int? {
        line.range(of: #"^\s*([-*+]|\d+\.) "#, options: .regularExpression) == nil ? nil : indent(line)
    }

    /// The frontmatter and the code fences, as the styler finds them.
    private static func protectedRanges(_ text: NSString) -> (frontmatter: NSRange?, fences: [NSRange]) {
        var frontmatter: NSRange?
        var fences: [NSRange] = []
        var fenceStart: Int?
        var location = 0
        var first = true
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            let trimmed = text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            if first, trimmed == "---" {
                // Up to the closing `---`.
                var next = NSMaxRange(line)
                while next < text.length {
                    let inner = text.lineRange(for: NSRange(location: next, length: 0))
                    next = NSMaxRange(inner)
                    if text.substring(with: inner).trimmingCharacters(in: .whitespacesAndNewlines) == "---" { break }
                }
                frontmatter = NSRange(location: 0, length: next)
                location = next
                first = false
                continue
            }
            first = false
            if trimmed.hasPrefix("```") {
                if let start = fenceStart {
                    fences.append(NSRange(location: start, length: NSMaxRange(line) - start))
                    fenceStart = nil
                } else {
                    fenceStart = line.location
                }
            }
            location = NSMaxRange(line)
        }
        if let start = fenceStart { fences.append(NSRange(location: start, length: text.length - start)) }
        return (frontmatter, fences)
    }

    // MARK: Lift, follow, drop

    private func lift(at y: CGFloat, in view: UITextView) {
        guard !units.isEmpty else { return }
        let area = units.dropFirst().reduce(units[0].rect) { $0.union($1.rect) }
        for i in units.indices {
            units[i].snapshot = view.resizableSnapshotView(from: units[i].rect, afterScreenUpdates: false, withCapInsets: .zero)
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
        view.addSubview(card)
        lifted = card
        grab = y - rect.midY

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
        // The slot whose top is nearest the card's top: the gaps between the
        // others as they sit without the held block.
        let others = units.indices.filter { $0 != held }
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

    /// Each unit's top with the held block in `slot`.
    private func layout() -> [Int: CGFloat] {
        var order = units.indices.filter { $0 != held }
        order.insert(held, at: min(slot, order.count))
        var top = units[0].rect.minY
        var positions: [Int: CGFloat] = [:]
        for i in order {
            positions[i] = top
            top += units[i].rect.height
        }
        return positions
    }

    private func drop(in view: UITextView, commit: Bool) {
        guard let card = lifted else { units = []; return }
        if !commit { slot = held }
        let target = layout()[held] ?? units[held].rect.minY
        let others = units.indices.filter { $0 != held }
        let originals = Dictionary(uniqueKeysWithValues: others.map { ($0, units[$0].rect.minY) })
        UIView.animate(springDuration: 0.3, bounce: 0.1, animations: {
            card.transform = .identity
            card.frame.origin.y = target
            if !commit { for i in others { self.units[i].snapshot?.frame.origin.y = originals[i] ?? 0 } }
        }, completion: { _ in
            let moved = commit && self.slot != self.held
            if moved { self.apply(in: view) }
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

    private func tearDown(in view: UITextView) {
        lifted?.removeFromSuperview()
        lifted = nil
        cover?.removeFromSuperview()
        cover = nil
        for unit in units { unit.snapshot?.removeFromSuperview() }
        units = []
        if let tint { view.tintColor = tint }
        tint = nil
    }
}
