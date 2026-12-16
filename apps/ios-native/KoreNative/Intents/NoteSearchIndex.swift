import AppIntents
import CoreSpotlight
import CryptoKit

/// Puts every note in the iPhone's own search as a `NoteEntity`: Spotlight
/// shows it with Kore as the source, its semantic index lets Siri find it by
/// meaning, and a tap runs Open Note. Titles and previews go only into the
/// on-device index; nothing leaves the phone.
enum NoteSearchIndex {
    /// What the phone's search holds already, by path: each note's `stamp`.
    /// In Caches, per vault and app build, so a new build sends everything again.
    private static func sentFile(_ root: URL) -> URL {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let key = SHA256.hash(data: Data((root.path + "\n" + build).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return URL.cachesDirectory.appendingPathComponent("spotlight-sent-\(key).json")
    }

    static func stamp(_ note: NoteSummary) -> String {
        "\(note.modified.timeIntervalSince1970)|\(note.pinned)|\(note.title)|\(note.preview)"
    }

    /// The notes to send and the paths to drop, given what was sent before.
    static func changes(sent: [String: String], notes: [NoteSummary]) -> (send: [NoteSummary], drop: [String]) {
        let paths = Set(notes.map(\.path))
        return (notes.filter { sent[$0.path] != stamp($0) }, sent.keys.filter { !paths.contains($0) })
    }

    /// Brings the phone's search in line with the vault: only notes that
    /// changed since the last time are sent. Another vault, or the first
    /// time, clears it and sends them all.
    static func refresh(with notes: [NoteSummary], root: URL) async {
        let index = CSSearchableIndex.default(), file = sentFile(root)
        let known = UserDefaults.standard.string(forKey: "spotlight.sent") == file.lastPathComponent
        let sent = known ? (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))) : nil
        do {
            if sent == nil { try await index.deleteAppEntities(ofType: NoteEntity.self) }
            let (send, drop) = changes(sent: sent ?? [:], notes: notes)
            if !drop.isEmpty { try await index.deleteAppEntities(identifiedBy: drop, ofType: NoteEntity.self) }
            if !send.isEmpty { try await index.indexAppEntities(send.map { NoteEntity($0) }) }
            guard sent == nil || !send.isEmpty || !drop.isEmpty else { return }
            let now = Dictionary(notes.map { ($0.path, stamp($0)) }, uniquingKeysWith: { $1 })
            try JSONEncoder().encode(now).write(to: file, options: .atomic)
            UserDefaults.standard.set(file.lastPathComponent, forKey: "spotlight.sent")
        } catch {
            print("[kore-native] spotlight_error \(error.localizedDescription)")
        }
    }

    /// One note changed: refresh just its entry.
    static func update(_ note: NoteSummary) async {
        try? await CSSearchableIndex.default().indexAppEntities([NoteEntity(note)])
    }

    /// A note left (deleted, renamed or moved away): drop its entry.
    static func remove(_ path: String) async {
        try? await CSSearchableIndex.default().deleteAppEntities(identifiedBy: [path], ofType: NoteEntity.self)
    }
}
