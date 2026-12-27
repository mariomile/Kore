import Foundation

extension Vault {
    /// Says a file of the vault was just written, so it syncs now. Every
    /// write of a note or file goes through here, except sync's own.
    static func wrote(_ url: URL) {
        NotificationCenter.default.post(name: .koreVaultWrote, object: url)
    }

    /// Calls `body` on the main thread with the vault-relative path of every
    /// write under `root`. The one writing never waits for it: a save holds
    /// locks the main thread may want, and quitting waits for the save, so an
    /// observer on the `.main` queue (a post waits for those) would stop the
    /// app for good.
    static func onWrote(under root: URL, _ body: @escaping @MainActor (String) -> Void) -> NSObjectProtocol {
        let folders = [root.path + "/", root.standardizedFileURL.path + "/"]
        return NotificationCenter.default.addObserver(forName: .koreVaultWrote, object: nil, queue: nil) { note in
            guard let url = note.object as? URL else { return }
            let places = zip([url.path, url.standardizedFileURL.path], folders)
            guard let (place, folder) = places.first(where: { $0.hasPrefix($1) }) else { return }
            let path = String(place.dropFirst(folder.count))
            if Thread.isMainThread {
                MainActor.assumeIsolated { body(path) }
            } else {
                DispatchQueue.main.async { MainActor.assumeIsolated { body(path) } }
            }
        }
    }

    /// Says sync wrote or removed attachments at `paths`: the pages showing
    /// them look again.
    static func filesChanged(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        AttachmentNames.shared.forget()
        NotificationCenter.default.post(name: .koreFilesChangedOnDisk, object: paths)
    }
}

extension Notification.Name {
    /// Posted with the vault-relative path after something other than the
    /// open editor wrote a note (a Shortcut, Siri), so an editor showing it
    /// can reload instead of writing a conflict copy over it. `listed` in
    /// userInfo: the list already holds the change.
    static let koreNoteChangedOnDisk = Notification.Name("koreNoteChangedOnDisk")
    /// Attachments sync wrote or removed; the object is their paths.
    static let koreFilesChangedOnDisk = Notification.Name("koreFilesChangedOnDisk")
    /// Posted with the file's URL after this app wrote it in a vault
    /// (`Vault.wrote`): iOS has no watcher to tell sync what changed.
    static let koreVaultWrote = Notification.Name("koreVaultWrote")
    /// Posted with a note's or a folder's path before a rename, move or
    /// delete takes it: an open editor saves now, then stops writing there.
    /// `revive` in userInfo: the file stayed, so it writes again.
    static let koreRetireEditor = Notification.Name("koreRetireEditor")
    /// Posted with a `Departure` once another device's move of a note is on
    /// this disk: an editor open on it saves at the new path from here on.
    static let koreNoteMoved = Notification.Name("koreNoteMoved")
    /// object: the note path; userInfo["tag"]: the tag to add to its `tags:`.
    static let koreAddTag = Notification.Name("koreAddTag")
}
