import XCTest
@testable import Kore_Native

/// Folder cards and rows from one pass (Astra report 05), exactly what
/// filtering every note for each folder gave.
final class FolderSummariesTests: XCTestCase {
    private func note(_ path: String, _ minute: Int) -> NoteSummary {
        NoteSummary(path: path, title: (path as NSString).lastPathComponent, preview: "",
                    modified: Date(timeIntervalSince1970: TimeInterval(minute * 60)), folder: (path as NSString).deletingLastPathComponent)
    }

    func testMatchesFilteringEveryNoteForEachFolder() {
        let folders = ["A", "A/B", "A/B/C", "A/.hidden", "D", "Ab"]
        var notes: [NoteSummary] = []
        for i in 0..<400 { notes.append(note("\(folders[i % folders.count])/n\(i).md", (i * 37) % 50)) }
        notes.append(note("root.md", 99))
        let summaries = FolderSummaries.of(notes)
        for folder in folders + ["A/B/C", "Nope"] {
            let inside = notes.filter { $0.folder == folder || $0.folder.hasPrefix(folder + "/") }
            let expected = FolderSummary(count: inside.count, newest: Array(inside.sorted { $0.modified > $1.modified }.prefix(3)))
            XCTAssertEqual(summaries[folder] ?? FolderSummary(), expected, folder)
        }
        XCTAssertNil(summaries[""], "notes at the root belong to no folder")
    }
}
