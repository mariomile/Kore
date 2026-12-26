import Foundation

/// Git conflict markers in a note's own text (`<<<<<<< `, `=======`,
/// `>>>>>>> `), as Tauri's conflict-markers.ts reads them: a sync merge from
/// the Mac or another tool leaves them in the file. Pure text, so the note
/// view can show both sides and resolve by splicing the raw file.
enum ConflictMarkers {
    enum Keep: Sendable { case ours, theirs, both }

    struct Side: Equatable {
        var label: String
        var text: String
    }

    enum Segment: Equatable {
        case text(String)
        case conflict(ours: Side, theirs: Side)
    }

    /// Whether the text holds a complete block outside fenced code.
    static func present(in source: String) -> Bool {
        source.contains("<<<<<<< ") && NoteMerge.hasConflictMarkers(source)
    }

    /// Plain text and complete blocks in file order. Fenced examples and a
    /// block with no end are text, marker lines included.
    static func parse(_ source: String) -> [Segment] {
        pieces(source).map { piece in
            guard let place = piece.place else { return .text(piece.lines.joined(separator: "\n")) }
            return .conflict(ours: Side(label: place.oursLabel, text: place.ours.joined(separator: "\n")),
                             theirs: Side(label: place.theirsLabel, text: place.theirs.joined(separator: "\n")))
        }
    }

    /// Every place resolved by keeping one side, or both (ours first). What
    /// `parse` calls text stays byte for byte. Both sides of a place in the
    /// properties can name one property twice, which breaks them all: there
    /// the first side stays alone.
    static func resolve(_ source: String, keep: Keep) -> String {
        let pieces = pieces(source)
        let resolved = splice(pieces) { _ in keep }
        guard keep == .both, NoteMerge.headerIsBroken(NoteMerge.splitHeader(resolved).0) else { return resolved }
        let headerLines = NoteMerge.lines(NoteMerge.splitHeader(source).0).count - 1
        return splice(pieces) { $0 < headerLines ? .ours : .both }
    }

    private struct Place {
        var oursLabel = "", theirsLabel = ""
        var ours: [String] = [], theirs: [String] = []
    }

    /// A run of whole lines, and the place they are when they are one.
    private struct Piece {
        var start: Int
        var lines: [String]
        var place: Place?
    }

    private static func splice(_ pieces: [Piece], keep: (_ line: Int) -> Keep) -> String {
        pieces.flatMap { piece -> [String] in
            guard let place = piece.place else { return piece.lines }
            return switch keep(piece.start) {
            case .ours: place.ours
            case .theirs: place.theirs
            case .both: place.ours + place.theirs
            }
        }.joined(separator: "\n")
    }

    private static func pieces(_ source: String) -> [Piece] {
        var pieces: [Piece] = []
        /// The lines since the last whole place, and where in them a block opened.
        var run: [String] = []
        var open: (at: Int, place: Place, inTheirs: Bool)?
        var fenced = false
        for (index, raw) in NoteMerge.lines(source).enumerated() {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            let label = line.dropFirst(8).trimmingCharacters(in: .whitespaces)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let fence = trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
            if fence { fenced.toggle() }
            let marks = !fence && !fenced
            run.append(raw)
            if marks, line.hasPrefix("<<<<<<< ") {
                open = (run.count - 1, Place(oursLabel: label), false)
            } else if var block = open {
                if marks, !block.inTheirs, line == "=======" {
                    block.inTheirs = true
                    open = block
                } else if marks, block.inTheirs, line.hasPrefix(">>>>>>> ") {
                    block.place.theirsLabel = label
                    let start = index + 1 - run.count
                    if block.at > 0 { pieces.append(Piece(start: start, lines: Array(run[..<block.at]))) }
                    pieces.append(Piece(start: start + block.at, lines: Array(run[block.at...]), place: block.place))
                    run = []
                    open = nil
                } else {
                    if block.inTheirs { block.place.theirs.append(raw) } else { block.place.ours.append(raw) }
                    open = block
                }
            }
        }
        if !run.isEmpty { pieces.append(Piece(start: NoteMerge.lines(source).count - run.count, lines: run)) }
        return pieces
    }

    static func blockCount(_ source: String) -> Int {
        places(source).count
    }

    /// The places alone: the question a page asks.
    static func places(_ source: String) -> [Segment] {
        parse(source).filter { if case .conflict = $0 { true } else { false } }
    }

    // MARK: The page that asks

    /// The note as its page shows it while it waits for an answer: its title,
    /// then its text with both sides of each place. Properties stay out,
    /// unless a place is in them.
    static func page(_ source: String) -> (title: String?, segments: [Segment]) {
        let source = source.replacingOccurrences(of: "\r\n", with: "\n")
        let (header, body) = NoteMerge.splitHeader(source)
        var segments = parse(header.contains("<<<<<<< ") ? source : body)
        guard case .text(let words)? = segments.first else { return (nil, segments) }
        var rest = words.components(separatedBy: "\n").drop { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = rest.first, first.hasPrefix("# ") else { return (nil, segments) }
        rest.removeFirst()
        segments.removeFirst()
        if rest.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { segments.insert(.text(rest.joined(separator: "\n")), at: 0) }
        return (first.dropFirst(2).trimmingCharacters(in: .whitespaces), segments)
    }

    /// What a side is called: its place in the pair, the word its button
    /// uses, then the device its marker names. "this device" says nothing
    /// once the file has travelled.
    static func name(of side: Side, first: Bool) -> String {
        let place = first ? "First version" : "Second version"
        let generic = ["", "this device", "other device", "head", "ours", "theirs"]
        return generic.contains(side.label.lowercased()) ? place : "\(place), \(side.label)"
    }

    static func ask(places: Int) -> String {
        places == 1 ? "1 place differs. You can undo your choice."
            : "\(places) places differ. Your choice counts for \(places == 2 ? "both" : "all of them"), and you can undo it."
    }

    static func kept(_ keep: Keep) -> String {
        switch keep {
        case .ours: "Kept the first version"
        case .theirs: "Kept the second version"
        case .both: "Kept both versions"
        }
    }

    /// Undo of an answer: `before` back in place of `fixed`, with what was
    /// written in the note since.
    static func putBack(_ before: String, over fixed: String, now: String) -> String {
        NoteMerge.lineMerge(base: fixed, ours: before, theirs: now, newer: .ours)
    }
}

/// A choice made on a note's two versions, which Undo can take back.
struct ConflictAnswer: Equatable, Identifiable, Sendable {
    let id = UUID()
    let keep: ConflictMarkers.Keep
    let before: String
    /// The note as the choice left it.
    let after: String

    /// `text` answered, or nil when it no longer asks what the person was
    /// `shown`: an answer never settles a place nobody saw.
    init?(_ keep: ConflictMarkers.Keep, in text: String, shown: String) {
        let lf = { (text: String) in text.replacingOccurrences(of: "\r\n", with: "\n") }
        let places = ConflictMarkers.places(lf(text))
        guard !places.isEmpty, places == ConflictMarkers.places(lf(shown)) else { return nil }
        self.keep = keep
        before = text
        after = ConflictMarkers.resolve(text, keep: keep)
    }

    /// Both versions back in `now`, the note as it is by then.
    func undone(in now: String) -> String { ConflictMarkers.putBack(before, over: after, now: now) }
}

extension Vault {
    /// Settles the note's file from what it holds now; nil when it changed
    /// under the question.
    func answer(_ keep: ConflictMarkers.Keep, in path: String, shown: String) throws -> ConflictAnswer? {
        var answer: ConflictAnswer?
        try rewrite(path) { now in
            answer = ConflictAnswer(keep, in: now, shown: shown)
            return answer?.after ?? now
        }
        return answer
    }

    /// Takes an answer back in the note's file.
    func undo(_ answer: ConflictAnswer, in path: String) throws { try rewrite(path, answer.undone) }
}
