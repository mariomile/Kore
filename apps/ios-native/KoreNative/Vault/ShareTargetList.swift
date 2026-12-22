import Foundation

/// The notes and folders the share sheet offers (core's share-targets.ts):
/// the extension cannot open the app's index, so the app leaves them in the
/// App Group, as Tauri's does, once the vault is read, and as it comes to the front
/// and goes to the background.
struct ShareTargetList: Codable, Equatable {
    struct Note: Codable, Equatable { let path, title: String, mtime: Double }
    struct Folder: Codable, Equatable { let path: String, count: Int }

    private static let mostNotes = 8_000

    var version = 1
    let notes: [Note]
    let folders: [Folder]
    let newNoteFolder: String
    /// The bookmark folders the X type's notes name (`raccolta`), for the
    /// sheet's Raccolta chips.
    var xCollections: [String] = []

    /// `notes` newest first. A folder counts the notes of those inside it.
    init(notes: [NoteSummary], newNoteFolder: String) {
        var counts: [String: Int] = [:]
        for note in notes {
            var folder = (note.path as NSString).deletingLastPathComponent
            while !folder.isEmpty {
                counts[folder, default: 0] += 1
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        self.notes = notes.prefix(Self.mostNotes).map { Note(path: $0.path, title: $0.displayTitle, mtime: $0.modified.timeIntervalSince1970 * 1000) }
        folders = counts.map { Folder(path: $0.key, count: $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.path < $1.path }
        self.newNoteFolder = newNoteFolder
    }

    static func publish(from vault: Vault, to group: URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Vault.appGroup)) {
        guard let group else { return print("[kore-native] share_targets_error no App Group") }
        // Also an empty list, for a vault with daily notes alone.
        var list = ShareTargetList(notes: vault.storedNotes() ?? vault.indexedNotes(), newNoteFolder: vault.newNoteFolder)
        list.xCollections = XPostShare.collections(in: vault)
        do {
            try JSONEncoder().encode(list).write(to: group.appendingPathComponent(ShareTargetsFile.name), options: .atomic)
        } catch {
            print("[kore-native] share_targets_error \(error.localizedDescription)")
        }
    }
}
