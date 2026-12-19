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
    /// The Mac's vault has an `.obsidian/`.
    let obsidian: Bool
    /// `kore`, `obsidian`, `files` or `custom`.
    let dailySource: String

    /// It comes from settings someone chose (core's `isVaultOwnLayout`).
    /// Otherwise it is Kore's defaults, which a Worker also gives when no Mac
    /// has published: they say nothing this vault does not know better.
    var isVaultOwn: Bool { obsidian || dailySource == "custom" }

    /// The templates folder, never outside the vault nor the whole of it.
    var templates: String {
        guard let folder = DailyLayout.normalize(templatesFolder), !folder.isEmpty else { return "templates" }
        return folder
    }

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
