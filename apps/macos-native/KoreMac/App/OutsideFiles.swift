import AppKit

/// Files from Finder: Open With Kore, a file dropped on Kore's icon.
extension MacSession {
    /// Opens a file from anywhere on the Mac, in the tab that has it already
    /// or a new one: a file of the open vault as its own page, any other
    /// where it is.
    func openFromDisk(_ url: URL) {
        guard let store else { waitingFiles.append(url); return }
        NSApp.activate()
        showsSettings = false
        if let path = store.vault.path(holding: url), let page = Self.page(of: path) { return bringForward(page) }
        guard let file = OutsideFile(url) else {
            return notify("Kore can\u{2019}t show \u{201C}\(url.lastPathComponent)\u{201D}", failed: true)
        }
        bringForward(.outside(file.url.path))
    }

    /// The files opened while Kore had no vault yet.
    func openWaitingFiles() {
        let files = waitingFiles
        waitingFiles = []
        files.forEach(openFromDisk)
    }

    private func bringForward(_ page: MacRoute) {
        guard let tab = tabs.first(where: { $0.pane(showing: page) != nil }), let pane = tab.pane(showing: page) else { return newTab(page) }
        select(tab.id)
        focusPane(pane)
    }

    /// A link in a file outside the vault: the file beside it, else a note or
    /// file of the vault. A click never makes a note, as one in the vault does.
    func openLink(_ target: String, from file: OutsideFile) {
        let (name, bare) = Self.linkName(target)
        if bare.isEmpty {
            if let fragment = BlockIds.fragment(of: name) {
                NotificationCenter.default.post(name: .koreRevealOffset, object: file.path, userInfo: ["fragment": fragment])
            }
        } else if let beside = file.linked(target) {
            go(.outside(beside.url.path))
        } else if linkedNote(bare) != nil || Self.dayFormatter.date(from: bare) != nil {
            openLink(target)
        } else if !openFile(bare) {
            notify("There is no \u{201C}\(bare)\u{201D} beside this file or in your vault", failed: true)
        }
    }

    /// Add to vault: a copy of `file` goes in `folder`, and every tab on the
    /// file is on the copy. `holding` is what the page shows now, for words
    /// not saved yet and a file that is gone.
    func addToVault(_ file: OutsideFile, in folder: String, holding: Data?) async {
        guard let store else { return }
        let vault = store.vault
        do {
            let path = try await Task.detached(priority: .userInitiated) { try file.copy(into: vault, folder: folder, holding: holding) }.value
            RecentFolders().remember(folder)
            if file.kind == .note { store.noteChangedOnDisk(path) } else { Vault.filesChanged([path]) }
            guard let page = Self.page(of: path) else { return }
            replace(.outside(file.url.path), with: page)
            notify("Added to \(folder.isEmpty ? "your vault" : FolderTree.name(of: folder)). This is the copy.", seconds: 4.2)
        } catch {
            notify("Couldn\u{2019}t add \u{201C}\(file.name)\u{201D} to your vault", failed: true)
        }
    }
}
