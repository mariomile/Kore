import Foundation

// The activity log's model, one for the iPhone and the Mac: writes to the
// vault's notes, grouped into the sessions their authors worked in. Where the
// writes come from (Git, Kore Cloud) is ActivitySource's part.

/// Who made a change.
enum ActivityAuthor: Hashable, Sendable {
    case owner
    /// The always-on host's own upkeep.
    case host
    case agent(String)

    var label: String {
        switch self {
        case .owner: "You"
        case .host: "Always-on host"
        case .agent(let name): name
        }
    }

    /// One key per writer, spelled loosely ("Knowledge curator" and
    /// "knowledge-curator" are one), as activityAuthorKey.
    var key: String {
        switch self {
        case .owner: "owner"
        case .host: "host"
        case .agent(let name):
            "agent:" + name.lowercased().replacingOccurrences(of: #"[-_.\s]+"#, with: " ", options: .regularExpression)
        }
    }

    var isAgent: Bool { if case .agent = self { true } else { false } }
}

/// One write to one note.
struct ActivityWrite: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case added, modified, deleted, renamed }

    /// Where its texts are kept.
    enum Texts: Equatable, Sendable {
        /// The Git ids of the note's text before and after it; nil: no note.
        case git(before: String?, after: String?)
        /// The versions it made in Kore Cloud, oldest first: a move is two,
        /// the note gone from one path and made at the other.
        case cloud([CloudVersion])
        case kept(NoteUndo.Edit)
    }

    struct CloudVersion: Hashable, Sendable {
        let path: String
        let version: Int
    }

    /// The same every time it is read.
    let id: String
    /// Writes made at one moment, as a commit holds them.
    let moment: String
    let author: ActivityAuthor
    let atMs: Int64
    let why: String?
    let path: String
    /// With `.renamed`: the path the note had.
    var oldPath: String?
    let kind: Kind
    let texts: Texts
    /// With `.deleted`: where the note went, when it was moved and the other
    /// half is a write of its own.
    var movedTo: String?
}

extension [ActivityWrite] {
    /// Newest first, with the two halves of each move as one rename. The half
    /// that made the note can be a later write: Kore Cloud keeps one text of
    /// a writer's edits minutes apart.
    func joiningMoves() -> [ActivityWrite] {
        guard contains(where: { $0.movedTo != nil }) else { return self }
        var joined = self
        for gone in self {
            guard let target = gone.movedTo, case .cloud(let left) = gone.texts,
                  let index = joined.lastIndex(where: { $0.path == target && $0.author.key == gone.author.key && $0.kind != .deleted && $0.atMs >= gone.atMs - 5_000 }),
                  case .cloud(let made) = joined[index].texts else { continue }
            let half = joined[index]
            joined[index] = ActivityWrite(id: half.id, moment: half.moment, author: half.author, atMs: half.atMs, why: half.why ?? gone.why,
                                          path: target, oldPath: gone.path, kind: .renamed, texts: .cloud(left + made))
            joined.removeAll { $0.id == gone.id }
        }
        return joined
    }
}

/// A note as a session left it: each once, with what the session did to it
/// from end to end.
struct SessionNote: Identifiable, Equatable, Sendable {
    var path: String
    var kind: ActivityWrite.Kind
    var oldPath: String?
    /// The session's writes to it, newest first.
    var writes: [ActivityWrite]
    var id: String { path }

    /// The path it had before the session.
    var pathBefore: String { oldPath ?? path }
}

/// One author's run of work: no pause over half an hour.
struct ActivitySession: Identifiable, Equatable, Sendable {
    let author: ActivityAuthor
    /// Newest first.
    let writes: [ActivityWrite]
    let notes: [SessionNote]

    /// Its first write: the same while the session goes on.
    var id: String { writes[writes.count - 1].id }
    var startMs: Int64 { writes[writes.count - 1].atMs }
    var endMs: Int64 { writes[0].atMs }
    var end: Date { Date(timeIntervalSince1970: Double(endMs) / 1000) }

    /// The longest pause inside one session.
    static let gapMs = AgentInk.gapMs
    /// Past this Kore says who, when and which notes, and no longer what.
    static let textsMs: Int64 = 90 * 24 * 60 * 60 * 1000

    init(_ writes: [ActivityWrite]) {
        self.writes = writes
        author = writes[0].author
        notes = Self.notes(of: writes)
    }

    /// Whether its words are still shown, and can be undone.
    func keepsTexts(at nowMs: Int64) -> Bool { nowMs - endMs < Self.textsMs }

    /// What it was for: the newest reason its author gave, else what it did.
    func title(name: (String) -> String) -> String {
        if let why = writes.lazy.compactMap(\.why).first(where: { !$0.isEmpty }) { return why }
        let kinds = Set(notes.map(\.kind))
        let verb = switch kinds.count == 1 ? kinds.first : nil {
        case .added: "Added"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        case .modified, nil: "Edited"
        }
        return notes.count == 1 ? "\(verb) \(name(notes[0].path))" : "\(verb) \(notes.count) notes"
    }

    /// `writes`, newest first, as sessions, the one that ended last first.
    /// Two authors who work at once each keep their own.
    static func sessions(of writes: [ActivityWrite]) -> [ActivitySession] {
        var runs: [[ActivityWrite]] = []
        var open: [String: Int] = [:]
        for write in writes {
            if let index = open[write.author.key], runs[index][runs[index].count - 1].atMs - write.atMs <= gapMs {
                runs[index].append(write)
            } else {
                open[write.author.key] = runs.count
                runs.append([write])
            }
        }
        return runs.map { ActivitySession($0) }
    }

    /// A note edited and then renamed is one renamed note, one deleted and
    /// made again is one edited note.
    private static func notes(of writes: [ActivityWrite]) -> [SessionNote] {
        var notes: [SessionNote] = []
        /// Which note a path stood for, at the point of the session reached.
        var known: [String: Int] = [:]
        for moment in writes.chunked(by: { $0.moment == $1.moment }) {
            // Looked up before any of the moment's own renames count.
            let before = known
            for write in moment {
                guard let index = before[write.path] else {
                    known[write.oldPath ?? write.path] = notes.count
                    notes.append(SessionNote(path: write.path, kind: write.kind, oldPath: write.oldPath, writes: [write]))
                    continue
                }
                notes[index].precede(with: write)
                if let old = write.oldPath {
                    if known[write.path] == index { known[write.path] = nil }
                    known[old] = index
                }
            }
        }
        return joiningCapitals(notes)
    }

    /// A note rewritten while only its letter case changed: Git lists it as
    /// one gone and one new, but on APFS the two are one file.
    private static func joiningCapitals(_ notes: [SessionNote]) -> [SessionNote] {
        var joined = notes
        for gone in notes where gone.kind == .deleted {
            guard let index = joined.firstIndex(where: { $0.kind == .added && $0.path != gone.path && $0.path.lowercased() == gone.path.lowercased() }) else { continue }
            joined[index].kind = .renamed
            joined[index].oldPath = gone.path
            joined[index].writes += gone.writes
            joined.removeAll { $0 == gone }
        }
        return joined
    }
}

private extension SessionNote {
    /// `write` came before those it already has.
    mutating func precede(with write: ActivityWrite) {
        writes.append(write)
        switch (write.kind, kind) {
        case (.modified, _), (.added, .deleted), (.deleted, .deleted): break
        case (.added, _): (kind, oldPath) = (.added, nil)
        // There before the session too, under the name it has here.
        case (.deleted, _): wasAt(write.path)
        // Gone in the end: what was there is the note at its old name.
        case (.renamed, .deleted): path = write.oldPath ?? write.path
        case (.renamed, _): wasAt(write.oldPath ?? write.path)
        }
    }

    private mutating func wasAt(_ old: String) {
        (kind, oldPath) = old == path ? (.modified, nil) : (.renamed, old)
    }
}

extension Array {
    /// Neighbours that belong together, as `chunked(by:)` of Swift Algorithms.
    fileprivate func chunked(by together: (Element, Element) -> Bool) -> [ArraySlice<Element>] {
        var chunks: [ArraySlice<Element>] = []
        var start = 0
        for index in indices.dropFirst() where !together(self[index - 1], self[index]) {
            chunks.append(self[start..<index])
            start = index
        }
        return isEmpty ? [] : chunks + [self[start...]]
    }
}
