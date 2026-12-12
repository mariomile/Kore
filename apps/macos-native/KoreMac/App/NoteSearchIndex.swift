import Foundation

/// The iPhone puts every note in Spotlight as an iOS 27 `NoteEntity`; the Mac
/// build leaves Spotlight for a later slice, so the shared store's calls land
/// here and do nothing.
enum NoteSearchIndex {
    static func replaceAll(with notes: [NoteSummary]) async {}
    static func update(_ note: NoteSummary) async {}
    static func remove(_ path: String) async {}
}
