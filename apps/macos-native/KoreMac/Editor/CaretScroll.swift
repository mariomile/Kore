import AppKit

/// How far the page scrolls to keep the caret in sight.
extension MacNoteTextView {
    /// Lines that stay in sight over and under the caret a key moves.
    private static let caretRoom: CGFloat = 3

    /// After an arrow or Return: the page goes on under the caret line by line.
    func keepRoom(around caret: Int) {
        guard !embedded else { return scrollRangeToVisible(NSRange(location: caret, length: 0)) }
        revealCell(at: caret, isCaret: true)
        if !show(caret, room: Self.caretRoom * (styler?.lineHeight ?? 0)) { super.scrollRangeToVisible(NSRange(location: caret, length: 0)) }
    }

    /// Scrolls just enough to show the caret at `caret` with `room` around it.
    /// False when it is further than a page, where AppKit's own scroll goes.
    func show(_ caret: Int, room: CGFloat) -> Bool {
        guard let scroll = enclosingScrollView as? PageScrollView, scroll.documentView === self,
              let line = glyphRect(for: NSRange(location: caret, length: 0)) ?? firstRectForLine(BlockModel.line(at: caret, in: string as NSString)) else { return false }
        let clip = scroll.contentView, inset = scroll.contentInsets.top, height = scroll.shownHeight
        let top = clip.bounds.minY + inset, room = max(0, min(room, (height - line.height) / 2))
        let place = max(min(top, line.minY - room), line.maxY + room - height)
        guard abs(place - top) < height else { return false }
        // The page may not have its new height yet: that never takes it back up.
        let settled = max(0, min(place, max(top, bounds.height - height)))
        guard abs(settled - top) > 0.5 else { return true }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: settled - inset))
        scroll.reflectScrolledClipView(clip)
        return true
    }
}
