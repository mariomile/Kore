import XCTest
@testable import Kore_Native

/// Version history's list: the note as it is now first, then what is kept,
/// and what it says when Kore Cloud does not answer.
final class NoteHistoryTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_766_491_200)

    private func git(_ id: String, minutesAgo: Double, agent: String? = nil) -> HistoryItem {
        HistoryItem(git: NoteVersion(commit: id, date: noon.addingTimeInterval(-minutesAgo * 60), summary: "+1 line", author: "Ada", agent: agent))
    }

    func testNowComesFirstThenTheNewestKept() {
        let history = NoteHistory(now: "text", kept: [git("old", minutesAgo: 90), git("new", minutesAgo: 5)], cloudFailed: false, at: noon)
        XCTAssertEqual(history.items.map(\.id), [HistoryItem.nowID, "git:new", "git:old"])
        XCTAssertFalse(history.isEmpty)
    }

    func testNothingKeptIsEmptyOnlyWhenEveryoneAnswered() {
        XCTAssertTrue(NoteHistory(now: "text", kept: [], cloudFailed: false).isEmpty)
        XCTAssertFalse(NoteHistory(now: "text", kept: [], cloudFailed: true).isEmpty)
    }

    func testAgentsAndYoursKeepTheNoteItself() {
        let items = NoteHistory(now: "text", kept: [git("mine", minutesAgo: 5), git("agent", minutesAgo: 9, agent: "Claude")], cloudFailed: false, at: noon).items
        XCTAssertEqual(items.filter(HistoryFilter.agents.keeps).map(\.id), [HistoryItem.nowID, "git:agent"])
        XCTAssertEqual(items.filter(HistoryFilter.mine.keeps).map(\.id), [HistoryItem.nowID, "git:mine"])
    }

    func testABackupsVersionSaysSo() {
        XCTAssertEqual(git("a", minutesAgo: 1).summary, "+1 line, from the backup")
        XCTAssertEqual(git("a", minutesAgo: 1, agent: "Claude").phrase, "by Claude")
    }

    func testTheVaultALaunchStartsIn() {
        XCTAssertEqual(LastVault(arguments: [], remembered: "/Users/ada/Notes") { _ in true }, .open(URL(fileURLWithPath: "/Users/ada/Notes", isDirectory: true)))
        XCTAssertEqual(LastVault(arguments: [], remembered: "/Users/ada/Notes") { _ in false }, .lost("Notes"))
        XCTAssertEqual(LastVault(arguments: ["-KoreVaultPath", "/tmp/v"], remembered: "/Users/ada/Notes") { _ in false }, .open(URL(fileURLWithPath: "/tmp/v", isDirectory: true)))
        XCTAssertEqual(LastVault(arguments: [], remembered: nil), .none)
    }
}
