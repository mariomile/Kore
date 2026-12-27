import SwiftUI

/// A section over or under a page's text opening or closing: the properties
/// under the title, the backlinks, On this day.
///
/// The page lands in its new layout once, in the turn of the tap: the
/// section's new height, the title's room, the text below and the page's end
/// are all in place before the next frame is drawn. What moves afterwards is
/// layers alone (`FoldMotion`, shared with the Mac).
///
/// A class, so that the text view's `foldStart` begins as nil: its stored
/// values begin zeroed (see `NoteTextView.ticks`), which for an optional
/// struct is a fold from nowhere.
@MainActor final class PageFoldStart {
    /// The room over the text that the header and the properties take.
    let room: CGFloat
    let footer: CGFloat
    let offset: CGFloat
    /// The page as it stood: the lines a section pushes off the screen are
    /// no longer laid out, and leave as they were drawn.
    let picture: UIView?
    let place: FoldPlace
    /// The page is being laid out for the fold right now.
    var isLanding = false

    init(room: CGFloat, footer: CGFloat, offset: CGFloat, picture: UIView?, place: FoldPlace) {
        self.room = room
        self.footer = footer
        self.offset = offset
        self.picture = picture
        self.place = place
    }
}

extension NoteChromeModel {
    /// Opens or closes a section of the page, its rows fading as the text
    /// travels.
    func folds(_ place: FoldPlace = .header, _ change: () -> Void) {
        fold(place) { withAnimation(place.animation(reduceMotion: UIAccessibility.isReduceMotionEnabled), change) }
    }
}

extension NoteTextView {
    /// The piece that holds the properties: under a `# ` heading in the text
    /// they have their own, else they are the header's last lines.
    private var foldPane: UIView? {
        if let belowTitle, !belowTitle.isHidden { return belowTitle }
        return header
    }

    /// Runs `change`, which opens or closes a section, and lands the page.
    func fold(_ place: FoldPlace, _ change: () -> Void) {
        // Pressed again while the last fold still brings its rows up.
        setContentOffset(contentOffset, animated: false)
        let start = PageFoldStart(room: roomOverText, footer: footer?.frame.height ?? 0, offset: contentOffset.y,
                                  picture: snapshotView(afterScreenUpdates: false), place: place)
        foldStart = start
        change()
        // Measuring alone can still answer with the height SwiftUI drew
        // last: drawn now, the footer has its new one.
        footer?.setNeedsLayout()
        footer?.layoutIfNeeded()
        relayoutChrome()
        // A change that left every height alone leaves nothing to follow.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            if self?.foldStart === start { self?.foldStart = nil }
        }
    }

    /// Lays the page out for the header, the fields and the footer as they
    /// are now. SwiftUI may bring a fold's new height with its own next
    /// layout rather than in the turn of the tap: the fold lands then.
    func relayoutChrome() {
        chromeChanged()
        layoutIfNeeded()
        landFold()
    }

    private func landFold() {
        guard let start = foldStart, !start.isLanding else { return }
        start.isLanding = true
        makeTitleRoom()
        let moved = roomOverText - start.room, grown = (footer?.frame.height ?? 0) - start.footer
        guard abs(moved) > 0.5 || abs(grown) > 0.5 else {
            start.isLanding = false
            return
        }
        foldStart = nil
        let offset = reachable(start.offset)
        if abs(contentOffset.y - offset) > 0.5 {
            contentOffset.y = offset
            layoutIfNeeded()
        }
        if abs(moved) > 0.5 { travel(moved, from: start.picture) } else if grown > 0, start.place == .foot { revealFooter(from: start.footer) }
    }

    private func reachable(_ offset: CGFloat) -> CGFloat {
        let top = -adjustedContentInset.top
        return min(max(top, offset), max(top, contentSize.height + adjustedContentInset.bottom - bounds.height))
    }

    /// Moves everything below the section from where it was, `moved` points
    /// away, and shows the section down to that travelling edge.
    private func travel(_ moved: CGFloat, from picture: UIView?) {
        guard let pane = foldPane else { return }
        let still = UIAccessibility.isReduceMotionEnabled
        foldTail?.removeFromSuperview()
        let tail = still ? nil : leavingLines(moved, in: picture)
        foldTail = tail
        foldMotion.run(moved, on: self, below: pane.frame.maxY, section: pane, fixed: [header, belowTitle, zoomBar], leaving: tail, still: still) { [weak self] in
            tail?.removeFromSuperview()
            if self?.foldTail === tail { self?.foldTail = nil }
        }
    }

    /// The lines on their way out past the screen's foot, where the text's
    /// own layout has already let them go.
    func leavingLines(_ moved: CGFloat, in picture: UIView?) -> UIView? {
        let end = contentOffset.y + bounds.height + moved
        guard moved > 0, let picture, let foot = laidOutFoot, foot < end else { return nil }
        let tail = UIView(frame: CGRect(x: 0, y: foot, width: bounds.width, height: end - foot))
        tail.clipsToBounds = true
        tail.isUserInteractionEnabled = false
        tail.accessibilityElementsHidden = true
        picture.frame.origin = CGPoint(x: 0, y: contentOffset.y + moved - foot)
        tail.addSubview(picture)
        addSubview(tail)
        return tail
    }

    /// Opened at the page's end: the footer comes up as far as the page goes,
    /// clear of the tab bar in the room under it (`baseInsets`), and the line
    /// that was tapped stays on screen. With the footer's top out of sight,
    /// that is its last section's, where the footer ended at `height`.
    private func revealFooter(from height: CGFloat) {
        guard let footer else { return }
        let first = footer.frame.minY >= contentOffset.y + adjustedContentInset.top ? 0 : height - KoreLayout.target
        let shown = min(footer.frame.maxY + baseInsets.bottom - bounds.height + adjustedContentInset.bottom, footer.frame.minY + first - adjustedContentInset.top)
        let offset = reachable(shown)
        guard offset > contentOffset.y + 0.5 else { return }
        setContentOffset(CGPoint(x: contentOffset.x, y: offset), animated: !UIAccessibility.isReduceMotionEnabled)
    }
}
