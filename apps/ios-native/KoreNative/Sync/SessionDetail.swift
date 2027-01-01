import Foundation

/// One line of a note a session changed.
struct SessionLine: Identifiable, Equatable, Sendable {
    enum Kind: Sendable {
        case added
        /// Taken out by the session: struck.
        case removed
        /// Written by the session, then changed by the owner; in his words.
        case yours
        /// Taken out by the session, and back since its undo.
        case back
    }

    let id: Int
    let kind: Kind
    let text: String

    /// Under a line in the owner's words: "Claude wrote it, you changed it".
    func whose(_ author: ActivityAuthor) -> String { "\(author.label) wrote it, you changed it" }

    /// The line as VoiceOver reads it, mark and words as one. Spelled out: an
    /// element combined from its parts leaves out text that can be selected on
    /// some versions of macOS, and the line was only "added".
    func spoken(_ author: ActivityAuthor) -> String {
        switch kind {
        case .added: "added, \(text)"
        case .removed: "removed, \(text)"
        case .yours: "\(text), \(whose(author))"
        case .back: "back, \(text)"
        }
    }
}

/// What a session did to one note, ready to be shown.
struct SessionNoteDetail: Identifiable, Equatable, Sendable {
    let note: SessionNote
    /// What Undo takes back; nil when the texts are no longer kept.
    let change: SessionChange?
    let lines: [SessionLine]
    /// Beside the note's name: "3 lines", "new note", "as before".
    let words: String
    var id: String { note.path }

    /// `now` is the text the note holds on this device; `undone` and
    /// `left`, what the undo of the session did to it.
    init(_ note: SessionNote, texts: [String: NoteUndo.Edit], now: String?, undone: UndoneSession.Note? = nil, left: SessionUndo.LeftNote? = nil) {
        self.note = note
        let edits = note.writes.reversed().compactMap { texts[$0.id] }
        let change = edits.count == note.writes.count ? SessionChange(path: note.path, pathBefore: note.pathBefore, edits: edits) : nil
        self.change = change
        // An undo is shown over the text it found.
        let lines = change.map { Self.lines($0.edits, now: undone.map { $0.change.edits.first?.before } ?? now) } ?? []
        if let undone {
            self.lines = lines.compactMap { line in
                switch line.kind {
                case .removed: SessionLine(id: line.id, kind: .back, text: line.text)
                case .yours: line
                case .added, .back: nil
                }
            }
            words = if undone.change.edits.last?.after == nil { "in the trash" } else {
                switch undone.stayed {
                case 0: "as before"
                case 1: "1 line stays"
                default: "\(undone.stayed) lines stay"
                }
            }
        } else {
            self.lines = lines
            words = left?.reason ?? Self.words(note.kind, lines.count { $0.kind != .removed })
        }
    }

    private static func words(_ kind: ActivityWrite.Kind, _ written: Int) -> String {
        switch kind {
        case .added: "new note"
        case .deleted: "deleted"
        case .renamed: "renamed"
        case .modified: written == 1 ? "1 line" : written == 0 ? "edited" : "\(written) lines"
        }
    }

    /// The lines of each edit, those with words in them. Only the last edit's
    /// can be told from what the owner wrote over them.
    private static func lines(_ edits: [NoteUndo.Edit], now: String?) -> [SessionLine] {
        var out: [SessionLine] = []
        func add(_ kind: SessionLine.Kind, _ text: String) {
            guard AgentActivity.hasWords(text) else { return }
            out.append(SessionLine(id: out.count, kind: kind, text: text))
        }
        for (index, edit) in edits.enumerated() {
            let old = NoteMerge.lines(edit.before ?? ""), new = NoteMerge.lines(edit.after ?? "")
            let owner = index == edits.count - 1 && edit.after != nil ? now.map { LineDiff.hunks(new, NoteMerge.lines($0)) } ?? [] : []
            /// The owner's words for the session's line at `place`.
            func theirs(_ place: Int) -> String? {
                guard let hunk = owner.first(where: { $0.start <= place && place < $0.end }), hunk.lines.count == hunk.end - hunk.start else { return nil }
                return hunk.lines[place - hunk.start]
            }
            /// How far the new text is ahead of the old one's line numbers.
            var shift = 0
            for hunk in LineDiff.hunks(old, new) {
                old[hunk.start..<hunk.end].forEach { add(.removed, $0) }
                for (offset, line) in hunk.lines.enumerated() {
                    let changed = theirs(hunk.start + shift + offset)
                    add(changed == nil ? .added : .yours, changed ?? line)
                }
                shift += hunk.lines.count - (hunk.end - hunk.start)
            }
        }
        return out
    }
}
