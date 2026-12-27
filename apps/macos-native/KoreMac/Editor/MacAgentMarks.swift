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
    /// A mark to lay after a line.
    private struct Mark {
        enum ID: Hashable { case writing(String), block(Int), shows }
        let id: ID
        let agent: String
        let kind: AgentMark.Kind
        let line: NSRange
        /// Its line is part of a table or a code block: it stands outside it.
        var boxed = false
    }

    private let path: String
    private unowned let session: EditorSession
    private var view: MacNoteTextView? { session.textView }
    private var watches: [NSObjectProtocol] = []

    /// Who wrote the lines, as the vault's history says; nil unless asked for.
    var history: LineWriters? { didSet { if history != oldValue { update() } } }
    private let reader: AgentBlockReader
    /// The agents' blocks, each under a number it keeps while the text changes
    /// around it.
    private var blocks: [(id: Int, block: AgentBlock)] = []
    private var lastId = 0

    /// What agents wrote here this sitting, by agent.
    private var writes: [String: [AgentPresence.Write]] = [:]
    /// Who is writing here now, and the last line it wrote.
    private var writing: [(agent: String, line: NSRange)] = []
    private var show: AgentShowRequest?
    private var passages: [NSRange] = []
    /// The request the note already scrolled to, and the one its pen swept.
    private var scrolledTo = 0
    private var sweptFor = 0
    /// Writes whose ink has played, or that were here before the note opened.
    private var played = Set<Int>()

    private var hosts: [Mark.ID: AgentMarkHost] = [:]
    /// The marks on the page now.
    private var laid: [Mark] = []
    private var strokes: [AgentPenStroke] = []
    private var inks: [AgentInkView] = []
    private var open: Mark.ID?
    private var dim: AgentDim?
    private let name = MacAgentLineName()
    /// Where the line under the pointer is, top to bottom.
    private var pointed: ClosedRange<CGFloat>?

    /// How long after a write its lines still count as arriving. The log is
    /// read once a second and the file reloads after it.
    private static let freshMs: Int64 = 5_000
    private static let dayMs: Int64 = 86_400_000

    init(path: String, session: EditorSession) {
        self.path = path
        self.session = session
        reader = AgentBlockReader(path: path)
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
    private var isIdle: Bool { show == nil && writes.isEmpty && blocks.isEmpty && hosts.isEmpty && strokes.isEmpty && name.view == nil }

    /// Reads the agents' picture against the text as it is now. Free while
    /// no agent touched this note.
    func update() {
        guard let view, let agents = MacSession.current?.agents else { return }
        let writers = agents.picture.filter { agent in agent.writes.contains { $0.path == path } }
        let runs = AgentInk.shared.runs(touching: path)
        show = agents.shown.flatMap { $0.path == path ? $0 : nil }
        guard !isIdle || !writers.isEmpty || !runs.isEmpty || history != nil else { return }
        let text = view.string
        writes = Dictionary(uniqueKeysWithValues: writers.map { agent in (agent.agent, agent.writes.filter { $0.path == path }) })
        writing = writers.filter { $0.isWriting(in: path) }.compactMap { agent in
            AgentActivity.lineRanges(in: text, lines: writes[agent.agent, default: []].flatMap(\.lines)).last.map { (agent.agent, $0) }
        }
        passages = show.map { AgentActivity.passageRanges(in: text, passages: $0.passages) } ?? []
        readBlocks(of: text, runs)
        view.placeEmbedsSoon(updateTitle: false)
    }

    /// Who wrote which lines of `text`: the runs still inked, which know when
    /// and why, else a write of this sitting, else the history. A text that
    /// changes before they are read keeps its blocks: `update` follows typing.
    private func readBlocks(of text: String, _ runs: [AgentRun]) {
        var others: [@Sendable () -> LineWriters] = []
        let live = liveWriters()
        if !live.isEmpty {
            others.append { LineWriters(text) { _, line in live[line.trimmingCharacters(in: .whitespaces)] } }
        }
        if let history { others.append { history } }
        guard !runs.isEmpty || !others.isEmpty else {
            reader.cancel()
            blocks = []
            return
        }
        reader.read(text, runs: runs, others: others) { [weak self] found in
            guard let self, let view = self.view, view.string == text else { return }
            self.blocks = found.map { block in
                if let same = self.blocks.first(where: { $0.block.agent == block.agent && $0.block.range.location == block.range.location }) { return (id: same.id, block: block) }
                self.lastId += 1
                return (id: self.lastId, block: block)
            }
            view.placeEmbedsSoon(updateTitle: false)
        }
    }

    /// The writes of this sitting that no run holds yet, by the words of
    /// their lines: a run says more, and one that was kept is settled.
    private func liveWriters() -> [String: LineWriter] {
        let runs = AgentInk.shared.touches(of: path), now = AgentActivityFeed.shared.now()
        var found: [String: LineWriter] = [:]
        for (agent, writes) in writes {
            let name = AgentIdentity(agent).name
            let known = runs.filter { AgentIdentity($0.agent).name == name }.map(\.endMs).max() ?? 0
            for write in writes where write.atMs > known + 1000 && now - write.atMs < Self.dayMs {
                for line in write.lines where AgentActivity.isTelling(line) { found[line] = LineWriter(agent: agent, atMs: write.atMs, source: .live) }
            }
        }
        return found
    }

    /// The text was replaced whole (the file changed on disk).
    func textReplaced() {
        clearInk()
        hideName()
        update()
    }

    /// An edit about to be made: marks ride along until the text is read again.
    func edited(_ range: NSRange, _ replacement: String?) {
        guard let replacement else { return }
        blocks = blocks.compactMap { one in [one.block].moved(by: range, to: replacement).first.map { (id: one.id, block: $0) } }
        let delta = (replacement as NSString).length - range.length
        for index in writing.indices where writing[index].line.location >= NSMaxRange(range) { writing[index].line.location += delta }
        for index in passages.indices where passages[index].location >= NSMaxRange(range) { passages[index].location += delta }
    }

    /// The person typed here: what an agent was showing has done its work.
    func typed() {
        clearInk()
        hideName()
        if show != nil { MacSession.current?.agents.dismissShown() }
    }

    /// Esc closes an open mark, else puts away what an agent shows here;
    /// false when there is neither.
    func escape() -> Bool {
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
        guard !isIdle, let view, let text = view.textStorage?.mutableString else { return }
        pointed = nil
        // Right after the note got shorter (an Undo) there is no page to
        // measure, and nothing asks again: what is gone leaves first.
        clearGone()
        guard let visible = view.embedRange else { return }
        placePen(in: view, visible)
        playInk(in: view, visible)
        place(marks(in: text, view, visible), in: view)
        placeDim(in: view, visible)
    }

    /// What lies over the text now, for its pointer and for VoiceOver.
    var views: [NSView] { strokes + Array(hosts.values) + [name.view].compactMap { $0 } }

    /// Takes away the marks and the pen of what is no longer there.
    private func clearGone() {
        let kept = Set(blocks.map { Mark.ID.block($0.id) } + writing.map { .writing($0.agent) } + (passages.isEmpty ? [] : [.shows]))
        if !kept.contains(.shows) { clearPen() }
        if blocks.isEmpty { hideName() }
        if let open, !kept.contains(open) {
            self.open = nil
            clearDim()
        }
        for (id, host) in hosts where !kept.contains(id) {
            host.removeFromSuperview()
            hosts[id] = nil
        }
    }

    /// The marks to lay in `visible`, one to a line: who is writing there
    /// now, else the newest block's.
    private func marks(in text: NSString, _ view: MacNoteTextView, _ visible: NSRange) -> [Mark] {
        var marks = writing.filter { visible.touches($0.line) }.map { Mark(id: .writing($0.agent), agent: $0.agent, kind: .writing, line: $0.line) }
        var worn = Set(marks.map(\.line.location))
        let reach = withTail(of: visible, in: text)
        let near = blocks.filter { one in
            // Its writing sign speaks for what an agent is writing.
            reach.touches(one.block.range) && !writing.contains { $0.agent == one.block.agent && (one.block.isLive || one.block.range.touches($0.line)) }
        }
        for one in near.sorted(by: { $0.block.atMs > $1.block.atMs }) {
            guard let (line, boxed) = markedLine(of: one.block, in: text, view, visible), visible.touches(line), worn.insert(line.location).inserted else { continue }
            marks.append(Mark(id: .block(one.id), agent: one.block.agent, kind: .settled(settled(one.block)), line: line, boxed: boxed))
        }
        if let show, let last = passages.last {
            marks.append(Mark(id: .shows, agent: show.agent, kind: .showing, line: last))
        }
        return marks
    }

    /// `visible` and the rest of the table, callout or code it ends in: what an
    /// agent wrote further down that piece has its mark up here, on its top.
    private func withTail(of visible: NSRange, in text: NSString) -> NSRange {
        let foot = NSMaxRange(visible)
        guard foot <= text.length, blocks.contains(where: { $0.block.range.location > foot }),
              let piece = BlockModel.whole(at: text.lineRange(for: NSRange(location: foot, length: 0)), in: text, fences: session.styler.fences),
              visible.touches(piece) else { return visible }
        return NSUnionRange(visible, piece)
    }

    /// The first line of `block` that shows, or the first of the table, callout or code
    /// that line is in, which reads as one piece, until that one scrolls off
    /// the top; nil when all of it is folded away.
    private func markedLine(of block: AgentBlock, in text: NSString, _ view: MacNoteTextView, _ visible: NSRange) -> (line: NSRange, boxed: Bool)? {
        for line in block.lines where NSMaxRange(line.range) <= text.length {
            // As it stands now: Return at its end leaves the mark on the words.
            let whole = text.lineRange(for: NSRange(location: line.range.location, length: 0))
            guard let box = BlockModel.whole(at: whole, in: text, fences: session.styler.fences) else {
                if view.shows(whole) { return (whole, false) }
                continue
            }
            var location = box.location
            while location < NSMaxRange(box) {
                let row = text.lineRange(for: NSRange(location: location, length: 0))
                if view.shows(row) {
                    let scrolledOff = NSMaxRange(row) < visible.location || view.isAboveScreen(row)
                    return (scrolledOff && view.shows(whole) ? whole : row, true)
                }
                location = max(NSMaxRange(row), location + 1)
            }
        }
        return nil
    }

    private func settled(_ block: AgentBlock) -> AgentMark.Settled {
        let undoes = block.isLive ? writes[block.agent, default: []].contains { $0.undo != nil } : !block.runIds.isEmpty
        return .init(who: block.who(), why: block.why, keeps: !block.isLive && !block.runIds.isEmpty, undoes: undoes)
    }

    private func place(_ marks: [Mark], in view: MacNoteTextView) {
        var out = Set(hosts.keys)
        laid = []
        for mark in marks {
            guard let spot = spot(for: mark, in: view) else { continue }
            laid.append(mark)
            out.remove(mark.id)
            let resting = AgentMark.restingWidth(mark.kind)
            let x = min(spot.x, view.bounds.maxX - resting)
            // Opens after the line when the page has the room, else on a row
            // under it; a table or code keeps its own lines clear. That row
            // is under the mark, or takes the width of a narrow page.
            let opens: AgentMark.Side = x + AgentMark.openWidth(mark.kind) <= view.bounds.maxX ? .after : mark.boxed ? .above : .below
            let row = AgentMark.row
            var frame = NSRect(x: x, y: spot.midY - row / 2, width: min(AgentMark.widest, view.bounds.maxX - x), height: row)
            if opens != .after {
                let left = max(view.bounds.minX, x + resting - AgentMark.widest)
                frame = NSRect(x: left, y: opens == .above ? frame.minY - row : frame.minY, width: min(AgentMark.widest, view.bounds.maxX - left), height: 2 * row)
            }
            let root = AgentMark(agent: mark.agent, kind: mark.kind, opens: opens, inset: opens == .after ? 0 : frame.maxX - x - resting,
                                 state: hosts[mark.id]?.rootView.state ?? state(for: mark.id))
            let host = hosts[mark.id] ?? AgentMarkHost(rootView: root)
            // Scrolling lays it again and again: SwiftUI hears only a change.
            if host.rootView != root { host.rootView = root }
            if host.superview == nil {
                view.addSubview(host)
                hosts[mark.id] = host
            }
            host.isHidden = false
            if host.frame != frame { host.frame = frame }
        }
        for id in out { hosts[id]?.isHidden = true }
    }

    /// Where a mark goes: after the words of its line, or outside a table's or
    /// code's top right corner; nil while that line is out of sight.
    private func spot(for mark: Mark, in view: MacNoteTextView) -> (x: CGFloat, midY: CGFloat)? {
        let boxes = view.wordBoxes(for: mark.line)
        guard mark.boxed else { return boxes.last.map { ($0.maxX + MacTokens.space1, $0.midY) } }
        guard let box = boxes.first, let container = view.textContainer else { return nil }
        return (view.textContainerOrigin.x + container.size.width - container.lineFragmentPadding + MacTokens.space1, box.midY)
    }

    // MARK: An open mark

    private func block(_ id: Mark.ID?) -> AgentBlock? {
        blocks.first { Mark.ID.block($0.id) == id }?.block
    }

    private func state(for id: Mark.ID) -> AgentMarkState {
        AgentMarkState { [weak self] isOpen in
            guard let self, isOpen || self.open == id else { return }
            self.open = isOpen ? id : nil
            self.hideName()
            guard let view = self.view, let visible = view.embedRange else { return }
            self.placeDim(in: view, visible)
        } leave: { [weak self] in
            guard let view = self?.view else { return }
            view.window?.makeFirstResponder(view)
        } keep: { [weak self] in
            guard let block = self?.block(id) else { return }
            AgentInk.shared.keep(Array(block.runIds))
        } undo: { [weak self] in
            guard let self, let block = self.block(id) else { return }
            if block.isLive {
                MacSession.current?.agents.undo(self.writes[block.agent, default: []], of: block.agent)
            } else {
                MacSession.current?.undo(AgentInk.shared.runs(touching: self.path).filter { block.runIds.contains($0.id) })
            }
        }
    }

    /// The page steps back around the lines the open mark is about.
    private func placeDim(in view: MacNoteTextView, _ visible: NSRange) {
        guard let open, let host = hosts[open], !host.isHidden, let block = block(open) else { return clearDim() }
        let bands = blocks.map(\.block).lit(with: block).compactMap { stretch -> ClosedRange<CGFloat>? in
            let boxes = view.wordBoxes(for: NSIntersectionRange(NSUnionRange(stretch.first, stretch.last), visible))
            return Self.band(of: boxes)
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
        // Past the edges, as a scroll draws before it is laid again; a day of
        // the stream scrolls without a word to its text, so it is all covered.
        cover.frame = view.embedded ? view.bounds : view.visibleRect.insetBy(dx: 0, dy: -view.visibleRect.height / 2).intersection(view.bounds)
        cover.bands = bands
    }

    /// What `boxes` take of the page's height, and a little air. The last box
    /// is not always the lowest: a table's cells wrap side by side.
    private static func band(of boxes: [NSRect]) -> ClosedRange<CGFloat>? {
        guard let first = boxes.first else { return nil }
        let all = boxes.dropFirst().reduce(first) { $0.union($1) }
        return (all.minY - MacTokens.space1)...(all.maxY + MacTokens.space1)
    }

    private func clearDim() {
        dim?.fade(in: false)
        dim = nil
    }

    // MARK: Who wrote this line

    /// The pointer over the text, nil once it is on something else: resting on
    /// a line an agent wrote, it reads who and when at the line's end.
    func pointer(at point: NSPoint?) {
        guard !blocks.isEmpty, open == nil, let view, let point else { return hideName() }
        // Every move of the mouse comes here: the same line has its answer.
        if pointed?.contains(point.y) == true { return }
        guard let text = view.textStorage?.mutableString else { return }
        let line = text.lineRange(for: NSRange(location: min(view.characterIndexForInsertion(at: point), text.length), length: 0))
        let boxes = view.wordBoxes(for: line)
        // Past the last line, the nearest one is not the one under the pointer.
        guard let band = Self.band(of: boxes), band.contains(point.y) else { return hideName() }
        pointed = band
        guard let found = blocks.map(\.block).line(in: line)?.line.writer else { return name.hide() }
        name.rest(on: line) { [weak self] in
            guard let self, let view = self.view, let after = view.wordBoxes(for: line).last else { return nil }
            // Its mark is there to show the logo already.
            let marked = self.laid.contains { !$0.boxed && $0.agent == found.agent && NSLocationInRange($0.line.location, line) }
            return .init(agent: found.agent, words: AgentBlock.who(found.agent, atMs: found.atMs), after: after, marked: marked, page: view)
        }
    }

    private func hideName() {
        pointed = nil
        name.hide()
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
        for write in writes.values.joined() where !played.contains(write.id) {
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
}

extension MacNoteTextView {
    /// Whether any letter of `line` shows: a fold makes them too small to see.
    /// So does a table's row drawn in cells, whose words show in those.
    fileprivate func shows(_ line: NSRange) -> Bool {
        textStorage?.shownFont(in: words(of: line)) != nil || tableCells(at: line.location)?.hasWords == true
    }

    /// Whether the words of `line`, laid out, are past the top of the screen.
    /// A day of the stream does not hear its scroll: its lines never are.
    fileprivate func isAboveScreen(_ line: NSRange) -> Bool {
        guard !embedded, let first = wordBoxes(for: line).first else { return false }
        return first.midY < visibleRect.minY
    }

    /// `range` without the line breaks at its end.
    private func words(of range: NSRange) -> NSRange {
        guard let storage = textStorage else { return NSRange() }
        var words = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        while words.length > 0, storage.mutableString.character(at: NSMaxRange(words) - 1) == 10 { words.length -= 1 }
        return words
    }

    /// The words of `range`, one box per line it runs over, in view
    /// coordinates: as tall as the letters, not the line's leading. In a
    /// table's row drawn in cells, one per line of each cell.
    func wordBoxes(for range: NSRange) -> [NSRect] {
        var boxes: [NSRect] = []
        textStorage?.enumerateAttribute(.macTable, in: words(of: range)) { _, run, _ in
            boxes += cellBoxes(for: run) ?? lineBoxes(for: words(of: run))
        }
        return boxes
    }

    private func lineBoxes(for words: NSRange) -> [NSRect] {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let font = textStorage?.shownFont(in: words), let start = content.location(content.documentRange.location, offsetBy: words.location),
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
