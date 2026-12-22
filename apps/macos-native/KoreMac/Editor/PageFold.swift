import AppKit
import SwiftUI

/// A section over or under a page's text opening or closing: the properties
/// under the title, On this day, the backlinks.
///
/// The page lands in its new layout once, in the turn of the click: the
/// section's new height, the text below it, the cards on that text and the
/// foot of the page are all in place before the next frame is drawn. What
/// moves afterwards is Core Animation alone, on layers, as the page card does
/// beside the sidebar (`PageCard`): what sits below starts where it was and
/// settles on one spring, and the section shows only down to where that text
/// is. The springs add up, so a second click mid-flight turns them around.
@MainActor enum PageFold {
    private static let pages = NSHashTable<MacNoteTextView>.weakObjects()

    static func add(_ page: MacNoteTextView) { pages.add(page) }

    /// Runs `change`, which folds or unfolds a section. Every page on screen
    /// takes part: two panes on one note share its folds.
    static func perform(_ change: () -> Void) {
        let shown = pages.allObjects.filter { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor && !$0.embedded }
        for page in shown { page.beginFold() }
        change()
        for page in shown { page.landFold() }
    }
}

/// How a page stood when a section on it began to fold.
struct PageFoldStart {
    let id = UUID()
    /// The header's, the properties' and the footer's heights.
    let heights: [CGFloat]
    /// The room over the text that the header and the properties take.
    let room: CGFloat
    /// Where the properties end, under the title.
    let edge: CGFloat
    let scroll: CGFloat
    /// The page is being laid out for the fold right now.
    var isLanding = false

    var isInSight: Bool { edge > scroll }
}

extension MacNoteTextView {
    private var folding: [NSView?] { [header, titleAccessory, footer] }

    /// The piece that holds the properties: under a `# ` heading in the text
    /// they have their own, else they are the header's last lines.
    private var foldPane: NSView? {
        if let titleAccessory, !titleAccessory.isHidden, titleAccessory.frame.height > 0 { return titleAccessory }
        return header
    }

    private var foldEdge: CGFloat { foldPane?.frame.maxY ?? 0 }

    /// Where the page is scrolled once a fold lands: where it was, or, with
    /// the section out of sight above, where the words being read went.
    func scrollAfter(_ start: PageFoldStart) -> CGFloat {
        start.isInSight ? start.scroll : max(0, start.scroll + roomOverText - start.room)
    }

    /// Remembers how the page stands before a section changes height.
    func beginFold() {
        guard let clip = enclosingScrollView?.contentView else { return }
        let start = PageFoldStart(heights: folding.map { $0?.frame.height ?? 0 }, room: roomOverText,
                                  edge: foldEdge, scroll: clip.bounds.minY)
        foldStart = start
        // A change that left every height alone leaves nothing to follow.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            if self?.foldStart?.id == start.id { self?.foldStart = nil }
        }
    }

    /// Lays the page out for the section's new height, all of it now, and
    /// sets it moving from where it was. False while no height has changed:
    /// SwiftUI may bring the new one with its own next layout (`ColumnHost`).
    @discardableResult func landFold() -> Bool {
        guard let start = foldStart, !start.isLanding, let scroll = enclosingScrollView else { return false }
        foldStart?.isLanding = true
        defer { foldStart?.isLanding = false }
        let heights = folding.map { $0?.fittingSize.height ?? 0 }
        guard zip(heights, start.heights).contains(where: { abs($0 - $1) > 0.5 }) else { return false }

        let clip = scroll.contentView
        placeEmbedsNow()
        // The lines about to travel past the window's foot stay laid out.
        let opened = heights[0] + heights[1] - start.heights[0] - start.heights[1]
        if opened > 0 {
            var ahead = visibleRect
            ahead.size.height += opened
            prepareContent(in: ahead)
        }
        settleHeight()
        let moved = roomOverText - start.room, top = scrollAfter(start)
        if abs(clip.bounds.minY - top) > 0.5 {
            clip.setBoundsOrigin(clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.minX, y: top), size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
            textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
        foldStart = nil
        placeEmbedsNow()

        if abs(moved) > 0.5 {
            if start.isInSight { travel(moved) }
        } else if let footer, heights[2] > start.heights[2] {
            // Opened at the page's end: enough of it comes up into view, and
            // the line that was clicked stays on screen.
            let shown = min(footer.frame.maxY + MacTokens.space6 - clip.bounds.height, footer.frame.minY - MacTokens.titleBar)
            if shown > clip.bounds.minY + 0.5 { scroll.glide(to: shown) }
        }
        return true
    }

    /// The text's height, the view's and the footer's place, now rather than
    /// over the next turns of the run loop.
    private func settleHeight() {
        let viewport = textLayoutManager?.textViewportLayoutController
        layoutColumn()
        viewport?.layoutViewport()
        sizeToFit()
        // A short note's view keeps the page's height: only this moves its footer.
        layoutColumn()
        sizeToFit()
        viewport?.layoutViewport()
    }

    // MARK: Motion

    /// Moves everything below the section from where it was, `moved` points
    /// away, and shows the section down to that travelling edge.
    private func travel(_ moved: CGFloat) {
        guard let layer, let pane = foldPane, let host = pane.layer else { return }
        let mask = host.mask ?? CALayer()
        // Tall enough to cover the section's top wherever the edge is, wide
        // enough for the hover tones at its sides.
        let reach = pane.bounds.height + 4 * abs(moved) + MacTokens.space8
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.backgroundColor = NSColor.black.cgColor
        mask.frame = pane.convertToLayer(NSRect(x: -MacTokens.space8, y: pane.bounds.height + MacTokens.space2 - reach,
                                                width: pane.bounds.width + 2 * MacTokens.space8, height: reach))
        host.mask = mask
        CATransaction.commit()
        pane.clipsToBounds = false
        // Under Reduce Motion the text is in its place at once, and the rows
        // that go fade behind the mask, never over the words.
        var settled = KoreTokensGen.Motion.fade
        if !MacTokens.reduceMotion {
            let spring = KoreTokensGen.Motion.smooth
            for below in layers(below: foldEdge, in: layer) { below.settle("position.y", from: -moved, in: self, spring) }
            settled = mask.settle("position.y", from: -moved, in: self, spring)
        }
        foldTurn += 1
        let turn = foldTurn
        DispatchQueue.main.asyncAfter(deadline: .now() + settled) { [weak self, weak pane] in
            guard let self, turn == self.foldTurn else { return }
            pane?.layer?.mask = nil
            self.titleAccessory?.clipsToBounds = true
        }
    }

    /// The layers that start below `edge`: the lines, the cards, the footer.
    /// One that holds both sides of the edge gives its own pieces.
    private func layers(below edge: CGFloat, in parent: CALayer) -> [CALayer] {
        guard let root = layer else { return [] }
        let over = [header, titleAccessory, zoomBar].compactMap { $0?.layer }
        return (parent.sublayers ?? []).flatMap { piece -> [CALayer] in
            guard !over.contains(where: { $0 === piece }) else { return [] }
            let frame = convertFromLayer(piece.convert(piece.bounds, to: root))
            if frame.minY >= edge - 0.5 { return [piece] }
            return frame.maxY > edge ? layers(below: edge, in: piece) : []
        }
    }
}

extension CALayer {
    /// Adds a spring that starts `from` away from the layer's own value and
    /// settles on it. Springs add up: a second one mid-flight turns the layer
    /// around from where it is. Returns how long it takes.
    @discardableResult func settle(_ key: String, from: CGFloat, _ spring: KoreTokensGen.Motion.Spring) -> TimeInterval {
        guard from != 0 else { return 0 }
        let move = CASpringAnimation(perceptualDuration: spring.duration, bounce: 1 - spring.damping)
        move.keyPath = key
        move.isAdditive = true
        move.fromValue = from
        move.toValue = 0
        move.duration = move.settlingDuration
        add(move, forKey: "kore.settle." + UUID().uuidString)
        return move.duration
    }

    /// The same, with `from` measured down `view`, whichever way this
    /// layer's parent counts.
    @discardableResult fileprivate func settle(_ key: String, from: CGFloat, in view: NSView, _ spring: KoreTokensGen.Motion.Spring) -> TimeInterval {
        let way = view.convertToLayer(NSPoint(x: 0, y: 1)).y - view.convertToLayer(.zero).y
        return settle(key, from: way < 0 ? -from : from, spring)
    }
}
