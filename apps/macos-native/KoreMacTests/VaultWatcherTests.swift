import XCTest
@testable import Kore_Native

/// The watch on the vault's folder, once nobody holds it any more.
@MainActor
final class VaultWatcherTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-watcher-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    /// macOS went on calling watchers that were gone, and the app closed at
    /// the next change in the folder. Many of them, so one is sure to be hit.
    func testAWatcherLetGoHearsNothingMore() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        for _ in 0..<50 {
            let watcher = VaultWatcher(store: store)
            watcher.start()
        }
        var taken = 0
        store.onTakenAway = { _ in taken += 1 }
        for name in 0..<20 { try Data("x".utf8).write(to: root.appendingPathComponent("\(name).txt")) }
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(taken, 0)
    }

    /// Every note written redrew the lists and read the open note's backlinks
    /// again: an agent at work stopped the app about twice a second.
    func testNotesWrittenInARowChangeTheListAFewTimes() async throws {
        let root = try XCTUnwrap(self.root)
        defer { VaultIndex.forget(root) }
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        var sent: Set<String> = []
        store.onLocalChange = { sent.formUnion($0 ?? []) }
        let heard = Heard()
        let listening = NotificationCenter.default.addObserver(forName: .koreNoteChangedOnDisk, object: nil, queue: .main) { note in
            guard note.userInfo?[RoutineEvents.arrivedKey] as? Bool == true, let path = note.object as? String else { return }
            MainActor.assumeIsolated { _ = heard.paths.insert(path) }
        }
        defer { NotificationCenter.default.removeObserver(listening) }
        let watcher = VaultWatcher(store: store)
        watcher.start()
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(500))

        let revision = store.revision
        // Another process: macOS marks what this one writes, and the watcher skips it.
        let writer = Process()
        writer.executableURL = URL(fileURLWithPath: "/bin/sh")
        writer.arguments = ["-c", #"i=0; while [ $i -lt 40 ]; do i=$((i+1)); printf '# Note %s\n' $i > "$1/Note $i.md"; sleep 0.02; done"#, "sh", root.path]
        try writer.run()
        let written = Set((1...40).map { "Note \($0).md" }), end = Date().addingTimeInterval(15)
        while !heard.paths.isSuperset(of: written), Date() < end { try await Task.sleep(for: .milliseconds(50)) }

        XCTAssertEqual(Set(store.notes.map(\.path)), written)
        XCTAssertEqual(heard.paths, written, "automations hear each of them")
        XCTAssertEqual(sent, written, "Kore Cloud takes each of them up")
        XCTAssertLessThanOrEqual(store.revision - revision, 5)
    }

    /// A pull that writes many notes at once also reaches the page that shows
    /// one of them.
    func testAnOpenNoteShowsWhatABigBatchWrote() async throws {
        let root = try XCTUnwrap(self.root)
        defer { VaultIndex.forget(root) }
        try "# Before\n".write(to: root.appendingPathComponent("Open.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        let editors = NoteEditors([EditorSession(path: "Open.md", vault: store.vault)])
        defer { editors.close() }
        let watcher = VaultWatcher(store: store)
        watcher.start()
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(editors.views[0].string, "# Before\n")

        let writer = Process()
        writer.executableURL = URL(fileURLWithPath: "/bin/sh")
        writer.arguments = ["-c", #"printf '# After\n' > "$1/Open.md"; i=0; while [ $i -lt 200 ]; do i=$((i+1)); printf '# Note %s\n' $i > "$1/Note $i.md"; done"#, "sh", root.path]
        try writer.run()
        let end = Date().addingTimeInterval(15)
        while editors.views[0].string != "# After\n", Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(editors.views[0].string, "# After\n")
    }

    @MainActor private final class Heard { var paths: Set<String> = [] }
}
