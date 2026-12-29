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

    func testTheArrowsWalkTheVersionsShownAndStopAtTheirEnds() {
        let history = NoteHistory(now: "text", kept: [git("mine", minutesAgo: 5), git("agent", minutesAgo: 9, agent: "Claude")], cloudFailed: false, at: noon)
        XCTAssertEqual(history.next(to: HistoryItem.nowID, by: 1, in: .all), "git:mine")
        XCTAssertEqual(history.next(to: HistoryItem.nowID, by: 1, in: .agents), "git:agent", "past the ones left out")
        XCTAssertEqual(history.next(to: "git:agent", by: 1, in: .all), "git:agent")
        XCTAssertEqual(history.next(to: HistoryItem.nowID, by: -1, in: .all), HistoryItem.nowID)
        XCTAssertEqual(history.next(to: "git:mine", by: 1, in: .agents), HistoryItem.nowID, "from one the filter leaves out")
    }

    func testAnUnansweredKoreCloudSaysWhatIsLeft() {
        XCTAssertNil(NoteHistory(now: "text", kept: [], cloudFailed: false).failure)
        XCTAssertEqual(NoteHistory(now: "text", kept: [], cloudFailed: true).failure, "Kore Cloud didn’t answer.")
        XCTAssertEqual(NoteHistory(now: "text", kept: [git("a", minutesAgo: 1)], cloudFailed: true).failure, "Kore Cloud didn’t answer. Only versions from the backup are here.")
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
