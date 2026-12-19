import Foundation

/// The vault's layout as Kore Cloud gives it (`GET /sync/layout`, Worker
/// 0.9.6; core's `VaultLayout`): what the Mac reads from `.obsidian/` and
/// `.kore.json`. Hidden files never sync, so without it an iPhone named notes
/// by their heading and filed new ones outside the folders the vault has.
///
/// Kept in the vault's own `.kore/`, which no sync carries: the widgets and
/// the share sheet find it there too, and it goes when the vault does. A
/// vault with an `.obsidian/` of its own here never needs it.
struct CloudLayout: Codable, Equatable, Sendable {
    let dailyFolder: String
    let dailyFormat: String
    let dailyTemplate: String
    /// Nil is Kore's `assets`.
    let attachmentFolder: String?
    let newNoteFolder: String
    /// `slug` or `title`.
    let noteFileNames: String
    let templatesFolder: String
    let templateDateFormat: String?
    let templateTimeFormat: String?
    /// `kore`, `obsidian`, `files` or `custom`.
    let dailySource: String

    static func file(_ root: URL) -> URL { root.appendingPathComponent(".kore/cloud-layout.json") }

    static func load(root: URL) -> CloudLayout? {
        guard !FileManager.default.fileExists(atPath: root.appendingPathComponent(".obsidian").path) else { return nil }
        return stored(root: root)
    }

    private static func stored(root: URL) -> CloudLayout? {
        (try? Data(contentsOf: file(root))).flatMap { try? JSONDecoder().decode(CloudLayout.self, from: $0) }
    }

    /// Keeps it for the next launch; true when it says something new.
    func save(root: URL) throws -> Bool {
        guard self != Self.stored(root: root) else { return false }
        let file = Self.file(root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
        return true
    }

    /// For a Kore Cloud that gives none (an older Worker): what another one
    /// said no longer stands. True when there was something to forget.
    static func forget(root: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: file(root).path) else { return false }
        try FileManager.default.removeItem(at: file(root))
        return true
    }
}
