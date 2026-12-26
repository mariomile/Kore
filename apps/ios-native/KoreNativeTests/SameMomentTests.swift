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
        var lost: [Int] = [], refused: [Int] = []
        for round in 0..<200 {
            try start.write(to: file, atomically: true, encoding: .utf8)
            let other = DispatchGroup(), saved = Saved()
            DispatchQueue.global(qos: .userInitiated).async(group: other) {
                usleep(UInt32(round % 40) * 25)
                saved.is = (try? ("other \(round)\n" + start).write(to: file, atomically: true, encoding: .utf8)) != nil
            }
            _ = try vault.saveEdit(start + "mine\n", to: note, base: start)
            other.wait()
            // A save its app was told had failed is that app's to do again.
            if !saved.is { refused.append(round) } else if try !vault.read(note).hasPrefix("other \(round)\n") { lost.append(round) }
        }
        if !refused.isEmpty { print("Executed another app's save refused in rounds \(refused)") }
        XCTAssertEqual(lost, [])
        XCTAssertLessThan(refused.count, 10, "another app's save goes through")
    }

    /// A save follows the file it opened, not its name (Foundation's do): one
    /// begun before Kore's write and ended after it is in the note too, or its
    /// app is told that it failed, and nothing hidden stays beside the note.
    func testASaveThatFollowsItsFileIsNeverLost() throws {
        let vault = try vault("phone"), note = "Day.md", file = vault.url(for: note)
        let start = (0..<200).map { "paragraph \($0)\n" }.joined()
        var lost: [Int] = []
        for round in 0..<400 {
            try start.write(to: file, atomically: true, encoding: .utf8)
            let other = DispatchGroup(), saved = Saved()
            DispatchQueue.global(qos: .userInitiated).async(group: other) {
                usleep(UInt32(round % 40) * 25)
                saved.is = Self.saveFollowing(file, Data(("other \(round)\n" + start).utf8), slowly: UInt32(round % 7) * 150)
            }
            _ = try vault.saveEdit(start + "mine\n", to: note, base: start)
            other.wait()
            if saved.is, try !vault.read(note).hasPrefix("other \(round)\n") { lost.append(round) }
        }
        XCTAssertEqual(lost, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).filter { ![note, ".kore"].contains($0) }, [])
    }

    /// An app that opened the note before the trade can ask where its file is
    /// at any time after it, also once Kore looked at that file: its save is
    /// found on the desk. Once the desk has gone it lands in the note, or fails.
    func testASaveThatLandsOnACheckedDeskIsFound() throws {
        for isLate in [false, true] {
            let file = try vault("phone").url(for: "Day.md")
            try "One\n".write(to: file, atomically: true, encoding: .utf8)
            var desk = try WriteDesk(for: file)
            defer { desk.clear() }
            try "Mine\n".write(to: desk.file, atomically: true, encoding: .utf8)
            XCTAssertEqual(desk.trade(), .done)
            let checked = desk.node, place = desk.file
            if isLate { XCTAssertTrue(desk.empty(of: checked)) }
            let isSaved = (try? "Theirs\n".write(to: place, atomically: true, encoding: .utf8)) != nil
            if !isLate { XCTAssertFalse(desk.empty(of: checked)) }
            XCTAssertTrue(isSaved || isLate)
            XCTAssertEqual(try String(contentsOf: isLate ? file : desk.file, encoding: .utf8), isSaved ? "Theirs\n" : "Mine\n")
        }
    }

    /// A save not over yet when the desk goes fails, and Kore's write stands.
    func testASaveHalfwayDoesNotUndoTheWrite() throws {
        let file = try vault("phone").url(for: "Day.md")
        try "One\n".write(to: file, atomically: true, encoding: .utf8)
        var desk = try WriteDesk(for: file)
        defer { desk.clear() }
        try "Mine\n".write(to: desk.file, atomically: true, encoding: .utf8)
        XCTAssertEqual(desk.trade(), .done)
        let new = desk.file.appendingPathExtension("theirs"), checked = desk.node
        try "Theirs\n".write(to: new, atomically: true, encoding: .utf8)
        XCTAssertTrue(desk.empty(of: checked))
        XCTAssertNotEqual(rename(new.path, desk.file.path), 0)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Mine\n")
    }

    /// The old file goes from a folder no save gets into, not even as that
    /// folder goes: an app that asks its file's place meanwhile is told no.
    func testNoSaveLandsWhereTheOldFileGoes() throws {
        try XCTSkipIf(geteuid() == 0, "nothing is closed to root")
        let home = try vault("phone").root, file = home.appendingPathComponent("Day.md")
        for round in 0..<300 {
            try "One\n".write(to: file, atomically: true, encoding: .utf8)
            let closed = try XCTUnwrap(ClosedFolder(in: home)), opened = open(file.path, O_RDONLY)
            defer { close(opened) }
            XCTAssertNotNil(closed.take(file))
            let place = try XCTUnwrap(Self.place(of: opened)), new = place + ".theirs"
            let other = DispatchGroup(), started = DispatchSemaphore(value: 0), saved = Saved()
            DispatchQueue.global(qos: .userInitiated).async(group: other) {
                for count in 0..<200 {
                    if count == 5 { started.signal() }
                    if FileManager.default.createFile(atPath: new, contents: Data()) { saved.is = true }
                }
            }
            started.wait()
            closed.discard()
            closed.remove()
            other.wait()
            XCTAssertFalse(saved.is, "round \(round)")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path), [], "round \(round)")
        }
    }

    /// A save that landed on the desk goes back there, never over a newer one.
    func testAClosedFolderGivesBackNothingOverANewerSave() throws {
        let home = try vault("phone").root, file = home.appendingPathComponent("Day.md")
        for newer in [nil, "Newer\n"] {
            try "Theirs\n".write(to: file, atomically: true, encoding: .utf8)
            let closed = try XCTUnwrap(ClosedFolder(in: home))
            XCTAssertNotNil(closed.take(file))
            try newer?.write(to: file, atomically: true, encoding: .utf8)
            closed.giveBack(to: file)
            closed.remove()
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), newer ?? "Theirs\n")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path), ["Day.md"])
        }
    }

    #if canImport(Darwin)
    /// A save makes a new file: the day the note was created, its Finder tags
    /// and other marks and its permissions are the old one's.
    func testAWriteKeepsTheFilesOwnMarks() throws {
        let vault = try vault("phone"), file = vault.url(for: "Day.md"), born = Date(timeIntervalSince1970: 1_600_000_000)
        try "one\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.creationDate: born, .posixPermissions: 0o600], ofItemAtPath: file.path)
        let marks = ["com.apple.metadata:_kMDItemUserTags", "org.example.mark"]
        for mark in marks { XCTAssertEqual(setxattr(file.path, mark, mark, mark.utf8.count, 0, 0), 0) }
        _ = try vault.saveEdit("one\ntwo\n", to: "Day.md", base: "one\n")
        XCTAssertEqual(try vault.read("Day.md"), "one\ntwo\n")
        let kept = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(kept[.creationDate] as? Date, born)
        XCTAssertEqual(kept[.posixPermissions] as? Int, 0o600)
        for mark in marks {
            var bytes = [UInt8](repeating: 0, count: 200)
            let count = getxattr(file.path, mark, &bytes, bytes.count, 0, 0)
            XCTAssertEqual(String(decoding: bytes.prefix(max(0, count)), as: UTF8.self), mark)
        }
    }
    #endif

    /// Windows apps open a file with a byte order mark: such a note is saved like any other.
    func testANoteWithAByteOrderMarkIsSaved() throws {
        let vault = try vault("phone"), file = vault.url(for: "Day.md")
        try (Data([0xEF, 0xBB, 0xBF]) + Data("one\n".utf8)).write(to: file)
        let read = try vault.read("Day.md")
        _ = try vault.saveEdit(read + "two\n", to: "Day.md", base: read)
        XCTAssertTrue(try vault.read("Day.md").hasSuffix("one\ntwo\n"))
    }

    /// The names a closed Kore left go the next time it runs; a file never does.
    func testWhatAClosedKoreLeftIsSweptButNoText() throws {
        let files = FileManager.default, system = folder.appendingPathComponent("system"), home = try vault("phone").root
        func desk(_ run: String) throws -> URL {
            let made = system.appendingPathComponent("\(run)/.kore-\(UUID().uuidString).nosync")
            try files.createDirectory(at: made, withIntermediateDirectories: true)
            try files.createSymbolicLink(at: made.appendingPathComponent("name"), withDestinationURL: home)
            return made
        }
        let half = try desk("closed").appendingPathComponent("half")
        try files.createDirectory(at: half.appendingPathComponent("closed"), withIntermediateDirectories: true)
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: half.path)
        let text = try desk("crashed").appendingPathComponent("Day.md")
        try "theirs\n".write(to: text, atomically: true, encoding: .utf8)
        try files.createDirectory(at: system.appendingPathComponent("another app's"), withIntermediateDirectories: true)
        WriteDesk.sweep(system)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: system.path).count, 3, "a desk in use stays")
        WriteDesk.sweep(system, before: .distantFuture)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: system.path).sorted(), ["another app's", "crashed"])
        XCTAssertEqual(try String(contentsOf: text, encoding: .utf8), "theirs\n")
        XCTAssertTrue(files.fileExists(atPath: home.path))
    }

    /// Where the system's folder can't be used, the write goes on beside the
    /// note and leaves nothing there.
    func testAWriteGoesOnBesideTheNote() throws {
        WriteDesk.Outside.shared.avoid(try vault("phone").root)
        defer { WriteDesk.Outside.shared.forget() }
        try testASaveThatFollowsItsFileIsNeverLost()
    }

    final class Saved: @unchecked Sendable { var `is` = false }

    /// Opens the file, a moment later writes a new one beside where the open
    /// one is by then, and renames it over that place.
    private static func saveFollowing(_ file: URL, _ data: Data, slowly pause: UInt32) -> Bool {
        let opened = open(file.path, O_RDONLY)
        guard opened >= 0 else { return false }
        defer { close(opened) }
        usleep(pause)
        guard let path = place(of: opened) else { return false }
        let new = path + ".theirs"
        guard FileManager.default.createFile(atPath: new, contents: data) else { return false }
        usleep(pause)
        if rename(new, path) == 0 { return true }
        unlink(new)
        return false
    }

    /// Where an open file is by now.
    private static func place(of opened: Int32) -> String? {
        #if canImport(Darwin)
        var place = [CChar](repeating: 0, count: Int(PATH_MAX))
        return fcntl(opened, F_GETPATH, &place) == 0 ? String(cString: place) : nil
        #else
        let place = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/fd/\(opened)")
        return place.flatMap { $0.hasSuffix(" (deleted)") ? nil : $0 }
        #endif
    }

    /// Another app writes right after a sync read the note, so near that the
    /// file's date is the one the sync kept.
    func testAWriteWithTheDateOfTheOneBeforeGoesUp() async throws {
        let cloud = FuzzCloud(), mine = try vault("mac"), note = "Day.md", file = mine.url(for: note)
        let mac = CloudSyncEngine(cloud: cloud, vault: mine, state: CloudSyncState(folder: folder.appendingPathComponent("mac/record")))
        try mine.append("- [ ] Milk", to: note)
        _ = try await mac.sync()
        try FileManager.default.writeKeepingDate("- [x] Milk\n", to: file)
        _ = try await mac.sync()
        let there = await cloud.notes[note]
        XCTAssertEqual(there, "- [x] Milk\n")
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
        var lost: [Int] = [], refused: [String] = []
        for round in 0..<100 {
            try other.change(note) { ($0 ?? "") + "mac \(round)\n" }
            await mac.localChanged([note])
            _ = try await mac.flush()
            if round.isMultiple(of: 2) { try mine.change(note) { "phone \(round)\n" + ($0 ?? "") } }
            let before = try mine.read(note)
            let writer = Task.detached { () -> String? in
                usleep(UInt32(round % 25) * 200)
                do { try "other \(round)\n\(before)".write(to: file, atomically: true, encoding: .utf8) } catch { return "\(error)" }
                return nil
            }
            _ = try await phone.sync()
            // A save its app was told had failed is that app's to do again.
            if let failure = await writer.value { refused.append("\(round): \(failure)") } else if try !mine.read(note).contains("other \(round)\n") { lost.append(round) }
            for engine in [phone, mac, phone] { await engine.localChanged([note]); _ = try await engine.sync() }
        }
        if !refused.isEmpty { print("Executed another app's save refused in rounds \(refused)") }
        XCTAssertEqual(lost, [])
        XCTAssertLessThan(refused.count, 10, "another app's save goes through")
    }
}
