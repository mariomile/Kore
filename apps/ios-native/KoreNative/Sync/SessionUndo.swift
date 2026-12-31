import Foundation

/// A note some edits went through: what an Undo takes back. What an Undo did
/// is one too, and Put back takes that out by the same rules.
struct SessionChange: Codable, Equatable, Sendable {
    /// Where the edits left the note.
    let path: String
    /// Where it was before them.
    let pathBefore: String
    /// Oldest first.
    let edits: [NoteUndo.Edit]
    /// Where in the trash the file they took away went, when an Undo took it.
    let trashed: String?

    /// `edits` with those nobody wrote between as one: a note made and then
    /// filled in was made whole.
    init(path: String, pathBefore: String, edits: [NoteUndo.Edit], trashed: String? = nil) {
        self.path = path
        self.pathBefore = pathBefore
        self.trashed = trashed
        self.edits = edits.reduce(into: []) { joined, edit in
            if let last = joined.last, last.after == edit.before {
                joined[joined.count - 1] = NoteUndo.Edit(before: last.before, after: edit.after)
            } else {
                joined.append(edit)
            }
        }
    }
}

/// Takes changes back out of notes that may have moved or been removed, for
/// Activity on both apps. NoteUndo decides the words; this decides the files:
/// nothing is written over, and a file is trashed only once the note it gives
/// way to is back.
enum SessionUndo {
    /// What one note goes back to: the file it lives in now and the text it
    /// has there (nil: no file), and what undoing does.
    struct Step: Sendable {
        let path: String
        let now: String?
        /// Lines written in it since, which stay.
        let stayed: Int
        let action: Action
        /// The file in the trash that may hold the text that goes back.
        let trashed: String?

        enum Action: Sendable, Equatable {
            /// The edits made the note: it goes to the trash.
            case remove
            /// Its text goes back, at the same path.
            case rewrite(String)
            /// It was renamed only in letter case: on APFS both names are one
            /// file, so it is renamed back with its text, never trashed.
            case renameBack(to: String, String)
            /// It was renamed or moved: its file goes back to the old path
            /// with the text, never over a file there. When that text is
            /// there already, the new file is trashed.
            case moveBack(to: String, String)
        }

        /// Where the note goes back to, when that is another path.
        var target: String? {
            switch action {
            case .renameBack(let target, _), .moveBack(let target, _): target
            case .remove, .rewrite: nil
            }
        }

        /// What this step did, as a change to take back: the file it took
        /// away is at `trashed`.
        func change(trashed: String?) -> SessionChange {
            let text: String? = switch action {
            case .remove: nil
            case .rewrite(let text), .renameBack(_, let text), .moveBack(_, let text): text
            }
            return SessionChange(path: target ?? path, pathBefore: path, edits: [NoteUndo.Edit(before: now, after: text)], trashed: trashed)
        }

        /// `text` is what the note should hold, nil when it should go.
        init(path: String, restorePath: String, now: String?, text: String?, stayed: Int, trashed: String? = nil) {
            self.path = path
            self.trashed = trashed
            self.now = now
            self.stayed = stayed
            action = switch text {
            case nil: .remove
            case let text? where restorePath == path: .rewrite(text)
            case let text? where restorePath.compare(path, options: .caseInsensitive) == .orderedSame: .renameBack(to: restorePath, text)
            case let text?: .moveBack(to: restorePath, text)
            }
        }
    }

    /// What is on disk at `path`: missing, its text, or a file that could
    /// not be read (never taken for missing, so nothing is overwritten).
    enum Disk: Equatable {
        case missing
        case text(String)
        case unreadable

        static func read(_ path: String, root: URL) -> Disk {
            let url = root.appending(path: path)
            guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return .unreadable }
            return .text(text)
        }

        /// Whether `text` can go here: nothing there, or that text already.
        func isFree(for text: String) -> Bool { self == .missing || holds(text) }

        func holds(_ text: String?) -> Bool {
            switch self {
            case .missing: text == nil
            case .text(let now): now == text
            case .unreadable: false
            }
        }
    }

    /// A note an undo leaves as it is, and why.
    struct LeftNote: Codable, Sendable, Equatable {
        let path: String
        let reason: String
    }

    struct Plan: Sendable {
        var steps: [Step] = []
        var left: [LeftNote] = []
    }

    /// The plan to take `changes` back: what was written since stays. A note
    /// NoteUndo can't take apart, not a note, unreadable, or renamed from a
    /// name another note has now is left as it is; the others still go back.
    static func plan(_ changes: [SessionChange], root: URL) -> Plan {
        var plan = Plan()
        for note in changes {
            func leave(_ reason: String, at path: String? = nil) { plan.left.append(LeftNote(path: path ?? note.path, reason: reason)) }
            guard VaultPath.isNote(note.path) else { leave("not a note"); continue }
            let now: String?
            switch Disk.read(note.path, root: root) {
            case .unreadable: leave("couldn’t be read"); continue
            case .missing: now = nil
            case .text(let text): now = text
            }
            let undo = NoteUndo.plan(note.edits, now: now)
            if let why = undo.left { leave(why.words); continue }
            let text: String?
            switch undo.change {
            // Already as it was, but for its name; one that is gone was moved
            // back, or away, by hand.
            case .none where note.pathBefore == note.path || now == nil: continue
            case .none: text = now
            case .write(let restored): text = restored
            case .remove: text = nil
            }
            let step = Step(path: note.path, restorePath: note.pathBefore, now: now, text: text, stayed: undo.stayed, trashed: note.trashed)
            // A note made again at the old name since the rename: putting the
            // renamed one back would overwrite it.
            if case .moveBack(let target, let text) = step.action, !Disk.read(target, root: root).isFree(for: text) {
                leave("a note is there again", at: target); continue
            }
            plan.steps.append(step)
        }
        return plan
    }

    /// What running a plan did.
    struct Outcome: Sendable {
        /// The notes written back.
        var restored: [String] = []
        /// The files moved to the trash, and where in it each went.
        var trashed: [String: String] = [:]
        /// What is no longer at its path: the trashed files and the renamed ones.
        var departures: [Departure] = []
        /// Lines written since in the notes that went back, which stay.
        var stayed = 0
        /// The notes it could not take back after all.
        var left: [LeftNote] = []
        /// The steps that were done.
        var done: [Step] = []
    }

    /// Runs a plan, checking each note again just before it is touched. A
    /// note that fails is left and named; the others still go back.
    static func apply(_ steps: [Step], in vault: Vault) -> Outcome {
        var outcome = Outcome()
        for step in steps {
            let left = vault.writing(step.path, step.target ?? step.path) { run(step, in: vault, &outcome) }
            if let left { outcome.left.append(left) } else {
                outcome.stayed += step.stayed
                outcome.done.append(step)
            }
        }
        return outcome
    }

    /// One step; the note it left as it is, if it did.
    private static func run(_ step: Step, in vault: Vault, _ outcome: inout Outcome) -> LeftNote? {
        func restored(_ path: String) {
            Vault.wrote(vault.url(for: path))
            outcome.restored.append(path)
        }
        func trash() -> LeftNote? {
            guard let trashed = try? vault.trash(step.path) else {
                return LeftNote(path: step.path, reason: "couldn’t be moved to the trash")
            }
            outcome.trashed[step.path] = trashed
            outcome.departures.append(Departure(path: step.path, movedTo: step.target))
            return nil
        }
        guard Disk.read(step.path, root: vault.root).holds(step.now) else {
            return LeftNote(path: step.path, reason: "changed while undoing")
        }
        do {
            switch step.action {
            case .remove:
                return trash()
            case .rewrite(let text):
                if step.now == nil {
                    try bringBack(text, to: step.path, from: step.trashed, in: vault)
                } else {
                    try rewrite(step.path, step.now, as: text, in: vault)
                }
                restored(step.path)
            case .renameBack(let target, let text):
                try renameBack(step.path, to: target, text, in: vault)
                restored(target)
                outcome.departures.append(Departure(path: step.path, movedTo: target))
            case .moveBack(let target, let text):
                let there = Disk.read(target, root: vault.root)
                guard there.isFree(for: text) else { return LeftNote(path: target, reason: "a note is there again") }
                if there != .missing {
                    restored(target)
                    return trash()
                }
                try moveBack(step, to: target, text, in: vault)
                restored(target)
                outcome.departures.append(Departure(path: step.path, movedTo: target))
            }
        } catch is ChangedMeanwhile {
            return LeftNote(path: step.path, reason: "changed while undoing")
        } catch {
            return LeftNote(path: step.target ?? step.path, reason: "couldn’t be written")
        }
        return nil
    }

    private struct ChangedMeanwhile: Error {}

    /// `text` in place of `now`, which the file must still hold.
    private static func rewrite(_ path: String, _ now: String?, as text: String, in vault: Vault) throws {
        var isStill = false
        try vault.change(path) { onDisk in
            isStill = onDisk == now
            return isStill ? text : nil
        }
        guard isStill else { throw ChangedMeanwhile() }
    }

    /// The file itself goes back to its old path, then takes the old text; it
    /// returns to where it was when it can't.
    private static func moveBack(_ step: Step, to target: String, _ text: String, in vault: Vault) throws {
        try vault.restore(step.path, to: target)
        guard text != step.now else { return }
        do { try rewrite(target, step.now, as: text, in: vault) } catch {
            try vault.restore(target, to: step.path)
            throw error
        }
    }

    /// A note that has no file at `path`, back with `text`: the `trashed` file
    /// itself while it still holds it, or a new one. Neither goes over a file
    /// made at that name meanwhile.
    private static func bringBack(_ text: String, to path: String, from trashed: String?, in vault: Vault) throws {
        if let trashed, Disk.read(trashed, root: vault.root).holds(text) { return try vault.restore(trashed, to: path) }
        let url = vault.url(for: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
    }

    /// Writes the old text, then renames the file through a spare name: on
    /// APFS both spellings are one file, which a direct move refuses as
    /// already there.
    private static func renameBack(_ path: String, to target: String, _ text: String, in vault: Vault) throws {
        let files = FileManager.default, current = vault.url(for: path)
        let spare = current.deletingLastPathComponent().appending(path: ".kore-undo-\(UUID().uuidString).md")
        try text.write(to: current, atomically: true, encoding: .utf8)
        try files.moveItem(at: current, to: spare)
        do { try files.moveItem(at: spare, to: vault.url(for: target)) } catch {
            try files.moveItem(at: spare, to: current)
            throw error
        }
    }
}
