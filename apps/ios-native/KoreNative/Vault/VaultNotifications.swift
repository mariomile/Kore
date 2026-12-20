import Foundation

extension Vault {
    /// Says a file of the vault was just written, so it syncs now. Every
    /// write of a note or file goes through here, except sync's own.
    static func wrote(_ url: URL) {
        NotificationCenter.default.post(name: .koreVaultWrote, object: url)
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
    /// object: the note path; userInfo["tag"]: the tag to add to its `tags:`.
    static let koreAddTag = Notification.Name("koreAddTag")
}
