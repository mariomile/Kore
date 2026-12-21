import Foundation

/// The folder Kore (Tauri) for iPhone leaves for this app when its user moves
/// here, in the App Group both apps reach
/// (apps/desktop/src-tauri/src/native_handoff.rs):
///
///     tauri-handoff/handoff.json       what is here, counted as it was copied
///     tauri-handoff/settings.json      the settings document
///     tauri-handoff/vaults/<n>/…       a vault: its chats under `.kore/`, and
///                                      the files no other place holds
///
/// Keys are not in it: `TauriKeychain` reads those.
struct TauriHandoff: Sendable {
    struct Manifest: Codable, Equatable, Sendable {
        struct HandedVault: Codable, Equatable, Sendable {
            let name: String
            /// Relative to the handoff folder.
            let folder: String
            let conversations: Int
            let messages: Int
            let chatAttachments: Int
            let files: Int
            /// Files left out because Kore Cloud holds them.
            let left: Int
        }

        let version: Int
        let createdMs: Double
        /// The iPhone's own vault first, then the ones in iCloud Drive, which
        /// stay there and hand over their chats alone.
        let vaults: [HandedVault]
    }

    static let appGroup = "group.app.kore"
    private static let folderName = "tauri-handoff"
    /// Tells the old app that everything is here, so it stops syncing for good.
    private static let markerName = "tauri-handoff-imported.json"

    let container: URL
    let manifest: Manifest

    var folder: URL { container.appending(path: Self.folderName) }
    func folder(of vault: Manifest.HandedVault) -> URL { folder.appending(path: vault.folder) }

    static var sharedContainer: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    /// The handoff waiting in `container`; nil when there is none, or it was
    /// brought in already.
    static func waiting(in container: URL? = sharedContainer) -> TauriHandoff? {
        guard let container, !isImported(container),
              let data = try? Data(contentsOf: container.appending(path: "\(folderName)/handoff.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data), manifest.version == 1 else { return nil }
        return TauriHandoff(container: container, manifest: manifest)
    }

    private static func isImported(_ container: URL) -> Bool {
        FileManager.default.fileExists(atPath: container.appending(path: markerName).path(percentEncoded: false))
    }

    /// Whether the folder still holds what the old app counted. Its user can
    /// take it back at any moment, and a copy can be damaged.
    func check() throws {
        for vault in manifest.vaults {
            let root = folder(of: vault)
            guard try TauriFiles.paths(in: root).count == vault.files,
                  try TauriFiles.count(in: root.appending(path: ".kore/chat-attachments")) == vault.chatAttachments else { throw TauriMoveError.incomplete }
            guard vault.conversations > 0 else { continue }
            let index = try SQLite(TauriChats.database(root), readOnly: true)
            func rows(_ table: String) throws -> Int { Int(try index.rows("SELECT COUNT(*) FROM \(table)") { $0.int(0) }.first ?? 0) }
            guard try rows("chat_conversations") == vault.conversations,
                  try rows("chat_messages") == vault.messages else { throw TauriMoveError.incomplete }
        }
    }

    func settings() throws -> [String: Any] {
        let data = try Data(contentsOf: folder.appending(path: "settings.json"))
        guard let document = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw TauriMoveError.incomplete }
        return document
    }

    /// Tells the old app that everything is here. Its user may have gone back
    /// to it meanwhile, which takes the folder back or writes a newer one:
    /// what was read is then no longer all there is.
    func markImported() throws {
        guard Self.waiting(in: container)?.manifest == manifest else { throw TauriMoveError.incomplete }
        let marker = ["createdMs": manifest.createdMs, "importedMs": (Date().timeIntervalSince1970 * 1000).rounded()]
        try JSONEncoder().encode(marker).write(to: container.appending(path: Self.markerName), options: .atomic)
    }

    /// Removes a handoff that was brought in, at a launch after the one that
    /// did it: private notes don't stay behind in a second copy.
    static func tidy(_ container: URL? = sharedContainer) {
        guard let container, isImported(container) else { return }
        try? FileManager.default.removeItem(at: container.appending(path: folderName))
    }
}

/// Why the move stopped. Nothing is ever undone or marked as done then:
/// running it again picks up where it was.
enum TauriMoveError: LocalizedError, Equatable {
    case incomplete
    case keysUnavailable
    case keyRefused
    case cloudMissing
    case otherCloud(here: String)
    case chatsUnreadable

    var errorDescription: String? {
        switch self {
        case .incomplete: "The copy from the old app isn’t whole. Open the old Kore and let it prepare the move again."
        case .keysUnavailable: "Kore can’t read the old app’s keys right now. Unlock your iPhone and try again."
        case .keyRefused: "Your iPhone didn’t let Kore save a key. Try again."
        case .cloudMissing: "The old app keeps notes in Kore Cloud, but its sign-in isn’t on this iPhone. Connect Kore Cloud in Settings, Sync, then try again."
        case .otherCloud(let here): "This app is connected to another Kore Cloud (\(here)). Disconnect it in Settings, Sync, then try again."
        case .chatsUnreadable: "Kore couldn’t read every chat from the old app. Try again."
        }
    }
}
