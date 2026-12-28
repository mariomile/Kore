import Foundation

/// A live page in the trash, with all it takes to have it back as it was.
struct TrashedLivePage: Sendable {
    let path: String
    let trashed: String
    /// What this device kept of it: versions, permissions, picture.
    fileprivate let memory: URL?
    /// It was pinned, above the pin named `before`.
    fileprivate let isPinned: Bool
    fileprivate let before: String?
}

/// What a person does to a live page as a file: another name, the trash, back.
extension VaultStore {
    /// Gives the page at `path` another name: the one in its mark. The file
    /// stays where it is, so its pin and permissions do too, and the title
    /// drawn inside the page is the page's own.
    func renameLivePage(_ path: String, to name: String) throws {
        try vault.edit(path) { html in
            guard let next = LivePageFile.renamed(html, to: String(name.prefix(LivePageManifest.nameLimit))) else { throw CocoaError(.fileReadCorruptFile) }
            return next
        }
        Vault.filesChanged([path])
    }

    /// Moves the page to the vault's `.trash/`, with its pin and what this
    /// device kept of it.
    func trashLivePage(_ path: String) throws -> TrashedLivePage {
        let pin = VaultPin(kind: .page, target: path), place = pins.firstIndex { $0.id == pin.id }
        let trashed = try vault.trash(path)
        let gone = TrashedLivePage(path: path, trashed: trashed, memory: LivePageMemory(page: path, vault: vaultID).setAside(),
                                   isPinned: place != nil, before: place.flatMap { pins.indices.contains($0 + 1) ? pins[$0 + 1].id : nil })
        if gone.isPinned { unpin(pin.id) }
        Vault.filesChanged([path])
        return gone
    }

    /// Puts a trashed page back whole. Throws when it can't go there: another
    /// file has its place now.
    func restoreLivePage(_ gone: TrashedLivePage) throws {
        try vault.restore(gone.trashed, to: gone.path)
        if let memory = gone.memory { LivePageMemory(page: gone.path, vault: vaultID).bringBack(memory) }
        if gone.isPinned { pin(VaultPin(kind: .page, target: gone.path), before: gone.before) }
        Vault.filesChanged([gone.path])
    }
}
