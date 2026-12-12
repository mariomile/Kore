import Foundation

/// The iPhone puts every note in Spotlight as an iOS 27 `NoteEntity`; the Mac
/// build leaves Spotlight for a later slice, so the shared store's calls land
/// here and do nothing.
enum NoteSearchIndex {
    static func replaceAll(with notes: [NoteSummary]) async {}
    static func update(_ note: NoteSummary) async {}
    static func remove(_ path: String) async {}
}

// TEMPORARY until the Native thread moves these into Vault/ (asked
// 2026-12-12): the shared store calls them, the iPhone defines them in UI
// files the Mac does not compile. Delete this block when that move merges.
extension Notification.Name {
    static let koreNoteChangedOnDisk = Notification.Name("koreNoteChangedOnDisk")
    static let koreFilesChangedOnDisk = Notification.Name("koreFilesChangedOnDisk")
    static let koreRetireEditor = Notification.Name("koreRetireEditor")
    static let koreAddTag = Notification.Name("koreAddTag")
}

extension Vault {
    func frontmatter(of paths: [String]) -> [String: [String: FrontmatterValue]] {
        var out: [String: [String: FrontmatterValue]] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            guard let handle = try? FileHandle(forReadingFrom: url(for: paths[i])) else { return }
            defer { try? handle.close() }
            let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
            guard head.hasPrefix("---") else { return }
            let values = Dictionary(NoteText.frontmatterValues(head).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
            lock.lock(); out[paths[i]] = values; lock.unlock()
        }
        return out
    }
}

/// TEMPORARY (same move request): the frontmatter keys Kore owns, from the
/// iPhone's UI/NoteFields.swift, which the shared type schema reads.
enum NoteField {
    static let reserved: Set<String> = ["id", "title", "aliases", "private", "pinned", "gist", "ignoredContacts", "lore", "properties", "template", "cover", "cover_y", "icon", "kore", "koreCollection", "tags", "up"]
}
