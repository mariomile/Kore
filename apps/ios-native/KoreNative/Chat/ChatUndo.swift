import Foundation

/// Undo for what the chat changed (Kore's "one Undo away", #860): each note
/// goes back to the text it had before, through the same guarded write, and
/// only while it still reads as the chat left it. A note the chat created
/// goes to the vault's trash.
enum ChatUndo {
    enum Failure: LocalizedError {
        case movedOn(String)
        var errorDescription: String? {
            switch self {
            case .movedOn(let path): "\((path as NSString).lastPathComponent) changed since, so it was left as it is."
            }
        }
    }

    /// Puts every note back, last change first. Checks them all before
    /// writing any, so an Undo never lands halfway. One that is back already
    /// (a page's "Previous version" did it) counts as done.
    static func revert(_ changes: [NoteChange], in vault: Vault) throws {
        let left = try changes.filter { change in
            let now = try? vault.read(change.path)
            if now == nil, change.before == nil, !Vault.present(vault.url(for: change.path)) { return false }
            if let now, now == change.before { return false }
            guard now ?? "" == change.after else { throw Failure.movedOn(change.path) }
            return true
        }
        for change in left.reversed() {
            if let before = change.before {
                _ = try vault.save(before, to: change.path, base: change.after)
            } else {
                try vault.writing(change.path) {
                    guard try vault.read(change.path) == change.after else { throw Failure.movedOn(change.path) }
                    _ = try vault.trash(change.path)
                }
            }
        }
    }
}
