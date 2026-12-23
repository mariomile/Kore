import AppKit

/// Agents in an open note (Tauri's agent-live-plugin.ts and
/// agent-show-plugin.ts). The lines an agent wrote arrive as ink, wiped in
/// left to right in the accent and drying into the page's own colour, with
/// its avatar after the last one, which stays after what it wrote lately
/// (AgentInk) until kept; passages an agent shows are lit by a pen, swept in
/// under the words. All of it is laid over or under the text and
/// none is written to the file: the note stays the person's page.
@MainActor
final class MacAgentMarks {
    /// What one agent wrote here this sitting.
    private struct Written {
        let agent: AgentPresence
        let writes: [AgentPresence.Write]
        /// The note's writer now, not one that moved on to another note.
        let isHere: Bool
        var last: NSRange
    }

    /// Lines in a row that a run still inked wrote here.
    private struct Inked {
        let run: AgentRun
        /// Its place among the run's.
        let index: Int
        let why: String?
        var last: NSRange
    }

    /// One avatar to lay after a line.
    private struct Mark {
        enum ID: Hashable { case wrote(String), inked(String, Int), shows }
        let id: ID
        let agent: String
        let kind: AgentMark.Kind
        let after: NSRange
    }

    private let path: String
    private unowned let session: EditorSession
    private var view: MacNoteTextView? { session.textView }
    private var watches: [NSObjectProtocol] = []

    private var written: [Written] = []
    private var inked: [Inked] = []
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

    /// Reads the agents' picture against the text as it is now. Free while
    /// no agent touched this note.
    func update() {
        guard let view, let agents = MacSession.current?.agents else { return }
        let writers = agents.picture.filter { agent in agent.writes.contains { $0.path == path } }
        show = agents.shown.flatMap { $0.path == path ? $0 : nil }
        let runs = AgentInk.shared.runs(touching: path)
        guard show != nil || !writers.isEmpty || !runs.isEmpty || !written.isEmpty || !inked.isEmpty || !hosts.isEmpty || !strokes.isEmpty else { return }
        let text = view.string
        var stretches: [String: Int] = [:]
        inked = AgentInk.stretches(of: runs, in: path, text: text).map { stretch in
            let index = stretches[stretch.run.id, default: 0]
            stretches[stretch.run.id] = index + 1
            return Inked(run: stretch.run, index: index, why: stretch.whys.isEmpty ? nil : stretch.whys.joined(separator: " · "), last: stretch.range)
        }
        passages = show.map { AgentActivity.passageRanges(in: text, passages: $0.passages) } ?? []
        written = writers.compactMap { agent in
            let writes = agent.writes.filter { $0.path == path }
            guard let last = AgentActivity.lineRanges(in: text, lines: writes.flatMap(\.lines)).last else { return nil }
            return Written(agent: agent, writes: writes, isHere: agent.isWriting(in: path), last: last)
        }
        view.placeEmbedsSoon(updateTitle: false)
    }

    /// The text was replaced whole (the file changed on disk).
    func textReplaced() {
        clearInk()
        update()
    }

    /// An edit about to be made: marks ride along until the text is read again.
    func edited(_ range: NSRange, _ replacement: String?) {
        guard let length = replacement.map({ ($0 as NSString).length }) else { return }
        for index in written.indices { written[index].last = written[index].last.following(range, replacedBy: length) }
        for index in inked.indices { inked[index].last = inked[index].last.following(range, replacedBy: length) }
    }

    /// The person typed here: what an agent was showing has done its work.
    func typed() {
        clearInk()
        if show != nil { MacSession.current?.agents.dismissShown() }
    }

    /// Esc puts away what an agent shows here; false when it shows nothing.
    func dismissShown() -> Bool {
        guard show != nil else { return false }
        MacSession.current?.agents.dismissShown()
        return true
    }

    // MARK: Drawing it

    /// Lays everything where the text is now: after an edit, a scroll or a
    /// new width, once the text is laid out.
    func place() {
        guard show != nil || !written.isEmpty || !inked.isEmpty || !hosts.isEmpty || !strokes.isEmpty, let view else { return }
        let laid = marks(in: view.string as NSString)
        // Before the page is measured: right after the note got shorter (an
        // Undo) there is no page to measure, and nothing asks again.
        clearGone(but: Set(laid.map(\.id)))
        guard let visible = view.embedRange else { return }
        placePen(in: view, visible)
        playInk(in: view, visible)
        place(laid, in: view, visible)
        view.agentViews = strokes + Array(hosts.values)
    }

    /// Takes away the avatars and the pen of what is no longer there.
    private func clearGone(but kept: Set<Mark.ID>) {
        if !kept.contains(.shows) { clearPen() }
        for (id, host) in hosts where !kept.contains(id) {
            host.removeFromSuperview()
            hosts[id] = nil
        }
        view?.agentViews = strokes + Array(hosts.values)
    }

    /// The avatars to lay, one to a line: who is writing there now, else the
    /// ink's, which knows when and why, else what was written this sitting.
    private func marks(in text: NSString) -> [Mark] {
        let live = written.map { one in
            Mark(id: .wrote(one.agent.agent), agent: one.agent.agent, kind: one.isHere ? .writing : .written(one.writes), after: one.last)
        }
        let ink = inked.map { one in
            Mark(id: .inked(one.run.id, one.index), agent: one.run.agent, kind: .inked(one.run, why: one.why), after: one.last)
        }
        let writing = Set(written.filter(\.isHere).map { Mark.ID.wrote($0.agent.agent) })
        var lines = Set<Int>()
        var marks = (live.filter { writing.contains($0.id) } + ink + live.filter { !writing.contains($0.id) }).filter { mark in
            let end = min(mark.after.location, text.length)
            return lines.insert(text.lineRange(for: NSRange(location: end, length: 0)).location).inserted
        }
        if let show, let last = passages.last {
            marks.append(Mark(id: .shows, agent: show.agent, kind: .showing, after: last))
        }
        return marks
    }

    private func place(_ marks: [Mark], in view: MacNoteTextView, _ visible: NSRange) {
        for mark in marks {
            guard visible.touches(mark.after), let box = view.wordBoxes(for: mark.after).last else {
                hosts[mark.id]?.isHidden = true
                continue
            }
            // Opens into the room it has: to the left when the line ends near the edge.
            let x = box.maxX + MacTokens.space1
            let resting = AgentMark.restingWidth(mark.kind)
            let (after, before, wanted) = (view.bounds.maxX - x, x + resting, AgentMark.openWidth(mark.kind))
            let left = after < wanted && before > after
            let size = NSSize(width: min(wanted, left ? before : after), height: AgentMarkHost.height)
            let root = AgentMark(agent: mark.agent, kind: mark.kind, opensLeft: left, drawn: hosts[mark.id]?.rootView.drawn ?? .init())
            let host = hosts[mark.id] ?? AgentMarkHost(rootView: root)
            // Scrolling lays it again and again: SwiftUI hears only a change.
            if host.rootView != root { host.rootView = root }
            if host.superview == nil {
                view.addSubview(host)
                hosts[mark.id] = host
            }
            host.isHidden = false
            let origin = NSPoint(x: left ? before - size.width : x, y: box.midY - size.height / 2)
            let frame = NSRect(origin: origin, size: size)
            if host.frame != frame { host.frame = frame }
        }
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
