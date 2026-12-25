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
                for count in 0..<100 {
                    let source = try vault.read(note)
                    guard let task = TaskText.extract(source, path: note, title: "", modified: .distantPast, openOnly: false).first else { throw CocoaError(.fileReadUnknown) }
                    _ = try vault.toggleTask(task)
                    _ = try vault.setPinned(count.isMultiple(of: 2), path: note)
                }
            }
            try await writers.waitForAll()
        }
        let words = (0..<3).flatMap { writer in (0..<100).map { "line \(writer) \($0)" } }
        XCTAssertEqual(missing(words, in: try vault.read(note)), [])
    }

    // MARK: Another app

    /// Another app takes no turn: it writes as Kore is about to. Kore starts
    /// again from its text, with every kind of write.
    func testWhatAnotherAppWritesMeanwhileStays() throws {
        let vault = try vault("phone"), note = "Day.md", file = vault.url(for: note)
        let writes: [(name: String, write: (@escaping () -> Void) throws -> Void)] = [
            ("change", { meanwhile in try vault.change(note) { meanwhile(); return ($0 ?? "") + "mine\n" } }),
            ("edit", { meanwhile in try vault.edit(note) { meanwhile(); return $0 + "mine\n" } }),
        ]
        for (name, write) in writes {
            try "One\n".write(to: file, atomically: true, encoding: .utf8)
            var times = 0
            try write {
                times += 1
                if times == 1 { try? "New\nOne\n".write(to: file, atomically: true, encoding: .utf8) }
            }
            XCTAssertEqual(try vault.read(note), "New\nOne\nmine\n", name)
            XCTAssertEqual(times, 2, "\(name) starts again once")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: vault.root.path), [note], "nothing left beside it")
    }

    /// The same at any moment of a write: what the other app wrote is in the
    /// note afterwards, two hundred times out of two hundred.
    func testAnotherAppsTextIsNeverWrittenOver() throws {
        let vault = try vault("phone"), note = "Day.md", file = vault.url(for: note)
        let start = (0..<2000).map { "paragraph \($0)\n" }.joined()
        var lost: [Int] = []
        for round in 0..<200 {
            try start.write(to: file, atomically: true, encoding: .utf8)
            let other = DispatchGroup()
            DispatchQueue.global(qos: .userInitiated).async(group: other) {
                usleep(UInt32(round % 40) * 25)
                try? ("other \(round)\n" + start).write(to: file, atomically: true, encoding: .utf8)
            }
            _ = try vault.saveEdit(start + "mine\n", to: note, base: start)
            other.wait()
            if try !vault.read(note).hasPrefix("other \(round)\n") { lost.append(round) }
        }
        XCTAssertEqual(lost, [])
    }

    /// The same as Kore Cloud's changes land: in a note untouched here, and in one changed on both sides.
    func testAnotherAppsTextStaysAsKoreCloudsLands() async throws {
        let cloud = FuzzCloud(), note = "Day.md"
        let mine = try vault("phone"), other = try vault("mac")
        let phone = CloudSyncEngine(cloud: cloud, vault: mine, state: CloudSyncState(folder: folder.appendingPathComponent("phone/record")))
        let mac = CloudSyncEngine(cloud: cloud, vault: other, state: CloudSyncState(folder: folder.appendingPathComponent("mac/record")))
        let start = (0..<2000).map { "paragraph \($0)\n" }.joined(), file = mine.url(for: note)
        try mine.append(start, to: note)
        _ = try await phone.sync()
        _ = try await mac.sync()
        var lost: [Int] = []
        for round in 0..<100 {
            try other.change(note) { ($0 ?? "") + "mac \(round)\n" }
            await mac.localChanged([note])
            _ = try await mac.flush()
            if round.isMultiple(of: 2) { try mine.change(note) { "phone \(round)\n" + ($0 ?? "") } }
            let before = try mine.read(note)
            let writer = Task.detached {
                usleep(UInt32(round % 25) * 200)
                try "other \(round)\n\(before)".write(to: file, atomically: true, encoding: .utf8)
            }
            _ = try await phone.sync()
            try await writer.value
            if try !mine.read(note).contains("other \(round)\n") { lost.append(round) }
            for engine in [phone, mac, phone] { await engine.localChanged([note]); _ = try await engine.sync() }
        }
        XCTAssertEqual(lost, [])
    }
}
