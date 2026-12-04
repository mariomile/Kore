import AppIntents
import CoreSpotlight

/// Puts every note in the iPhone's own search as a `NoteEntity`: Spotlight
/// shows it with Kore as the source, its semantic index lets Siri find it by
/// meaning, and a tap runs Open Note. Titles and previews go only into the
/// on-device index; nothing leaves the phone.
enum NoteSearchIndex {
    /// The plain items the first prototype indexed under this domain; the
    /// entities replace them, so they must not show up twice.
    private static let legacyDomain = "app.kore.native.notes"

    static func replaceAll(with notes: [NoteSummary]) async {
        let index = CSSearchableIndex.default()
        do {
            try await index.deleteSearchableItems(withDomainIdentifiers: [legacyDomain])
            try await index.deleteAppEntities(ofType: NoteEntity.self)
            try await index.indexAppEntities(notes.map { NoteEntity($0) })
        } catch {
            print("[kore-native] spotlight_error \(error.localizedDescription)")
        }
    }

    /// One note changed: refresh just its entry.
    static func update(_ note: NoteSummary) async {
        try? await CSSearchableIndex.default().indexAppEntities([NoteEntity(note)])
    }
}
