import Foundation

extension Notification.Name {
    /// Posted with the vault-relative path after something other than the
    /// open editor wrote a note (a Shortcut, Siri), so an editor showing it
    /// can reload instead of writing a conflict copy over it.
    static let koreNoteChangedOnDisk = Notification.Name("koreNoteChangedOnDisk")
    /// Attachments Kore Cloud wrote or removed; the object is their paths.
    static let koreFilesChangedOnDisk = Notification.Name("koreFilesChangedOnDisk")
    /// Posted with a path before a rename, move or delete takes its file.
    static let koreRetireEditor = Notification.Name("koreRetireEditor")
    /// object: the note path; userInfo["tag"]: the tag to add to its `tags:`.
    static let koreAddTag = Notification.Name("koreAddTag")
}
