import Foundation

/// Takes an agent's edits of a note back out of the text it holds now, for
/// every Undo in Kore (the iPhone's and the Mac's). The one rule: what the
/// owner wrote stays, the rest goes back, and a note that can't be taken
/// apart is left as it is, never written over.
///
/// "Put back" is the same function: an Undo is an edit too, from the text it
/// found to the text it left, so taking it out keeps what was written since.
enum NoteUndo {
    /// One write: the note's text before and after it (nil: no note).
    struct Edit: Codable, Equatable, Sendable {
        let before: String?
        let after: String?
    }

    enum Change: Equatable, Sendable {
        case none
        case write(String)
        /// The agent made the note and nobody added to it: it can go.
        case remove
    }

    /// Why a note was not taken back all the way.
    enum Left: Equatable, Sendable {
        /// The agent made it and the owner added to it.
        case addedTo
        /// The agent deleted it and the owner made it again.
        case madeAgain
        case deletedSince
        /// It holds conflict markers.
        case conflicted
        /// Its file could not be read or saved.
        case failed

        var words: String {
            switch self {
            case .addedTo: "you added to it since"
            case .madeAgain: "you made it again since"
            case .deletedSince: "you moved or deleted it since"
            case .conflicted: "it holds two versions to settle first"
            case .failed: "its file couldn\u{2019}t be read or saved"
            }
        }

        /// Undo can work here later, once the note itself is sorted out.
        var canRetry: Bool { self == .conflicted || self == .failed }
    }

    struct Plan: Equatable, Sendable {
        let change: Change
        /// Lines with words in them that someone else wrote and that stay.
        let stayed: Int
        let left: Left?
    }

    /// What undoing `edits` (oldest first) does to a note that holds `now`.
    /// They come out one at a time, newest first, so what the owner wrote
    /// between two of them is seen as theirs. One that can't come out stops
    /// the undo there: the older ones lie under it.
    static func plan(_ edits: [Edit], now: String?) -> Plan {
        guard let first = edits.first, !same(now, first.before) else { return Plan(change: .none, stayed: 0, left: nil) }
        var text = now
        var left: Left?
        /// The text whose every line since is the owner's.
        var origin = first.before
        for edit in edits.reversed() {
            if same(text, edit.after) { text = edit.before; continue }
            if same(text, edit.before) { continue }
            switch (edit.before, edit.after, text) {
            case (_, nil, _): left = .madeAgain
            case (_, _, nil): left = .deletedSince
            case (nil, _, _): left = .addedTo
            case (let before?, let after?, let current?):
                if let restored = restore(before: before, after: after, now: current) { text = restored; continue }
                left = .conflicted
            }
            origin = edit.after
            break
        }
        let stayed = text.map { text in
            LineDiff.hunks(NoteMerge.lines(origin ?? ""), NoteMerge.lines(text)).flatMap(\.lines).filter { !isBlank($0) && !$0.hasPrefix("---") }.count
        } ?? 0
        let change: Change = same(text, now) ? .none : text.map { .write($0) } ?? .remove
        return Plan(change: change, stayed: stayed, left: left)
    }

    /// "Undone. 2 lines you changed stayed."
    static func words(stayed: Int) -> String {
        switch stayed {
        case 0: "Undone."
        case 1: "Undone. The line you changed stayed."
        default: "Undone. \(stayed) lines you changed stayed."
        }
    }

    private static func same(_ a: String?, _ b: String?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case (let a?, let b?): NoteMerge.same(a, b)
        default: false
        }
    }

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

    // MARK: One edit out of a text

    /// `now` with the edit `before` → `after` taken out, or nil when a side
    /// holds conflict markers.
    private static func restore(before: String, after: String, now: String) -> String? {
        if NoteMerge.hasConflictMarkers(now) || NoteMerge.hasConflictMarkers(before) { return nil }
        let (oldHeader, oldBody) = NoteMerge.splitHeader(before)
        let (agentHeader, agentBody) = NoteMerge.splitHeader(after)
        let (header, body) = NoteMerge.splitHeader(now)
        let properties = restoreHeader(before: oldHeader, after: agentHeader, now: header)
        let text = restoreLines(before: oldBody, after: agentBody, now: body)
        // The closing fence keeps its own line (bytes: "\r\n" is one Character).
        let glued = !properties.isEmpty && !text.isEmpty && properties.utf8.last != UInt8(ascii: "\n")
        return properties + (glued ? "\n" : "") + text
    }

    static func restoreLines(before: String, after: String, now: String) -> String {
        let old = NoteMerge.lines(before), agent = NoteMerge.lines(after)
        let owner = LineDiff.hunks(agent, NoteMerge.lines(now))
        var out: [String] = []
        /// The next of the agent's lines, and of the owner's changes, to place.
        var line = 0, next = 0
        /// The agent's text up to `end`, with the owner's changes before it.
        func copy(to end: Int) {
            while line < end {
                if next < owner.count, owner[next].start == line { place() } else {
                    out.append(agent[line])
                    line += 1
                }
            }
        }
        func place() {
            out += owner[next].lines
            line = max(line, owner[next].end)
            next += 1
        }
        for hunk in LineDiff.hunks(agent, old) {
            copy(to: hunk.start)
            let returning = ReturningLines(hunk, agent: agent, owner: owner)
            var placed = 0
            while next < owner.count, owner[next].start < hunk.end || owner[next].start == hunk.start {
                let spot = max(placed, returning.spot(of: owner[next]))
                out += returning.lines(placed..<spot)
                placed = spot
                place()
            }
            out += returning.lines(placed..<hunk.lines.count)
            line = max(line, hunk.end)
        }
        copy(to: agent.count)
        if next < owner.count { place() }
        return out.joined(separator: "\n")
    }

    /// The old lines one of the agent's changes gives back: all of them but
    /// those the owner wrote a new version of, or put back by hand.
    private struct ReturningLines {
        private let hunk: LineHunk
        /// For an agent's line the owner rewrote, the old line it replaced.
        private let replaced: [Int: Int]
        private var skipped: Set<Int>

        init(_ hunk: LineHunk, agent: [String], owner: [LineHunk]) {
            self.hunk = hunk
            let near = owner.filter { $0.start <= hunk.end && $0.end >= hunk.start }
            // A line the owner only took out has no version of theirs to keep.
            let rewritten = near.filter { !$0.lines.allSatisfy(isBlank) }
                .flatMap { max($0.start, hunk.start)..<max(hunk.start, min($0.end, hunk.end)) }
            replaced = Self.pairs(rewritten, of: Array(agent[hunk.start..<hunk.end]), from: hunk.start, with: hunk.lines)
            skipped = Set(replaced.values)

            var theirs: [String: Int] = [:]
            for line in near.flatMap(\.lines) where !isBlank(line) { theirs[line, default: 0] += 1 }
            for (index, line) in hunk.lines.enumerated() where !skipped.contains(index) {
                guard let count = theirs[line], count > 0 else { continue }
                theirs[line] = count - 1
                skipped.insert(index)
            }
            // Blank lines alone, left over from a passage already there.
            if !skipped.isEmpty, hunk.lines.indices.allSatisfy({ skipped.contains($0) || isBlank(hunk.lines[$0]) }) {
                skipped = Set(hunk.lines.indices)
            }
        }

        func lines(_ range: Range<Int>) -> [String] {
            range.filter { !skipped.contains($0) }.map { hunk.lines[$0] }
        }

        /// Where among the old lines the owner's change belongs.
        func spot(of change: LineHunk) -> Int {
            (change.start..<max(change.start, change.end)).lazy.compactMap { replaced[$0] }.first
                ?? min(max(0, change.start - hunk.start), hunk.lines.count)
        }

        /// The old line behind each rewritten one: the one it reads most
        /// like, else the one in its place when the agent changed line for line.
        private static func pairs(_ rewritten: [Int], of new: [String], from start: Int, with old: [String]) -> [Int: Int] {
            let inPlace = new.count == old.count
            // A whole long note rewritten: too many lines to compare.
            guard rewritten.count * (new.count + old.count) <= 100_000 else {
                return inPlace ? Dictionary(uniqueKeysWithValues: rewritten.map { ($0, $0 - start) }) : [:]
            }
            let newWords = new.map(wordSet), oldWords = old.map(wordSet)
            var pairs: [Int: Int] = [:]
            var free = Set(old.indices)
            /// Whether another of the agent's lines reads more like this old
            /// one, and so took its place.
            func isTaken(_ index: Int, above score: Double) -> Bool { newWords.contains { likeness($0, oldWords[index]) > score } }
            for line in rewritten {
                let scores = free.sorted().map { ($0, likeness(newWords[line - start], oldWords[$0])) }
                guard let (best, score) = scores.max(by: { $0.1 < $1.1 }), score >= alike, !isTaken(best, above: score) else { continue }
                pairs[line] = best
                free.remove(best)
            }
            for line in rewritten where inPlace && pairs[line] == nil && free.contains(line - start) && !isTaken(line - start, above: alike) {
                pairs[line] = line - start
            }
            return pairs
        }

        /// From this share of words in common, one line is a new version of the other.
        private static let alike = 0.5

        private static func wordSet(_ line: String) -> Set<Substring> {
            Set(line.lowercased().split { !$0.isLetter && !$0.isNumber })
        }

        /// The share of words two lines have in common, 0 to 1.
        private static func likeness(_ a: Set<Substring>, _ b: Set<Substring>) -> Double {
            a.isEmpty || b.isEmpty ? 0 : 2 * Double(a.intersection(b).count) / Double(a.count + b.count)
        }
    }
}
