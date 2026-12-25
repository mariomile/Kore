import XCTest
@testable import Kore_Native

/// Several parts of the app write notes, and they don't wait for each other:
/// the editor saves while sync brings a change, a task is ticked while a
/// capture adds a line. Each reads the note, decides and writes; whoever
/// comes second must start from what the first one wrote.
final class SameMomentTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("moment-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func vault(_ name: String) throws -> Vault {
        let vault = Vault(root: folder.appendingPathComponent("\(name)/vault", isDirectory: true))
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
        return vault
    }

    private func missing(_ words: [String], in text: String) -> [String] {
        let lines = Set(text.split(separator: "\n").map(String.init))
        return words.filter { !lines.contains($0) }
    }

    func testTypingWhileSyncBringsLinesLosesNeither() async throws {
        let cloud = FuzzCloud(), note = "Day.md"
        let mine = try vault("phone"), other = try vault("mac")
        let phone = CloudSyncEngine(cloud: cloud, vault: mine, state: CloudSyncState(folder: folder.appendingPathComponent("phone/record")))
        let mac = CloudSyncEngine(cloud: cloud, vault: other, state: CloudSyncState(folder: folder.appendingPathComponent("mac/record")))
        // Long enough for a merge to take a moment.
        let start = (0..<400).map { "paragraph \($0)\n" }.joined()
        try mine.append(start, to: note)
        _ = try await phone.sync()
        _ = try await mac.sync()

        let typing = Task.detached {
            let chain = NoteSaveChain()
            var text = try mine.read(note)
            for count in 0..<400 {
                let typed = text + "typed \(count)\n"
                switch try chain.save(typed, to: note, base: text, in: mine) {
                case .saved: text = typed
                case .merged(let merged): text = merged
                case .clash: text = typed
                }
            }
        }
        for count in 0..<60 {
            try other.change(note) { "mac \(count)\n" + ($0 ?? "") }
            await mac.localChanged([note])
            _ = try await mac.flush()
            await phone.localChanged([note])
            _ = try await phone.sync()
            _ = try await mac.sync()
        }
        try await typing.value
        for _ in 0..<3 {
            await phone.localChanged([note])
            _ = try await phone.sync()
            _ = try await mac.sync()
        }

        let words = (0..<400).map { "typed \($0)" } + (0..<60).map { "mac \($0)" }
        XCTAssertEqual(missing(words, in: try mine.read(note)), [], "on this device")
        XCTAssertEqual(missing(words, in: try other.read(note)), [], "on the other one")
    }

    func testLinesAddedWhileATaskIsTickedAndTheNotePinnedAllStay() async throws {
        let vault = try vault("phone"), note = "Day.md"
        try vault.append("- [ ] call\n" + String(repeating: "paragraph\n", count: 400), to: note)
        try await withThrowingTaskGroup(of: Void.self) { writers in
            for writer in 0..<3 {
                writers.addTask { for count in 0..<100 { try vault.append("line \(writer) \(count)", to: note) } }
            }
            writers.addTask {
                // An odd number of ticks: the box ends the other way round.
                for count in 0..<101 {
                    let source = try vault.read(note)
                    guard let task = TaskText.extract(source, path: note, title: "", modified: .distantPast, openOnly: false).first else { throw CocoaError(.fileReadUnknown) }
                    _ = try vault.toggleTask(task)
                    _ = try vault.setPinned(count.isMultiple(of: 2), path: note)
                }
            }
            try await writers.waitForAll()
        }
        let words = (0..<3).flatMap { writer in (0..<100).map { "line \(writer) \($0)" } }
        XCTAssertEqual(missing(words + ["pinned: true"], in: try vault.read(note)), [])
        XCTAssertTrue(try vault.read(note).contains("- [x] call"), "the ticks were written too")
    }
}
