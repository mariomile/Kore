import Foundation

/// Who last wrote a line, when, and the reason it gave.
struct LineWriter: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        /// A run of agent ink that can still be kept or undone, by its id.
        case run(String)
        /// A write of this sitting, not in any history yet.
        case live
        /// What the note's history says: who and when, nothing to undo.
        case history
    }

    let agent: String
    let atMs: Int64
    let source: Source
    var why: String? = nil
}

/// The writer of every line of a text; the owner's lines have none. Lines are
/// told apart by their place, not their words: the owner's line that reads like
/// an agent's stays the owner's. No UI here.
struct LineWriters: Equatable, Sendable {
    private(set) var lines: [String] = []
    private(set) var writers: [LineWriter?] = []

    /// `text`, every line of it `writer`'s (nil: the owner's).
    init(_ text: String, by writer: LineWriter? = nil) {
        self.init(text) { _, _ in writer }
    }

    /// `text`, each line's writer read from its index and its words.
    init(_ text: String, _ writer: (Int, String) -> LineWriter?) {
        lines = NoteVersions.lines(text.replacingOccurrences(of: "\r\n", with: "\n"))
        writers = lines.indices.map { writer($0, lines[$0]) }
    }

    /// What `runs` wrote in the note at `path`, as their last write left it.
    init(_ runs: [AgentRun], path: String) {
        let writes = runs.flatMap { run in run.writes.filter { $0.path == path }.map { (run: run.id, write: $0) } }
            .sorted { ($0.write.atMs, $0.write.seq) < ($1.write.atMs, $1.write.seq) }
        self = writes.reduce(LineWriters(writes.first?.write.before ?? "")) { known, next in
            let write = next.write
            // What changed between two writes is not theirs.
            return known.carried(to: write.before ?? "")
                .carried(to: write.after ?? "", by: LineWriter(agent: write.agent, atMs: write.atMs, source: .run(next.run), why: write.why))
        }
    }

    /// The texts Kore Cloud keeps, where there is no Git to blame. It keeps
    /// the last text of every writer before the next one's (schema.ts, the
    /// snapshot trigger), so a line that changed between two kept texts is the
    /// later one's; a line older than what is kept has no writer.
    ///
    /// `agreed` is the last text this device and Kore Cloud share, with its
    /// version: Kore Cloud names the writer of its current text but does not
    /// send the text with the history. When this device is not on that
    /// version, the current text's writer is left out rather than guessed.
    init(history: CloudNoteHistory, agreed: (version: Int, source: String)?) {
        var known: LineWriters?
        func take(_ source: String, _ version: Int, _ agent: String?, _ writtenAt: String?) {
            let writer = agent.map { LineWriter(agent: $0, atMs: writtenAt.flatMap(NoteVersions.date).map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0, source: .history) }
            // The first text there is says nothing about who wrote it before,
            // unless it is the note's very first.
            known = known?.carried(to: source, by: writer) ?? LineWriters(source, by: version == 1 ? writer : nil)
        }
        for kept in history.versions.reversed() {
            guard let source = kept.source else { known = nil; continue }
            take(source, kept.version, kept.author, kept.writtenAt)
        }
        if let live = history.live, let agreed, agreed.version == live.version {
            take(agreed.source, live.version, live.author, live.writtenAt)
        }
        self = known ?? LineWriters("")
    }

    /// The same lines in `text`: unchanged ones keep their writer, new ones
    /// are `writer`'s (nil: the owner's).
    func carried(to text: String, by writer: LineWriter? = nil) -> LineWriters {
        var next = LineWriters(text, by: writer)
        var from = 0, to = 0
        func keep(until end: Int) {
            while from < end, to < next.writers.count {
                next.writers[to] = writers[from]
                (from, to) = (from + 1, to + 1)
            }
        }
        for hunk in LineDiff.hunks(lines, next.lines) {
            keep(until: hunk.start)
            (from, to) = (hunk.end, to + hunk.lines.count)
        }
        keep(until: writers.count)
        return next
    }

    /// These writers, and those of `other`, about the same text, on the lines
    /// that have none here.
    func over(_ other: LineWriters) -> LineWriters {
        var both = self
        for index in writers.indices where writers[index] == nil && index < other.writers.count { both.writers[index] = other.writers[index] }
        return both
    }

    /// The agents' lines in rows, one block per agent, in `text`: the text these
    /// lines were carried to. Its properties are not lines of the page.
    func blocks(in text: String) -> [AgentBlock] {
        let whole = text as NSString, body = NoteFrontmatter(text).bodyOffset
        var found: [AgentBlock] = []
        var open = false
        var next = 0
        for (line, writer) in zip(lines, writers) {
            let end = whole.range(of: "\n", options: .literal, range: NSRange(location: next, length: whole.length - next))
            let range = NSRange(location: next, length: (end.location == NSNotFound ? whole.length : end.location) - next)
            next = end.location == NSNotFound ? whole.length : NSMaxRange(end)
            // A blank line, a rule or a fence does not part a block.
            guard range.location >= body, AgentActivity.hasWords(line) else { continue }
            if let writer {
                let one = AgentBlock.Line(range: range, writer: writer)
                if open, found.last?.agent == writer.agent { found[found.count - 1].lines.append(one) } else { found.append(AgentBlock(lines: [one])) }
            }
            open = writer != nil
        }
        return found
    }
}

/// Lines in a row one agent wrote, in one run or in several: they wear one
/// mark, after the first of them that shows.
struct AgentBlock: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        /// Without its line break.
        var range: NSRange
        let writer: LineWriter
    }

    /// Never empty.
    fileprivate(set) var lines: [Line]

    var agent: String { lines[0].writer.agent }
    var range: NSRange { NSUnionRange(lines[0].range, lines[lines.count - 1].range) }
    /// When the latest of them was written.
    var atMs: Int64 { lines.map(\.writer.atMs).max() ?? 0 }
    /// Some of it was written this sitting: its Undo takes that back first.
    var isLive: Bool { lines.contains { $0.writer.source == .live } }
    /// The runs behind it that can still be kept or undone.
    var runIds: Set<String> {
        Set(lines.compactMap { if case .run(let id) = $0.writer.source { id } else { nil } })
    }
    /// The reasons given for these lines, in order, each once.
    var why: String? {
        var seen = Set<String>()
        let whys = lines.compactMap(\.writer.why).filter { !$0.isEmpty && seen.insert($0).inserted }
        return whys.isEmpty ? nil : whys.joined(separator: " \u{00B7} ")
    }

    /// "Claude \u{00B7} 9:41", or the day once that is over.
    func who(now: Date = Date()) -> String { Self.who(agent, atMs: atMs, now: now) }

    static func who(_ agent: String, atMs: Int64, now: Date = Date()) -> String {
        guard atMs > 0 else { return agent }
        let date = Date(timeIntervalSince1970: Double(atMs) / 1000)
        return "\(agent) \u{00B7} \(Calendar.current.isDate(date, inSameDayAs: now) ? DatePrefs.time(date) : DatePrefs.shortDate(date))"
    }
}

extension [AgentBlock] {
    /// Its line that starts in `range`, a line of the note, if an agent wrote it.
    func line(in range: NSRange) -> (block: AgentBlock, line: AgentBlock.Line)? {
        for block in self where NSMaxRange(block.range) >= range.location && block.range.location <= NSMaxRange(range) {
            if let line = block.lines.first(where: { NSLocationInRange($0.range.location, range) }) { return (block, line) }
        }
        return nil
    }

    /// What stays lit while `open` is: every stretch its Undo takes back, by
    /// its first line and its last; the block itself when there is nothing to undo.
    func lit(with open: AgentBlock) -> [(first: NSRange, last: NSRange)] {
        let runs = open.runIds
        guard open.isLive || !runs.isEmpty else { return [(open.lines[0].range, open.lines[open.lines.count - 1].range)] }
        var found: [(first: NSRange, last: NSRange)] = []
        for block in self where block.agent == open.agent {
            var going = false
            for line in block.lines {
                let goes = switch line.writer.source {
                case .run(let id): !open.isLive && runs.contains(id)
                case .live: open.isLive
                case .history: false
                }
                if goes, going { found[found.count - 1].last = line.range } else if goes { found.append((line.range, line.range)) }
                going = goes
            }
        }
        return found
    }

    /// Where the blocks are once `edit` was replaced by `text`, until the
    /// lines are read again; a line deleted whole is gone.
    func moved(by edit: NSRange, to text: String) -> [AgentBlock] {
        let length = (text as NSString).length, delta = length - edit.length
        return compactMap { block in
            guard NSMaxRange(block.range) >= edit.location else { return block }
            var next = block
            next.lines = block.lines.compactMap { line in
                var line = line
                let range = line.range
                if edit.location > NSMaxRange(range) { return line }
                // A line break typed at either end of the line leaves it whole.
                if edit.location == NSMaxRange(range), text.hasPrefix("\n") { return line }
                let pushes = edit.location == range.location && edit.length == 0 && text.hasSuffix("\n")
                if pushes || edit.location < range.location && NSMaxRange(edit) <= range.location {
                    line.range.location += delta
                    return line
                }
                let start = Swift.min(range.location, edit.location)
                let left = NSMaxRange(range) - Swift.max(range.location, Swift.min(NSMaxRange(edit), NSMaxRange(range)))
                // Its own words before the edit, what replaced it, its own words after.
                line.range = NSRange(location: start, length: Swift.max(0, edit.location - range.location) + length + left)
                let kept = range.length - Swift.max(0, NSIntersectionRange(range, edit).length)
                return kept > 0 ? line : nil
            }
            return next.lines.isEmpty ? nil : next
        }
    }
}

/// Reads the agents' blocks of one note off the main thread; only the latest
/// reading counts.
@MainActor
final class AgentBlockReader {
    private let path: String
    private var turn = 0
    private var runs: [AgentRun] = []
    /// What `runs` wrote, worked out again only when they change.
    private var written: LineWriters?

    init(path: String) { self.path = path }

    /// The blocks of `text`, from what the inked `runs` wrote and, on lines
    /// they did not, from `others`, the first that names a writer.
    func read(_ text: String, runs now: [AgentRun], others: [@Sendable () -> LineWriters], done: @escaping @MainActor ([AgentBlock]) -> Void) {
        turn += 1
        if now != runs { (runs, written) = (now, nil) }
        let turn = turn, path = path, known = written
        DispatchQueue.global(qos: .userInitiated).async {
            let written = known ?? LineWriters(now, path: path)
            let blocks = others.reduce(written.carried(to: text)) { $0.over($1().carried(to: text)) }.blocks(in: text)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.turn == turn else { return }
                    self.written = written
                    done(blocks)
                }
            }
        }
    }

    /// Nothing to read any more: a reading on its way does not count.
    func cancel() { turn += 1 }
}
