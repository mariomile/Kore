import Foundation

/// One passage of a note replaced by another (Tauri's note-edit.ts): the
/// exact current text must stand once in the body, so an edit made for an
/// older version of the note is refused instead of landing somewhere else.
/// The frontmatter is out of reach, and a private note takes none.
struct NoteEdit: Equatable, Sendable {
    let oldText: String
    let newText: String

    /// Why the note was left as it is, in words for the person.
    enum Refusal: LocalizedError {
        case isPrivate, notFound, ambiguous, noChange

        var errorDescription: String? {
            switch self {
            case .isPrivate: "the note is private now, so it was left alone."
            case .notFound: "that text has changed since, so it was left alone."
            case .ambiguous: "that text is in the note more than once, so it was left alone."
            case .noChange: "there is nothing to change."
            }
        }
    }

    /// `source` with the passage replaced.
    func applied(to source: String) throws -> String {
        let head = NoteFrontmatter(source)
        guard !head.isPrivate else { throw Refusal.isPrivate }
        guard oldText != newText else { throw Refusal.noChange }
        let text = source as NSString
        let body = NSRange(location: head.bodyOffset, length: text.length - head.bodyOffset)
        let found = text.range(of: oldText, options: .literal, range: body)
        guard found.location != NSNotFound else { throw Refusal.notFound }
        let rest = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
        guard text.range(of: oldText, options: .literal, range: rest).location == NSNotFound else { throw Refusal.ambiguous }
        return text.replacingCharacters(in: found, with: newText)
    }
}
