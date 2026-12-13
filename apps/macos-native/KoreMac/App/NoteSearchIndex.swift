import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Every note in the Mac's Spotlight (⌘Space): title and preview, Kore named
/// as the source, a click opens the note in Kore Native. The index lives on
/// this Mac only (Spotlight never sends it anywhere), as on the iPhone.
/// The shared store calls these as the vault is read and as notes change.
enum NoteSearchIndex {
    static let domain = "app.kore.native.mac.notes"

    static func replaceAll(with notes: [NoteSummary]) async {
        let index = CSSearchableIndex.default()
        do {
            try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
            let items = notes.map(item)
            // Batches keep a big vault from one huge index call.
            for start in stride(from: 0, to: items.count, by: 500) {
                try await index.indexSearchableItems(Array(items[start..<min(start + 500, items.count)]))
            }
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
