import Foundation

/// A mark of agent ink in an open note: the run it speaks for, and where the
/// line it sits under starts.
struct InkPlace: Equatable, Sendable {
    let start: Int
    let runId: String
}

extension [InkPlace] {
    /// The marks after an edit that left `edited` in `text`, `delta` longer. A
    /// line break typed at a line's start pushes that line down; a mark whose
    /// line start the edit replaced is gone until the lines are read again.
    func moved(in text: NSString, edited: NSRange, by delta: Int) -> [InkPlace] {
        guard delta != 0, !isEmpty else { return self }
        let end = NSMaxRange(edited) - delta
        let pushes = end == edited.location && text.character(at: NSMaxRange(edited) - 1) == 10
        return compactMap { place in
            if place.start < edited.location || place.start == edited.location && !pushes { return place }
            let start = place.start + delta
            // Joined to the line above, it starts no line.
            guard place.start >= end, start == 0 || text.character(at: start - 1) == 10 else { return nil }
            return InkPlace(start: start, runId: place.runId)
        }
    }
}

/// The lines the inked runs wrote in one note, and where their marks go.
/// Lines are told apart by their place, not their words: a note has more than
/// one `---`, and the first one opens its properties. No UI here.
struct InkedLines: Sendable {
    private var written: LineAgents
    /// The runs' ids, newest first.
    private let runs: [String]

    /// `runs` are newest first, as `AgentInk` lists them.
    init(_ runs: [AgentRun], path: String) {
        self.runs = runs.map(\.id)
        let writes = runs.flatMap { run in run.writes.filter { $0.path == path }.map { (run: run.id, write: $0) } }
            .sorted { ($0.write.atMs, $0.write.seq) < ($1.write.atMs, $1.write.seq) }
        written = writes.reduce(LineAgents(writes.first?.write.before ?? "", by: nil)) { known, next in
            // What changed between two writes is not theirs.
            known.carried(to: next.write.before ?? "").carried(to: next.write.after ?? "", by: next.run)
        }
    }

    /// The same lines in `text`; what changed since is no run's.
    func carried(to text: String) -> InkedLines {
        var next = self
        next.written = written.carried(to: text)
        return next
    }

    /// One mark under each stretch a run wrote (blank lines keep a stretch
    /// going), in `text`, the one these lines were carried to. `spot` says where the line starts that a mark about a line sits
    /// under: the line's own, or the last of the block it is in; nil when the
    /// page does not show it. A block several runs wrote in is the newest's.
    func places(in text: String, spot: (NSRange) -> Int?) -> [InkPlace] {
        let whole = text as NSString
        // Where each stretch ends, with the owner's lines (no run) between them.
        var ends: [(spot: Int, runId: String?)] = []
        var stretch: (runId: String, lines: [NSRange])?
        func close() {
            defer { stretch = nil }
            guard let open = stretch else { return }
            for line in open.lines.reversed() {
                if let start = spot(line) { return ends.append((start, open.runId)) }
            }
        }
        var next = 0
        for (line, runId) in zip(written.lines, written.agents) {
            let end = whole.range(of: "\n", options: .literal, range: NSRange(location: next, length: whole.length - next))
            let range = NSRange(location: next, length: (end.location == NSNotFound ? whole.length : NSMaxRange(end)) - next)
            next = NSMaxRange(range)
            if line.allSatisfy(\.isWhitespace) { continue }
            if stretch?.runId != runId { close() }
            if let last = ends.last, range.location <= last.spot {
                ends[ends.count - 1].runId = newer(last.runId, runId)
            } else if let runId {
                if stretch == nil { stretch = (runId, []) }
                stretch?.lines.append(range)
            } else {
                ends.append((range.location, nil))
            }
        }
        close()
        return ends.indices.compactMap { index in
            guard let runId = ends[index].runId, index + 1 == ends.count || ends[index + 1].runId != runId else { return nil }
            return InkPlace(start: ends[index].spot, runId: runId)
        }
    }

    private func newer(_ one: String?, _ other: String?) -> String? {
        runs.first { $0 == one || $0 == other }
    }
}
