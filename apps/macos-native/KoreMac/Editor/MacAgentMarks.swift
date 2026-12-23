import AppKit

/// Agents in an open note (Tauri's agent-live-plugin.ts and
/// agent-show-plugin.ts). The lines an agent wrote arrive as ink, wiped in
/// left to right in the accent and drying into the page's own colour. Lines in
/// a row by one agent then wear one quiet mark, its logo after the first of
/// them: while AgentInk remembers the run, or for good with Show who wrote
/// each line (LineAuthors). Any of them says who and when under a resting
/// pointer; an open mark dims the rest of the page. Passages an agent shows
/// are lit by a pen, swept in under the words. All of it is laid over or under
/// the text and none is written to the file: the note stays the person's page.
@MainActor
final class MacAgentMarks {
    /// What one agent wrote here this sitting.
    private struct Written {
        let agent: AgentPresence
        let writes: [AgentPresence.Write]
        /// The note's writer now, not one that moved on to another note.
        let isHere: Bool
        var lines: [NSRange]
    }

    /// Lines in a row that a run still inked wrote here.
    private struct Inked {
        let run: AgentRun
        /// Its place among the run's.
        let index: Int
        let why: String?
        var first: NSRange
        var range: NSRange
    }

    /// One mark to lay after a line.
    private struct Mark {
        enum ID: Hashable { case wrote(String), inked(String, Int), signed(Int), shows }
        let id: ID
        let agent: String
        let kind: AgentMark.Kind
        let after: NSRange
        /// The lines it speaks for: a pointer resting on one names the agent.
        let lines: [NSRange]
        /// What stays lit while it is open: all that its Undo takes back here.
        let lit: [NSRange]
    }

    private let path: String
    private unowned let session: EditorSession
    private var view: MacNoteTextView? { session.textView }
    private var watches: [NSObjectProtocol] = []

    private var written: [Written] = []
    private var inked: [Inked] = []
    private var signed: [LineAuthors.Block] = []
    private var show: AgentShowRequest?
    private var passages: [NSRange] = []
    /// The request the note already scrolled to, and the one its pen swept.
    private var scrolledTo = 0
    private var sweptFor = 0
    /// Writes whose ink has played, or that were here before the note opened.
    private var played = Set<Int>()

    private var hosts: [Mark.ID: AgentMarkHost] = [:]
    private var strokes: [AgentPenStroke] = []
    private var inks: [AgentInkView] = []
    /// The marks as last laid, and the one that is open.
    private var laid: [Mark] = []
    private var open: Mark.ID?
    private var dim: AgentDim?
    private let name = MacAgentLineName()

    /// How long after a write its lines still count as arriving. The log is
    /// read once a second and the file reloads after it.
    private static let freshMs: Int64 = 5_000

    init(path: String, session: EditorSession) {
        self.path = path
        self.session = session
        watches = [
            NotificationCenter.default.addObserver(forName: .koreAgentsChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            },
            NotificationCenter.default.addObserver(forName: .koreAgentInkChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.update()
                    self?.session.refreshInk()
                }
            },
        ]
    }

    deinit {
        for watch in watches { NotificationCenter.default.removeObserver(watch) }
    }

    // MARK: What there is to draw

    /// Nothing to draw and nothing drawn.
    private var isIdle: Bool {
        show == nil && written.isEmpty && inked.isEmpty && signed.isEmpty && hosts.isEmpty && strokes.isEmpty && laid.isEmpty
    }

    /// Where the runs still inked wrote, which say more than `signed` can.
    var inkedRanges: [NSRange] { inked.map(\.range) }

    /// Who wrote the other lines, read from the vault's history.
    func signed(_ blocks: [LineAuthors.Block]) {
        guard blocks != signed else { return }
        signed = blocks
        view?.placeEmbedsSoon(updateTitle: false)
    }

    /// Reads the agents' picture against the text as it is now. Free while
    /// no agent touched this note.
    func update() {
        guard let view, let agents = MacSession.current?.agents else { return }
        let writers = agents.picture.filter { agent in agent.writes.contains { $0.path == path } }
        show = agents.shown.flatMap { $0.path == path ? $0 : nil }
        let runs = AgentInk.shared.runs(touching: path)
        guard !isIdle || show != nil || !writers.isEmpty || !runs.isEmpty else { return }
        let text = view.string
        var stretches: [String: Int] = [:]
        inked = AgentInk.stretches(of: runs, in: path, text: text).map { stretch in
            let index = stretches[stretch.run.id, default: 0]
            stretches[stretch.run.id] = index + 1
            return Inked(run: stretch.run, index: index, why: stretch.whys.isEmpty ? nil : stretch.whys.joined(separator: " · "), first: stretch.first, range: stretch.range)
        }
        passages = show.map { AgentActivity.passageRanges(in: text, passages: $0.passages) } ?? []
        written = writers.compactMap { agent in
            let writes = agent.writes.filter { $0.path == path }
            let lines = AgentActivity.lineRanges(in: text, lines: writes.flatMap(\.lines))
            return lines.isEmpty ? nil : Written(agent: agent, writes: writes, isHere: agent.isWriting(in: path), lines: lines)
        }
        view.placeEmbedsSoon(updateTitle: false)
    }

    /// The text was replaced whole (the file changed on disk).
    func textReplaced() {
        clearInk()
        name.hide()
        update()
    }

    /// An edit about to be made: marks ride along until the text is read again.
    func edited(_ range: NSRange, _ replacement: String?) {
        guard let length = replacement.map({ ($0 as NSString).length }) else { return }
        func follow(_ place: inout NSRange) { place = place.following(range, replacedBy: length) }
        for index in written.indices { for line in written[index].lines.indices { follow(&written[index].lines[line]) } }
        for index in inked.indices { follow(&inked[index].first); follow(&inked[index].range) }
        for index in signed.indices { follow(&signed[index].first); follow(&signed[index].range) }
    }

    /// The person typed here: what an agent was showing has done its work.
    func typed() {
        clearInk()
        name.hide()
        if show != nil { MacSession.current?.agents.dismissShown() }
    }

    /// Esc closes an open mark, else puts away what an agent shows here;
    /// false when there is neither.
    func dismissShown() -> Bool {
        if let open, let host = hosts[open] {
            host.rootView.state.close()
            return true
        }
        guard show != nil else { return false }
        MacSession.current?.agents.dismissShown()
        return true
    }

    // MARK: Drawing it

    /// Lays everything where the text is now: after an edit, a scroll or a
    /// new width, once the text is laid out.
    func place() {
        guard !isIdle, let view else { return }
        laid = marks(in: view.string as NSString)
        // Before the page is measured: right after the note got shorter (an
        // Undo) there is no page to measure, and nothing asks again.
        clearGone(but: Set(laid.map(\.id)))
        guard let visible = view.embedRange else { return }
        placePen(in: view, visible)
        playInk(in: view, visible)
        place(laid, in: view, visible)
        placeDim(in: view, visible)
    }

    /// What lies over the text now, for its pointer and for VoiceOver.
    var views: [NSView] { strokes + Array(hosts.values) + [name.view].compactMap { $0 } }

    /// Takes away the marks and the pen of what is no longer there.
    private func clearGone(but kept: Set<Mark.ID>) {
        if !kept.contains(.shows) { clearPen() }
        if let open, !kept.contains(open) { self.open = nil }
        if kept.isEmpty { name.hide() }
        if open == nil { clearDim() }
        for (id, host) in hosts where !kept.contains(id) {
            host.removeFromSuperview()
            hosts[id] = nil
        }
    }

    /// The marks to lay, one to a line: who is writing there now, else the
    /// ink's, which knows when and why, else what was written this sitting,
    /// else what the history says.
    private func marks(in text: NSString) -> [Mark] {
        let writing = written.filter(\.isHere).compactMap { one in
            one.lines.last.map { Mark(id: .wrote(one.agent.agent), agent: one.agent.agent, kind: .writing, after: $0, lines: [], lit: []) }
        }
        let ink = inked.compactMap { one -> Mark? in
            guard !writing.contains(where: { $0.agent == one.run.agent && one.range.touches($0.after) }) else { return nil }
            let run = inked.filter { $0.run.id == one.run.id }.map(\.range)
            return Mark(id: .inked(one.run.id, one.index), agent: one.run.agent, kind: .inked(one.run, why: one.why), after: one.first, lines: [one.range], lit: run)
        }
        let settled = written.filter { !$0.isHere }.compactMap { one -> Mark? in
            guard let first = one.lines.first, !inked.contains(where: { $0.range.touches(first) }) else { return nil }
            return Mark(id: .wrote(one.agent.agent), agent: one.agent.agent, kind: .written(one.writes), after: first, lines: one.lines, lit: one.lines)
        }
        let past = signed.enumerated().map { index, one -> Mark in
            Mark(id: .signed(index), agent: one.agent, kind: .signed(atMs: one.atMs), after: one.first, lines: [one.range], lit: [one.range])
        }
        var lines = Set<Int>()
        var marks = (writing + ink + settled + past).filter { mark in
            let end = min(mark.after.location, text.length)
            return lines.insert(text.lineRange(for: NSRange(location: end, length: 0)).location).inserted
        }
        if let show, let last = passages.last {
            marks.append(Mark(id: .shows, agent: show.agent, kind: .showing, after: last, lines: [], lit: []))
        }
        return marks
    }

    private func place(_ marks: [Mark], in view: MacNoteTextView, _ visible: NSRange) {
        for mark in marks {
            guard let spot = self.spot(for: mark, in: view, visible) else {
                hosts[mark.id]?.isHidden = true
                continue
            }
            let resting = AgentMark.restingWidth(mark.kind)
            let x = min(spot.x, view.bounds.maxX - resting)
            // Opens after the line when the page has the room, else under it;
            // a table or code keeps its own lines clear.
            let fits = x + AgentMark.openWidth <= view.bounds.maxX
            let opens: AgentMark.Side = fits ? .after : spot.boxed ? .above : .below
            let root = AgentMark(agent: mark.agent, kind: mark.kind, opens: opens, state: hosts[mark.id]?.rootView.state ?? state(for: mark.id))
            let host = hosts[mark.id] ?? AgentMarkHost(rootView: root)
            // Scrolling lays it again and again: SwiftUI hears only a change.
            if host.rootView != root { host.rootView = root }
            if host.superview == nil {
                view.addSubview(host)
                hosts[mark.id] = host
            }
            host.isHidden = false
            let row = AgentMark.row
            var frame = NSRect(x: x, y: spot.midY - row / 2, width: min(AgentMark.widest, view.bounds.maxX - x), height: row)
            if opens != .after {
                frame.size = NSSize(width: min(AgentMark.widest, x + resting), height: 2 * row)
                frame.origin.x = x + resting - frame.width
                if opens == .above { frame.origin.y -= row }
            }
            if host.frame != frame { host.frame = frame }
        }
    }

    /// Where a mark goes: after the words of its line, or outside a table's or
    /// code's top right corner; nil while that line is out of sight.
    private func spot(for mark: Mark, in view: MacNoteTextView, _ visible: NSRange) -> (x: CGFloat, midY: CGFloat, boxed: Bool)? {
        guard visible.touches(mark.after) else { return nil }
        let text = view.string as NSString
        let boxed = mark.after.length > 0 && NSMaxRange(mark.after) <= text.length
            && (text.character(at: mark.after.location) == 124 || session.styler.fences.contains { NSLocationInRange(mark.after.location, $0) })
        guard boxed, let block = mark.lines.first, let container = view.textContainer else {
            return view.wordBoxes(for: mark.after).last.map { ($0.maxX + MacTokens.space1, $0.midY, false) }
        }
        // A fence's own line does not show: the first line that does.
        guard let box = view.wordBoxes(for: NSIntersectionRange(block, visible)).first else { return nil }
        return (view.textContainerOrigin.x + container.size.width - container.lineFragmentPadding + MacTokens.space1, box.midY, true)
    }

    // MARK: An open mark

    private func state(for id: Mark.ID) -> AgentMarkState {
        AgentMarkState { [weak self] isOpen in
            guard let self, isOpen || self.open == id else { return }
            self.open = isOpen ? id : nil
            self.name.hide()
            guard let view = self.view, let visible = view.embedRange else { return }
            self.placeDim(in: view, visible)
        } leave: { [weak self] in
            guard let view = self?.view else { return }
            view.window?.makeFirstResponder(view)
        }
    }

    /// The page steps back around the lines the open mark is about.
    private func placeDim(in view: MacNoteTextView, _ visible: NSRange) {
        guard let open, let host = hosts[open], !host.isHidden, let mark = laid.first(where: { $0.id == open }), !mark.lit.isEmpty else { return clearDim() }
        let bands = mark.lit.compactMap { range -> ClosedRange<CGFloat>? in
            let boxes = view.wordBoxes(for: NSIntersectionRange(range, visible))
            guard let first = boxes.first, let last = boxes.last else { return nil }
            return (first.minY - MacTokens.space1)...(max(first.maxY, last.maxY) + MacTokens.space1)
        }
        let cover = dim ?? AgentDim()
        // Over the text, its cards and the other marks, under the open one.
        for (id, other) in hosts { other.layer?.zPosition = id == open ? 3 : 0 }
        if dim == nil {
            cover.layer?.zPosition = 2
            view.addSubview(cover)
            dim = cover
            cover.fade(in: true)
        }
        // Past the edges: a scroll draws before it is laid again.
        cover.frame = view.visibleRect.insetBy(dx: 0, dy: -view.visibleRect.height / 2).intersection(view.bounds)
        cover.bands = bands
    }

    private func clearDim() {
        dim?.fade(in: false)
        dim = nil
    }

    // MARK: Who wrote this line

    /// The pointer over the text, nil once it is on something else: resting on
    /// a line an agent wrote, it reads who and when at the line's end.
    func pointer(at point: NSPoint?) {
        guard !laid.isEmpty, open == nil, let view, let point, let (line, mark) = signedLine(at: point, in: view) else { return name.hide() }
        name.rest(on: line) { [weak self] in
            guard let self, let view = self.view, let box = view.wordBoxes(for: line).last else { return nil }
            let marked = NSLocationInRange(mark.after.location, line) && self.hosts[mark.id]?.isHidden == false
            return .init(agent: mark.agent, words: AgentMark.who(mark.agent, mark.kind), after: box, marked: marked, page: view)
        }
    }

    private func signedLine(at point: NSPoint, in view: MacNoteTextView) -> (NSRange, Mark)? {
        let text = view.string as NSString
        let line = text.lineRange(for: NSRange(location: min(view.characterIndexForInsertion(at: point), text.length), length: 0))
        guard let mark = laid.first(where: { $0.lines.contains { NSIntersectionRange($0, line).length > 0 } }) else { return nil }
        let boxes = view.wordBoxes(for: line)
        // Past the last line, the nearest one is not the one under the pointer.
        guard let first = boxes.first, let last = boxes.last, point.y >= first.minY - MacTokens.space1, point.y <= last.maxY + MacTokens.space1 else { return nil }
        return (line, mark)
    }

    // MARK: The pen

    private func placePen(in view: MacNoteTextView, _ visible: NSRange) {
        guard let show, let first = passages.first else { return clearPen() }
        // A note still opening has no height to find the middle of.
        if scrolledTo != show.id, let page = view.enclosingScrollView?.contentView, page.bounds.height > 0 {
            scrolledTo = show.id
            showInMiddle(first)
        }
        let boxes = passages.filter(visible.touches).flatMap { view.wordBoxes(for: $0) }
        while strokes.count > boxes.count { strokes.removeLast().removeFromSuperview() }
        while strokes.count < boxes.count {
            let stroke = AgentPenStroke(agent: show.agent)
            // Under the words, never over them.
            view.addSubview(stroke, positioned: .below, relativeTo: nil)
            strokes.append(stroke)
        }
        for (stroke, box) in zip(strokes, boxes) {
            let frame = box.insetBy(dx: -2, dy: -1)
            if stroke.frame != frame { stroke.frame = frame }
        }
        guard sweptFor != show.id, !strokes.isEmpty else { return }
        sweptFor = show.id
        guard !MacTokens.reduceMotion else { return }
        FrameMeter.shared.hold(for: AgentPenStroke.sweep)
        strokes.forEach { $0.sweepIn() }
    }

    /// Brings `range` to the middle of the page; the caret stays where the
    /// person left it.
    private func showInMiddle(_ range: NSRange) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let view = self.view, NSMaxRange(range) <= (view.string as NSString).length else { return }
            if let zoomed = self.session.styler.zoom, !NSLocationInRange(range.location, zoomed) { self.session.zoom(into: nil) }
            // TextKit lays the passage out first: far away, its place is only a guess.
            view.scrollRangeToVisible(range)
            view.textLayoutManager?.textViewportLayoutController.layoutViewport()
            view.layoutSubtreeIfNeeded()
            // A day of the stream is as tall as its text: the stream scrolls.
            let own = view.enclosingScrollView
            guard let page = view.embedded ? own?.superview?.enclosingScrollView : own, let words = view.wordBoxes(for: range).first else { return }
            page.glide(to: page.contentView.convert(words, from: view).midY - page.contentView.bounds.height / 2)
        }
    }

    private func clearPen() {
        strokes.forEach { $0.removeFromSuperview() }
        strokes = []
    }

    // MARK: The ink

    /// Each write's lines play once, when they are first on the page.
    private func playInk(in view: MacNoteTextView, _ visible: NSRange) {
        let now = AgentActivityFeed.shared.now()
        for write in written.flatMap(\.writes) where !played.contains(write.id) {
            guard now - write.atMs < Self.freshMs, !MacTokens.reduceMotion else {
                played.insert(write.id)
                continue
            }
            let ranges = AgentActivity.lineRanges(in: view.string, lines: write.lines)
            // Not on the page yet: the file is still being read again.
            guard !ranges.isEmpty else { continue }
            played.insert(write.id)
            for range in ranges where visible.touches(range) {
                guard let ink = AgentInkView(of: range, in: view) else { continue }
                view.addSubview(ink)
                inks.append(ink)
                ink.play { [weak self, weak ink] in
                    ink?.removeFromSuperview()
                    self?.inks.removeAll { $0 === ink }
                }
            }
            FrameMeter.shared.hold(for: AgentInkView.duration)
        }
    }

    private func clearInk() {
        inks.forEach { $0.removeFromSuperview() }
        inks = []
    }
}

private extension NSRange {
    /// Shares a character with `other`, or stands at its edge.
    func touches(_ other: NSRange) -> Bool { other.location <= NSMaxRange(self) && location <= NSMaxRange(other) }

    /// Where this range is once `edit` was replaced by `length` characters.
    func following(_ edit: NSRange, replacedBy length: Int) -> NSRange {
        let delta = length - edit.length
        if edit.location > NSMaxRange(self) { return self }
        if edit.location < location, NSMaxRange(edit) <= location { return NSRange(location: location + delta, length: self.length) }
        return NSRange(location: Swift.min(location, edit.location), length: Swift.max(0, self.length + delta))
    }
}

private extension MacNoteTextView {
    /// The words of `range`, one box per line it runs over, in view
    /// coordinates: as tall as the letters, not the line's leading.
    func wordBoxes(for range: NSRange) -> [NSRect] {
        guard let storage = textStorage, let layout = textLayoutManager, let content = layout.textContentManager else { return [] }
        var words = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        while words.length > 0, (storage.string as NSString).character(at: NSMaxRange(words) - 1) == 10 { words.length -= 1 }
        var font: NSFont?
        storage.enumerateAttribute(.font, in: words) { value, _, _ in
            if let value = value as? NSFont, value.pointSize > font?.pointSize ?? 1 { font = value }
        }
        // No letter of it shows: folded away.
        guard let font, let start = content.location(content.documentRange.location, offsetBy: words.location),
              let end = content.location(start, offsetBy: words.length), let span = NSTextRange(location: start, end: end) else { return [] }
        var boxes: [NSRect] = []
        layout.enumerateTextSegments(in: span, type: .standard, options: [.rangeNotRequired]) { _, frame, baseline, _ in
            guard frame.width > 1 else { return true }
            let box = NSRect(x: frame.minX, y: frame.minY + baseline - font.ascender, width: frame.width, height: font.ascender - font.descender)
                .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            // One line can come in pieces (a link, bold words): one box.
            if let last = boxes.last, abs(last.minY - box.minY) < 1 { boxes[boxes.count - 1] = last.union(box) } else { boxes.append(box) }
            return true
        }
        return boxes
    }
}
