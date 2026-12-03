import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Puts every note in the iPhone's own search: pull down on the Home Screen,
/// type a few words, and a Kore note shows up next to Mail and Messages. A
/// tap opens it in Kore. Titles and previews go only into the on-device
/// Spotlight index; nothing leaves the phone.
enum SpotlightIndex {
    static let domain = "app.kore.native.notes"

    /// Replaces the app's Spotlight entries with the current list.
    static func replaceAll(with notes: [NoteSummary]) {
        let items = notes.map(item)
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in
            index.indexSearchableItems(items) { error in
                if let error { print("[kore-native] spotlight_error \(error.localizedDescription)") }
            }
        }
    }

    /// One note changed: refresh just its entry.
    static func update(_ note: NoteSummary) {
        CSSearchableIndex.default().indexSearchableItems([item(note)], completionHandler: nil)
    }

    /// The note path behind a tapped Spotlight result.
    static func path(from activity: NSUserActivity) -> String? {
        activity.userInfo?[CSSearchableItemActivityIdentifier] as? String
    }

    private static func item(_ note: NoteSummary) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = note.title
        attributes.contentDescription = note.preview
        attributes.contentModificationDate = note.modified
        if !note.folder.isEmpty { attributes.keywords = note.folder.split(separator: "/").map(String.init) }
        return CSSearchableItem(uniqueIdentifier: note.path, domainIdentifier: domain, attributeSet: attributes)
    }
}
