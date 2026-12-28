import AppKit

/// Force click in a note (Mac signature interactions, Mario 2026-12-20): a
/// `[[link]]` peeks its note as an editor (`NotePeek`), selected text opens
/// the link picker, anything else is the system's Look Up. A press on a link
/// opens it on mouse up, so a press held harder can peek instead. Right-click
/// > Peek Note opens the same peek from any trackpad or mouse.
extension MacNoteTextView {
    override func mouseUp(with event: NSEvent) {
        if let page = pressedPage {
            pressedPage = nil
            if pageCard(at: convert(event.locationInWindow, from: nil))?.paragraphStart == page { session?.openPage(at: page) }
            return
        }
        if let press = pressedPost {
            pressedPost = nil
            releasePost(press, event)
            return
        }
        if let press = pressedLink {
            pressedLink = nil
            guard !forceTaken else { return }
            let up = event.timestamp
            let released = CACurrentMediaTime()
            onLink?(press.target)
            let routed = CACurrentMediaTime()
            // The navigation timer starts inside go(), after resolution.
            // Keep the hold separate so a long press is not a slow lookup.
            ActionSignpost.afterCommit {
                let committed = CACurrentMediaTime()
                Perf.shared.record("link.hit", ms: (press.hit - press.received) * 1000)
                Perf.shared.record("link.hold", ms: max(0, up - press.down) * 1000)
                Perf.shared.record("link.queue", ms: max(0, released - up) * 1000)
                Perf.shared.record("link.route", ms: (routed - released) * 1000)
                Perf.shared.record("link.releaseToCommit", ms: (committed - up) * 1000)
            }
            return
        }
        if let tag = pressedTag {
            pressedTag = nil
            let point = convert(event.locationInWindow, from: nil)
            if attribute(.macTag, at: point) as? String == tag { onTag?(tag, point) }
            return
        }
        super.mouseUp(with: event)
    }

    override func pressureChange(with event: NSEvent) {
        super.pressureChange(with: event)
        if event.stage == 2 { _ = force(at: event) }
    }

    /// The system's force click (and Look Up's three-finger tap): a link
    /// peeks, a selection asks what to link it to, anything else looks up.
    override func quickLook(with event: NSEvent) {
        defer { if NSEvent.pressedMouseButtons == 0 { forceTaken = false } }
        if !force(at: event) { super.quickLook(with: event) }
    }

    /// True once the press has peeked a link or opened the link picker.
    private func force(at event: NSEvent) -> Bool {
        if forceTaken { return true }
        let point = convert(event.locationInWindow, from: nil)
        if let target = attribute(.macLink, at: point) as? String {
            forceTaken = true
            onForceLink?(target, linkGlyphs(at: point).pointed)
            return true
        }
        // A saved post is drawn over its Markdown: nothing there to look up. Nor in a tag, which opens on mouse up.
        if post(at: point) != nil || pressedTag != nil { return true }
        let selection = selectedRange()
        let at = characterIndexForInsertion(at: point)
        if selection.length > 0, at >= selection.location, at <= NSMaxRange(selection), onLinkMenu?() == true {
            forceTaken = true
            return true
        }
        return false
    }

    /// Peek Note, on top of a link's right-click menu: the peek a force click
    /// opens, for every trackpad and mouse. Nil off a link.
    func peekItem(for event: NSEvent) -> NSMenuItem? {
        let point = convert(event.locationInWindow, from: nil)
        guard let target = attribute(.macLink, at: point) as? String else { return nil }
        // The hover card due for this link would open as the menu closes, over the peek.
        dropHoverCard()
        let peek = NSMenuItem(title: "Peek Note", action: #selector(peekAction(_:)), keyEquivalent: "")
        peek.target = self
        peek.representedObject = PeekRequest(target: target, rect: linkGlyphs(at: point).pointed)
        return peek
    }

    private final class PeekRequest: NSObject {
        let target: String
        let rect: NSRect
        init(target: String, rect: NSRect) { self.target = target; self.rect = rect }
    }

    @objc private func peekAction(_ item: NSMenuItem) {
        guard let request = item.representedObject as? PeekRequest else { return }
        onForceLink?(request.target, request.rect)
    }
}
