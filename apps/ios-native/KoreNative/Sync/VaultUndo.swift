import Foundation

// Here and not in Vault.swift: the share sheet and the widgets compile the
// vault's files too, and have no use for NoteUndo.
extension Vault {
    /// Takes `edits` back out of the note at `path`, decided on the text the
    /// file holds as it is written. A note that only the edits made goes to
    /// the trash. Throws when the file can't be read or written.
    func undo(_ edits: [NoteUndo.Edit], at path: String) throws -> NoteUndo.Plan {
        struct NothingToWrite: Error {}
        var plan = NoteUndo.Plan(change: .none, stayed: 0, left: nil)
        try writing(path) {
            do {
                try change(path) { onDisk in
                    plan = NoteUndo.plan(edits, now: onDisk)
                    guard case .write(let text) = plan.change else { throw NothingToWrite() }
                    return text
                }
            } catch is NothingToWrite {
                if plan.change == .remove { _ = try trash(path) }
            }
        }
        return plan
    }
}
