import Foundation

/// A file in the trash, with all it takes to have it back as it was.
struct TrashedFile: Sendable {
    let path: String
    let trashed: String
    fileprivate let ties: FileTies
}

/// What Kore keeps of a file by its path, outside it: its pin, and what this
/// device remembers of a live page (versions, permissions, picture).
private struct FileTies: Sendable {
    let memory: URL?
    let isPinned: Bool
    /// It was above the pin of this name.
    let before: String?
}

/// Moving, renaming and trashing a file that is no note (a photo, a PDF, a
/// canvas, a live page), from either app: the links to it follow, and what
/// shows it hears.
extension VaultStore {
    /// Moves the file into `folder` ("" is the vault's root). Returns where it is now.
    func moveFile(_ path: String, toFolder folder: String) async throws -> String {
        try await relocating(path) { try $0.move(path, toFolder: folder) }
    }

    /// Gives a canvas another name, in its folder. Returns where it is now.
    func renameCanvas(_ path: String, to name: String) async throws -> String {
        let next = CanvasLibrary.path(of: name, beside: path)
        return try await relocating(path) { (next, try $0.relocate(path, to: next, taken: CanvasDocument.displayName(next))) }
    }

    /// Gives the page at `path` another name: the one in its mark. The file
    /// stays where it is, so its pin and permissions do too, and the title
    /// drawn inside the page is the page's own.
    func renameLivePage(_ path: String, to name: String) throws {
        try vault.edit(path) { html in
            guard let next = LivePageFile.renamed(html, to: String(name.prefix(LivePageManifest.nameLimit))) else { throw CocoaError(.fileReadCorruptFile) }
            return next
        }
        filesChangedHere([path])
    }

    private func relocating(_ path: String, _ change: @escaping @Sendable (Vault) throws -> (path: String, relinked: [String])) async throws -> String {
        let vault = vault
        let moved = try await Task.detached(priority: .userInitiated) { try change(vault) }.value
        guard moved.path != path else { return path }
        tie(untie(path), to: moved.path)
        fileMoved(from: path, to: moved.path)
        filesChangedHere([path, moved.path])
        await relinked(moved.relinked)
        return moved.path
    }

    /// Moves the file to the vault's `.trash/`. Returns what `restoreFile` takes, for Undo.
    func trashFile(_ path: String) async throws -> TrashedFile {
        let vault = vault
        let trashed = try await Task.detached(priority: .userInitiated) { try vault.trash(path) }.value
        fileMoved(from: path, to: trashed)
        let gone = TrashedFile(path: path, trashed: trashed, ties: untie(path))
        filesChangedHere([path])
        return gone
    }

    /// Puts a trashed file back whole. False when it can't go there: another has its place now.
    func restoreFile(_ gone: TrashedFile) async -> Bool {
        let vault = vault
        guard (try? await Task.detached(priority: .userInitiated) { try vault.restore(gone.trashed, to: gone.path) }.value) != nil else { return false }
        fileMoved(from: gone.trashed, to: gone.path)
        tie(gone.ties, to: gone.path)
        filesChangedHere([gone.path])
        return true
    }

    private func untie(_ path: String) -> FileTies {
        let id = VaultPin(kind: .page, target: path).id, place = pins.firstIndex { $0.id == id }
        let ties = FileTies(memory: LivePageMemory(page: path, vault: vaultID).setAside(), isPinned: place != nil,
                            before: place.flatMap { pins.indices.contains($0 + 1) ? pins[$0 + 1].id : nil })
        if ties.isPinned { unpin(id) }
        return ties
    }

    private func tie(_ ties: FileTies, to path: String) {
        if let memory = ties.memory { LivePageMemory(page: path, vault: vaultID).bringBack(memory) }
        if ties.isPinned { pin(VaultPin(kind: .page, target: path), before: ties.before) }
    }

    /// Files a person changed on this device: what shows them reads them
    /// again, and sync sends them.
    func filesChangedHere(_ paths: [String]) {
        Vault.filesChanged(paths)
        onLocalChange?(paths)
    }

    /// How many notes show the file, or link to it.
    func notesShowing(file path: String) async -> Int {
        let vault = vault
        return await Task.detached(priority: .userInitiated) { vault.notesShowing(file: path).count }.value
    }
}

extension Vault {
    /// The notes that name the file by its path, or by its bare name alone:
    /// as a picture, a card or a cover, or in a link.
    func notesShowing(file path: String) -> Set<String> {
        guard let index else { return [] }
        let bare = isFoundByName(path) ? (path as NSString).lastPathComponent : nil, name = bare ?? path
        var notes = Set(index.rows("SELECT note_path FROM attachments WHERE path = ?1 OR lower(path) = lower(?2)", [.path(path), .path(name)]) { $0.text(0) })
        let layout = NoteLayout.load(root: root)
        for source in (try? index.notesThatMayLinkFile(named: bare)) ?? [] where !notes.contains(source) {
            guard let text = try? read(source) else { continue }
            let isLinked = IndexedNote(path: source, source: text, layout: layout).links.contains { link in
                guard link.isWiki, let file = NoteReference.embeddedAttachment(LinkRespelling.Wiki(link.target).name) else { return false }
                return file == path || file.caseInsensitiveCompare(name) == .orderedSame
            }
            if isLinked { notes.insert(source) }
        }
        return notes
    }
}
