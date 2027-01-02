import AppKit

/// A change of the note's text made on the lines that change alone: TextKit
/// lets go of the height of every line it is given again, and the styler styles
/// each one.
extension NSTextStorage {
    /// Lines that stay are left alone once this many characters stand between
    /// two that change: an agent writes a property, and a line at the end.
    static let linesApart = 3_000
    /// Every piece costs the styler a look at the whole text: past this many,
    /// one edit from the first to the last costs less.
    private static let mostPieces = 4

    /// Makes `change`, the last lines first so that each stands where it says.
    /// Never inside one `beginEditing`: that makes a single edit of them again,
    /// with all the lines between.
    func write(_ change: TextChange) {
        for piece in pieces(of: change) { replaceCharacters(in: piece.range, with: piece.string) }
    }

    /// A private note is written in one piece: between two of them it could
    /// read as not private, and a link in it would ask the web.
    private func pieces(of change: TextChange) -> [TextChange.Stretch] {
        guard !NoteText.isPrivate(string), !NoteText.isPrivate(change.text) else { return [change.whole] }
        let pieces = change.stretches(apart: Self.linesApart)
        return pieces.count > Self.mostPieces ? [change.whole] : pieces
    }
}
