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
        guard let page = Self.page(for: url, in: store.vault) else {
            notify("Kore can\u{2019}t show \u{201C}\(url.lastPathComponent)\u{201D}", failed: true)
            return
        }
        bringForward(page)
    }

    /// A file of the vault is its own page, any other one opens where it is.
    private static func page(for url: URL, in vault: Vault) -> MacRoute? {
        if let path = vault.path(holding: url), let page = page(of: path) { return page }
        return OutsideFile(url).map { .outside($0.url.path) }
    }

    /// The files opened while Kore had no vault yet.
    func openWaitingFiles() {
        let files = waitingFiles
        waitingFiles = []
        files.forEach(openFromDisk)
    }

    /// The tab that shows `page` comes to the front, or a new one does.
    func bringForward(_ page: MacRoute) {
        guard let tab = tabs.all.first(where: { $0.pane(showing: page) != nil }), let pane = tab.pane(showing: page) else { return newTab(page) }
        tabs.select(tab.id)
        tabs.front.focus(pane)
    }

    /// A link in a file outside the vault: the file beside it, else a note or
    /// file of the vault. A click never makes a note, as one in the vault does.
    func openLink(_ target: String, from file: OutsideFile) {
        let (name, bare) = Self.linkName(target)
        if bare.isEmpty {
            if let fragment = BlockIds.fragment(of: name) {
                NotificationCenter.default.post(name: .koreRevealOffset, object: file.path, userInfo: ["fragment": fragment])
            }
        } else if let store, let beside = file.linked(target), let page = Self.page(for: beside.url, in: store.vault) {
            follow(page, in: .clicked)
        } else if linkedNote(bare) != nil || Self.dayFormatter.date(from: bare) != nil {
            openLink(target)
        } else if !openFile(bare, in: .clicked) {
            notify("There is no \u{201C}\(bare)\u{201D} beside this file or in your vault", failed: true)
        }
    }

    /// Add to vault: a copy of `file` goes in `folder`, and every tab on the
    /// file is on the copy. `holding` is what the page shows now, for words
    /// not saved yet and a file that is gone.
    func addToVault(_ file: OutsideFile, in folder: String, holding: Data?) async {
        guard let store else { return }
        do {
            let path = try await store.add(file, to: folder, holding: holding)
            guard let page = Self.page(for: store.vault.url(for: path), in: store.vault) else { return }
            tabs.replace(.outside(file.url.path), with: page)
            notify("Added to \(folder.isEmpty ? "your vault" : FolderTree.name(of: folder)). This is the copy.", seconds: 4.2)
        } catch {
            notify("Couldn\u{2019}t add \u{201C}\(file.name)\u{201D} to your vault", failed: true)
        }
    }
}
