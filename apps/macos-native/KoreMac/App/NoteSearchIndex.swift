import CoreSpotlight
import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// Every note in the Mac's Spotlight (⌘Space): title and preview, Kore named
/// as the source, a click opens the note in Kore Native. The index lives on
/// this Mac only (Spotlight never sends it anywhere), as on the iPhone.
/// The shared store calls these as the vault is read and as notes change.
enum NoteSearchIndex {
    static let domain = "app.kore.native.mac.notes"

    /// What Spotlight holds already, by path: each note's stamp. In Caches,
    /// per vault and app build, so a new build sends everything again.
    private static func sentFile(_ root: URL) -> URL {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let key = SHA256.hash(data: Data((root.path + "\n" + build).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return URL.cachesDirectory.appendingPathComponent("spotlight-sent-\(key).json")
    }

    private static func stamp(_ note: NoteSummary) -> String {
        "\(note.modified.timeIntervalSince1970)|\(note.pinned)|\(note.title)|\(note.preview)"
    }

    /// Brings Spotlight in line with the vault: only notes that changed since
    /// the last launch are sent. Another vault, or the first time, clears the
    /// domain and sends them all.
    static func refresh(with notes: [NoteSummary], root: URL) async {
        let index = CSSearchableIndex.default(), file = sentFile(root)
        let known = UserDefaults.standard.string(forKey: "spotlight.sent") == file.lastPathComponent
        let sent = known ? (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))) : nil
        do {
            if sent == nil { try await index.deleteSearchableItems(withDomainIdentifiers: [domain]) }
            let paths = Set(notes.map(\.path))
            let send = notes.filter { sent?[$0.path] != stamp($0) }
            let drop = (sent ?? [:]).keys.filter { !paths.contains($0) }
            if !drop.isEmpty { try await index.deleteSearchableItems(withIdentifiers: drop) }
            let items = send.map(item)
            // Batches keep a big vault from one huge index call.
            for start in stride(from: 0, to: items.count, by: 500) {
                try await index.indexSearchableItems(Array(items[start..<min(start + 500, items.count)]))
            }
            guard sent == nil || !send.isEmpty || !drop.isEmpty else { return }
            let now = Dictionary(notes.map { ($0.path, stamp($0)) }, uniquingKeysWith: { $1 })
            try JSONEncoder().encode(now).write(to: file, options: .atomic)
            UserDefaults.standard.set(file.lastPathComponent, forKey: "spotlight.sent")
        } catch {
            print("[kore-mac] spotlight_error \(error.localizedDescription)")
        }
    }

    /// One note changed: refresh just its entry.
    static func update(_ note: NoteSummary) async {
        try? await CSSearchableIndex.default().indexSearchableItems([item(note)])
    }

    /// A note left (deleted, renamed or moved away): drop its entry.
    static func remove(_ path: String) async {
        try? await CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: [path])
    }

    private static func item(_ note: NoteSummary) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = note.displayTitle
        attributes.contentDescription = note.preview
        attributes.contentModificationDate = note.modified
        if !note.folder.isEmpty { attributes.keywords = note.folder.split(separator: "/").map(String.init) }
        return CSSearchableItem(uniqueIdentifier: note.path, domainIdentifier: domain, attributeSet: attributes)
    }
}
