import AppKit
import SwiftUI

/// A section over or under a page's text opening or closing: the properties
/// under the title, On this day, the backlinks.
///
/// The page lands in its new layout once, in the turn of the click: the
/// section's new height, the text below it, the cards on that text and the
/// foot of the page are all in place before the next frame is drawn. What
/// moves afterwards is layers alone (`FoldMotion`, shared with the iPhone).
@MainActor enum PageFold {
    private static let pages = NSHashTable<MacNoteTextView>.weakObjects()

    static func add(_ page: MacNoteTextView) { pages.add(page) }

    /// Runs `change`, which folds or unfolds a section. Every page on screen
    /// takes part: two panes on one note share its folds. What stands under
    /// the section in its own view travels on the page's spring.
    static func perform(_ place: FoldPlace = .header, _ change: () -> Void) {
        ActionSignpost.begin("pageFold")
        let shown = pages.allObjects.filter { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor && !$0.embedded }
        for page in shown { page.beginFold(place) }
        withAnimation(place.animation(reduceMotion: MacTokens.reduceMotion), change)
        for page in shown {
            page.drawSections()
            page.landFold()
        }
    }
}

/// How a page stood when a section on it began to fold.
struct PageFoldStart {
    let id = UUID()
    let heights: Heights
    /// The room over the text that the header and the properties take.
    let room: CGFloat
    /// Where the properties end, under the title.
    let edge: CGFloat
    let scroll: CGFloat
    let place: FoldPlace
    /// The page is being laid out for the fold right now.
    var isLanding = false

    /// The pieces of a page whose height a fold changes.
    struct Heights {
        let header, properties, footer: CGFloat
        func differs(from other: Heights) -> Bool {
            abs(header - other.header) > 0.5 || abs(properties - other.properties) > 0.5 || abs(footer - other.footer) > 0.5
        }
    }

    var isInSight: Bool { edge > scroll }
}

extension MacNoteTextView {
    private func heights(_ of: (NSView) -> CGFloat) -> PageFoldStart.Heights {
        .init(header: header.map(of) ?? 0, properties: titleAccessory.map(of) ?? 0, footer: footer.map(of) ?? 0)
    }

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
    func beginFold(_ place: FoldPlace) {
        guard let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView
        // Pressed again while the last fold still brings its rows up.
        scroll.stopGlide()
        heldPlace = nil
        let start = PageFoldStart(heights: heights { $0.frame.height }, room: roomOverText,
                                  edge: foldEdge, scroll: clip.bounds.minY, place: place)
        foldStart = start
        // A change that left every height alone leaves nothing to follow.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            if self?.foldStart?.id == start.id { self?.foldStart = nil }
        }
    }

    /// Has SwiftUI draw the sections now rather than on its own next turn:
    /// until it has, they measure as they were.
    func drawSections() {
        foldStart?.isLanding = true
        defer { foldStart?.isLanding = false }
        for section in [header, titleAccessory, footer].compactMap({ $0 }) {
            section.needsLayout = true
            section.layoutSubtreeIfNeeded()
        }
    }

    /// Lays the page out for the section's new height, all of it now, and
    /// sets it moving from where it was. False while no height has changed:
    /// SwiftUI may bring the new one with its own next layout (`ColumnHost`).
    @discardableResult func landFold() -> Bool {
        guard let start = foldStart, !start.isLanding, let scroll = enclosingScrollView else { return false }
        foldStart?.isLanding = true
        defer { foldStart?.isLanding = false }
        let landed = heights { $0.sectionHeight }
        guard landed.differs(from: start.heights) else { return false }

        let clip = scroll.contentView
        // The lines about to travel past the window's foot stay laid out.
        let opened = landed.header + landed.properties - start.heights.header - start.heights.properties
        foldReach = start.isInSight && !MacTokens.reduceMotion ? max(0, opened) : 0
        placeEmbedsNow()
        settleHeight()
        var moved = roomOverText - start.room, top = scrollAfter(start)
        if moved < -0.5, start.isInSight, let pane = foldPane, pane.frame.maxY < top + MacTokens.titleBar {
            // Closed from the foot of a panel scrolled past its top: the page
            // comes back to the line that opens it again.
            top = max(0, pane.frame.minY - MacTokens.titleBar)
            moved += start.scroll - top
        }
        if abs(clip.bounds.minY - top) > 0.5 {
            clip.setBoundsOrigin(clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.minX, y: top), size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
            textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
        foldStart = nil
        placeEmbedsNow()
        // The lines' views go to their new places in the view's layout pass:
        // until it has run there is nothing there to set moving.
        needsLayout = true
        layoutSubtreeIfNeeded()

        if abs(moved) > 0.5 {
            if start.isInSight { travel(moved) }
        } else if let footer, start.place == .foot, landed.footer > start.heights.footer {
            // Opened at the page's end: enough of it comes up into view, and
            // the line that was clicked stays on screen. With the footer's top
            // out of sight, that is its last section's, where the footer ended.
            let first = footer.frame.minY > clip.bounds.minY ? 0 : start.heights.footer - MacTokens.space8
            let shown = min(footer.frame.maxY + MacTokens.space6 - clip.bounds.height, footer.frame.minY + first - MacTokens.titleBar)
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

    /// Moves everything below the section from where it was, `moved` points
    /// away, and shows the section down to that travelling edge.
    private func travel(_ moved: CGFloat) {
        guard let pane = foldPane else { return }
        // Its mask does the clipping while it moves, rows on their way out included.
        pane.clipsToBounds = false
        foldMotion.run(moved, on: self, below: foldEdge, section: pane, fixed: [header, titleAccessory, zoomBar],
                       fresh: freshViews(in: self).filter { $0.convert($0.bounds, to: self).minY >= foldEdge - 0.5 }, still: MacTokens.reduceMotion) { [weak self] in
            self?.titleAccessory?.clipsToBounds = true
            self?.foldReach = 0
        }
    }

    /// The views made in this turn, as the line under the title gets at every
    /// fold: AppKit puts their layers on the page only with the next frame.
    private func freshViews(in parent: NSView) -> [NSView] {
        parent.subviews.flatMap { view -> [NSView] in
            guard let layer = view.layer else { return [] }
            return layer.superlayer == nil ? [view] : freshViews(in: view)
        }
    }
}
