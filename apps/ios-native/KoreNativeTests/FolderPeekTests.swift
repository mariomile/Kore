import XCTest
@testable import Kore_Native

/// Subfolder cards (Tauri #938): core's recentNotesByFolder peek and
/// folderCountLabel.
final class FolderPeekTests: XCTestCase {
    private func note(_ path: String, _ minutes: Double) -> NoteSummary {
        NoteSummary(path: path, title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, preview: "",
                    modified: Date(timeIntervalSince1970: minutes * 60), folder: (path as NSString).deletingLastPathComponent)
    }

    func testPeeksTheThreeNewestNotesAnywhereUnderEachSubfolder() {
        let notes = [
            note("Active/Projects/Kore/Kore.md", 5),
            note("Active/Projects/Kore/Specs/Bases.md", 9),
            note("Active/Projects/Captoo.md", 1),
            note("Active/Projects/Kore/Old.md", 2),
            note("Active/Projects/Kore/B.md", 7),
            note("Active/Projects/Kore/A.md", 7),
            note("Active/Areas/Health.md", 3),
            note("Active/Top.md", 4),
            note("Inbox/Elsewhere.md", 99),
        ]
        let cards = FolderPeek.children(of: "Active", notes: notes)
        XCTAssertEqual(cards.map(\.path), ["Active/Areas", "Active/Projects"])
        XCTAssertEqual(cards[1].newest.map(\.title), ["Bases", "A", "B"])
        XCTAssertEqual(cards[1].noteCount, 6)
        XCTAssertEqual(cards[1].folderCount, 1)
        XCTAssertEqual(cards[1].countLabel, "1 folder · 6 notes")
        XCTAssertEqual(cards[0].countLabel, "1 note")
        XCTAssertEqual(FolderPeek.children(of: "", notes: notes).map(\.path), ["Active", "Inbox"])
        XCTAssertEqual(FolderPeek.children(of: "", notes: notes)[0].countLabel, "2 folders · 8 notes")
    }

    /// Tauri #984: a folder holding only attachments (`assets/scans`) shows too.
    func testAFolderWithOnlyFilesShowsAtZeroNotes() {
        let cards = FolderPeek.children(of: "assets", notes: [note("assets/Caption.md", 1)], fileFolders: ["assets", "assets/scans", "assets/scans/2026"])
        XCTAssertEqual(cards.map(\.path), ["assets/scans"])
        XCTAssertEqual(cards[0].countLabel, "1 folder · 0 notes")
        XCTAssertTrue(cards[0].newest.isEmpty)
    }
}
