import Foundation

/// A new note before its first word: a path kept for it and the text its page
/// starts from. There is no file yet, so a note left untouched leaves nothing
/// behind, and choosing another folder moves nothing.
struct NoteDraft: Equatable {
    /// The folder it was asked for in; the vault's top by default.
    let folder: String
    /// The type it was made as, whatever its folder. A folder that is a
    /// type's home gives its own.
    let type: String?
    /// Fields it starts with (a board lane's, a calendar day's).
    let values: [String: FrontmatterValue]
    let text: String
}

extension VaultStore {
    /// A new note, in `folder` or in its type's home, that gets its file with its first save.
    func newDraft(of type: NoteType? = nil, in folder: String? = nil, values: [String: FrontmatterValue] = [:]) -> NoteSummary {
        let (path, draft) = compose(type: type, folder: folder, values: values)
        drafts[path] = draft
        return NoteSummary(path: path, title: "Untitled", preview: "", modified: Date(), folder: Vault.folder(of: path))
    }

    /// The draft at `path` belongs in `folder` now: its page goes on there,
    /// with whatever was typed in it meanwhile. With its first save under way
    /// the file is moved instead, once it is there.
    func moveDraft(_ path: String, to folder: String) async throws {
        guard let draft = drafts[path], draft.folder != folder else { return }
        let file = vault.url(for: path)
        _ = await NoteWrites.shared.settled(file)
        if drafts[path] == draft {
            repath(draft, from: path, folder: folder)
        } else if Vault.present(file) {
            _ = try await move(summary(at: path), toFolder: folder)
        }
    }

    /// Another note took the draft's name before its first save: it goes on
    /// under the next free one. False when no draft is kept there.
    func renameDraft(_ path: String) -> Bool {
        guard let draft = drafts[path] else { return false }
        repath(draft, from: path, folder: draft.folder)
        return true
    }

    /// The draft's own page saved it: a note with a file, opened just now.
    /// Only that page may say so: a file landing at `path` from elsewhere is
    /// another note.
    func draftLanded(_ path: String) {
        if drafts.removeValue(forKey: path) != nil { recordOpen(path) }
    }

    /// The draft's page closed with nothing written in it.
    func dropDraft(_ path: String) { drafts[path] = nil }

    /// The names no other new note may take.
    var draftPaths: Set<String> { Set(drafts.keys) }

    private func repath(_ draft: NoteDraft, from path: String, folder: String) {
        let (new, moved) = compose(type: draft.type.flatMap { self.type($0) }, folder: folder, values: draft.values)
        drafts[path] = nil
        drafts[new] = moved
        pagesFollow(from: path, to: new)
    }

    private func compose(type: NoteType?, folder: String?, values: [String: FrontmatterValue]) -> (path: String, draft: NoteDraft) {
        let homed = folder.flatMap(self.type(homedIn:))
        let made: Vault.NewNote
        if let shape = type ?? homed {
            // Its home may keep each note in a folder of its own.
            let elsewhere = shape.key == homed?.key ? nil : folder
            made = vault.newNote(of: shape, in: elsewhere, members: members(of: shape.key), values: values, besides: draftPaths)
        } else {
            made = Vault.NewNote(text: Vault.newNoteText(title: "Untitled"), name: "Untitled", folder: folder ?? "")
        }
        let draft = NoteDraft(folder: folder ?? type?.homeFolder ?? "", type: type?.key, values: values, text: made.text)
        return (vault.freePath(for: made.name, in: made.folder, besides: draftPaths), draft)
    }
}
