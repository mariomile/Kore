import XCTest
@testable import Kore_Native

/// Version history's list: the note as it is now first, then what is kept,
/// and what it says when Kore Cloud does not answer.
final class NoteHistoryTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 1_766_491_200)

    private func git(_ id: String, minutesAgo: Double, agent: String? = nil, text: String? = nil) -> HistoryItem {
        HistoryItem(git: NoteVersion(commit: id, date: noon.addingTimeInterval(-minutesAgo * 60), summary: "+1 line", author: "Ada", agent: agent), text: text ?? id)
    }

    func testNowComesFirstThenTheNewestKept() {
        let history = NoteHistory(now: "text", kept: [git("old", minutesAgo: 90), git("new", minutesAgo: 5)], cloudFailed: false, at: noon)
        XCTAssertEqual(history.items.map(\.id), [HistoryItem.nowID, "git:new", "git:old"])
        XCTAssertFalse(history.isEmpty)
    }

    private func cloud(_ id: Int, minutesAgo: Double, text: String) -> HistoryItem {
        HistoryItem(cloud: NoteVersionEntry(keptID: id, writer: .device(name: "iPhone", kind: "iphone", isSelf: false), writtenAt: NoteVersions.iso(noon.addingTimeInterval(-minutesAgo * 60)), source: text, why: nil))
    }

    func testATextKeptTwiceIsKoreCloudsVersionWithTheBackupsCommit() {
        let kept = [cloud(3, minutesAgo: 6, text: "two"), git("b", minutesAgo: 5, text: "two"), git("a", minutesAgo: 30, text: "one"), cloud(2, minutesAgo: 32, text: "one"), git("z", minutesAgo: 60, text: "two")]
        let items = NoteHistory(now: "now", kept: kept, cloudFailed: false, at: noon).items
        XCTAssertEqual(items.map(\.id), [HistoryItem.nowID, "cloud:3", "cloud:2", "git:z"])
        XCTAssertEqual(items.map(\.commit), [nil, "b", "a", "z"])
    }

    func testGitsVersionsComeWithTheirTextsAlsoFromTheNoteOldName() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ words: String...) { _ = GitBackup.git(["-c", "user.name=Ada", "-c", "user.email=ada@example.com"] + words, in: root) }
        git("init", "-q")
        let words = (1...8).map { "Line \($0) of the plan.\n" }.joined()
        try words.write(to: root.appending(path: "Città.md"), atomically: true, encoding: .utf8)
        git("add", "-A"); git("commit", "-q", "-m", "First")
        git("mv", "Città.md", "Plan.md"); git("commit", "-q", "-m", "Renamed")
        try (words + "One more.\n").write(to: root.appending(path: "Plan.md"), atomically: true, encoding: .utf8)
        git("commit", "-q", "-a", "-m", "Second")
        let versions = NoteGit.history(of: "Plan.md", in: root)
        XCTAssertEqual(versions.map(\.summary), ["Second", "Renamed", "First"])
        let texts = try XCTUnwrap(GitBackup.texts(Set(versions.compactMap(\.blob)), in: root))
        XCTAssertEqual(versions.map { $0.blob.flatMap { texts[$0] } }, [words + "One more.\n", words, words])
    }

    /// A conflict settled in a merge is a version too: Git shows no file for one unless asked.
    func testAMergeThatChangedTheNoteHasItsText() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ words: String...) { _ = GitBackup.git(["-c", "user.name=Ada", "-c", "user.email=ada@example.com"] + words, in: root) }
        func write(_ text: String) throws { try text.write(to: root.appending(path: "Plan.md"), atomically: true, encoding: .utf8) }
        git("init", "-q", "-b", "main")
        try write("One\n"); git("add", "-A"); git("commit", "-q", "-m", "First")
        git("checkout", "-q", "-b", "other"); try write("Two\n"); git("commit", "-q", "-a", "-m", "Theirs")
        git("checkout", "-q", "main"); try write("Three\n"); git("commit", "-q", "-a", "-m", "Ours")
        git("merge", "-q", "other"); try write("Two and three\n"); git("commit", "-q", "-a", "-m", "Both")
        let merge = try XCTUnwrap(NoteGit.history(of: "Plan.md", in: root).first { $0.summary == "Both" })
        XCTAssertEqual(GitBackup.texts([try XCTUnwrap(merge.blob)], in: root)?.values.first, "Two and three\n")
    }

    func testNothingKeptIsEmptyOnlyWhenEveryoneAnswered() {
        XCTAssertTrue(NoteHistory(now: "text", kept: [], cloudFailed: false).isEmpty)
        XCTAssertFalse(NoteHistory(now: "text", kept: [], cloudFailed: false, backupFailed: true).isEmpty)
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
        XCTAssertEqual(NoteHistory(now: "text", kept: [], cloudFailed: false, backupFailed: true).failure, "Some versions in the backup couldn’t be read.")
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
