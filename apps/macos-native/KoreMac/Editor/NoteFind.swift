import AppKit

/// Find in one open note (Tauri's note-find-provider.tsx over Meowdown's
/// search): every match washed in the text, the one it is on brighter, and
/// steps that open what hides the next one: a closed page, a folded section.
/// While the words are typed it only goes to matches in sight.
@MainActor @Observable
final class NoteFind {
    @ObservationIgnored private(set) weak var session: EditorSession?
    private(set) var words = NSPasteboard(name: .find).string(forType: .string) ?? ""
    private(set) var matches = NoteMatches()
    /// The match it is on, by its place in `matches`.
    private(set) var active: Int?
    /// Goes up when ⌘F asks for the field again, its words selected.
    var focusRequest = 0

    /// The selection as Find left it: moved since, the next step starts there.
    @ObservationIgnored private var selection = NSRange()
    /// The characters whose matches wear their wash now.
    @ObservationIgnored private var painted: NSRange?
    @ObservationIgnored private var pending: DispatchWorkItem?
    /// How far past the screen the washes reach, in characters.
    private static let overdraw = 4_000

    private var view: MacNoteTextView? { session?.textView }
    private var activeRange: NSRange? { active.map { matches.ranges[$0] } }

    init(_ session: EditorSession) {
        self.session = session
        session.styler.onTailStyled = { [weak self] in MainActor.assumeIsolated { self?.noteChanged() } }
        search(words)
    }

    /// The field's words changed: on the first match in sight from the caret on.
    func search(_ words: String) {
        self.words = words
        guard let view, let text = view.textStorage?.string as NSString? else { return }
        selection = view.selectedRange()
        read()
        let shown = matches.ranges.indices.filter { !isTuckedAway(matches.ranges[$0], in: text) }
        active = shown.first { matches.ranges[$0].location >= selection.location } ?? shown.first
        repaint()
        if let activeRange { scroll(to: activeRange) }
    }

    /// The next match or the one before, opening what hides it.
    func step(forward: Bool) {
        guard let view else { return }
        keepWords()
        if pending != nil { refresh() }
        var place = view.selectedRange() == selection ? activeRange ?? selection : view.selectedRange()
        // What a page hides of its own (a link's address) is known once it is
        // open: such a match is passed over for the one after it.
        for _ in matches.ranges.indices {
            guard let next = matches.step(from: place, forward: forward) else { break }
            place = matches.ranges[next]
            show(place)
            read()
            active = matches.ranges.firstIndex(of: place)
            if active != nil { break }
        }
        selection = view.selectedRange()
        repaint()
        if let activeRange { scroll(to: activeRange) } else { NSSound.beep() }
    }

    /// The bar closes; Escape leaves the match selected and the keys in the note.
    func close(returnKeys: Bool) {
        keepWords()
        if pending != nil { refresh() }
        let last = view?.selectedRange() == selection ? activeRange : nil
        matches = NoteMatches()
        active = nil
        repaint()
        session?.styler.onTailStyled = nil
        if MacSession.current?.noteFind === self { MacSession.current?.noteFind = nil }
        guard returnKeys, let view else { return }
        if let last { view.setSelectedRange(last) }
        view.window?.makeFirstResponder(view)
    }

    /// The note's text, or what of it is hidden, changed under the search:
    /// read again a beat behind, never on the key itself.
    func noteChanged() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func refresh() {
        pending?.cancel()
        pending = nil
        let place = activeRange
        read()
        // An edit above moved it: the same words, a little further on.
        active = place.flatMap { place in matches.ranges.firstIndex { $0.location >= place.location } ?? matches.ranges.indices.last }
        repaint()
    }

    /// The words stay for the next Find, here and in the other apps (macOS's find pasteboard).
    private func keepWords() {
        let board = NSPasteboard(name: .find)
        guard !words.isEmpty, board.string(forType: .string) != words else { return }
        board.clearContents()
        board.setString(words, forType: .string)
    }

    // MARK: Matches

    private func read() {
        guard let session, let storage = view?.textStorage else { return }
        let properties = session.styler.frontmatter, text = storage.string as NSString
        matches = NoteMatches(of: words, in: text) { hit in
            if let properties, NSIntersectionRange(hit, properties).length > 0 { return true }
            // A long note's end not styled yet wears what it wore before.
            if let tail = session.styler.tail, hit.location >= tail { return false }
            return !self.isTuckedAway(hit, in: text) && !Self.shows(hit, in: storage)
        }
    }

    /// Out of sight, but a step can bring it back: in a closed page, under a
    /// folded heading or bullet, or outside the page being read.
    private func isTuckedAway(_ hit: NSRange, in text: NSString) -> Bool {
        guard let styler = session?.styler else { return false }
        if let zoom = styler.zoom, !NSLocationInRange(hit.location, zoom) { return true }
        return styler.pages.contains { NSLocationInRange(hit.location, $0.block) }
            || styler.fold(hiding: hit.location, in: text) != nil
    }

    /// Whether any letter of it is drawn: Markdown's own signs are not, nor
    /// the lines a card stands for.
    private static func shows(_ hit: NSRange, in storage: NSAttributedString) -> Bool {
        if let row = (storage.attribute(.macTable, at: hit.location, effectiveRange: nil) as? MacTableRow)?.cells {
            // A row in cells: its own line is folded away, its words are theirs.
            let start = (storage.string as NSString).paragraphRange(for: hit).location
            return row.cells.contains { cell in
                let inside = NSIntersectionRange(NSRange(location: hit.location - start, length: hit.length), cell.range)
                return inside.length > 0 && shows(NSRange(location: inside.location - cell.range.location, length: inside.length), in: cell.text)
            }
        }
        var shown = false
        storage.enumerateAttributes(in: hit) { attributes, _, stop in
            guard (attributes[.font] as? NSFont)?.pointSize ?? 1 >= 1, attributes[.foregroundColor] as? NSColor != .clear else { return }
            shown = true
            stop.pointee = true
        }
        return shown
    }

    private func show(_ hit: NSRange) {
        guard let session, let view, let storage = view.textStorage else { return }
        let styler = session.styler
        if let zoom = styler.zoom, !NSLocationInRange(hit.location, zoom) { session.zoom(into: nil, focus: false) }
        session.openPage(hiding: hit.location)
        // Folds nest: each one opened may leave another over the match.
        while let fold = styler.fold(hiding: hit.location, in: storage.string as NSString) {
            let line = BlockModel.line(at: fold.location - 1, in: storage.string as NSString)
            if !session.foldBullet(line: line, open: true) { styler.toggleFold(at: line.location, in: storage, open: true) }
            guard styler.fold(hiding: hit.location, in: storage.string as NSString) != fold else { break }
        }
        styler.styleTail(through: NSMaxRange(hit))
    }

    private func scroll(to hit: NSRange) {
        guard let session, let view else { return }
        session.styler.styleTail(through: NSMaxRange(hit))
        view.scrollRangeToVisible(hit)
        // The other matches there, now rather than with the next layout.
        defer {
            view.textLayoutManager?.textViewportLayoutController.layoutViewport()
            paint()
        }
        guard !session.embedded, let scroll = view.enclosingScrollView else { return }
        // Clear of the bar over the page's top.
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        guard let top = view.glyphRect(for: hit)?.minY, top < scroll.contentView.bounds.minY + MacTokens.titleBar else { return }
        scroll.glide(to: top - MacTokens.titleBar - MacTokens.space8)
    }

    // MARK: The washes

    private func repaint() {
        painted = nil
        paint()
    }

    /// Washes the matches on screen and a little past it, asked again after
    /// every layout and scroll: free while the screen stays in what it painted.
    func paint() {
        guard let view, let storage = view.textStorage, let layout = view.textLayoutManager, let content = layout.textContentManager,
              let shown = view.embedRange else { return }
        if let painted, NSUnionRange(painted, shown) == painted { return }
        let start = max(0, shown.location - Self.overdraw)
        let span = NSRange(location: start, length: min(storage.length, NSMaxRange(shown) + Self.overdraw) - start)
        painted = span
        for key in [NSAttributedString.Key.backgroundColor, .foregroundColor] { layout.removeRenderingAttribute(key, for: layout.documentRange) }
        // The match it is on wears its wash however far it is: Find goes there
        // next, and the text is drawn on arrival, before this is asked again.
        for (index, hit) in matches.ranges.enumerated() where index == active || NSIntersectionRange(hit, span).length > 0 {
            guard let from = content.location(content.documentRange.location, offsetBy: hit.location),
                  let to = content.location(from, offsetBy: hit.length), let range = NSTextRange(location: from, end: to) else { continue }
            layout.addRenderingAttribute(.backgroundColor, value: index == active ? MacTokens.foundActiveNS : MacTokens.foundNS, for: range)
            if index == active { layout.addRenderingAttribute(.foregroundColor, value: MacTokens.onFoundNS, for: range) }
        }
        Self.redraw(view)
    }

    /// The text is drawn in views of its own under the text view.
    private static func redraw(_ view: NSView) {
        view.needsDisplay = true
        view.subviews.forEach(redraw)
    }
}
