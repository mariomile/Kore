import XCTest
@testable import Kore_Native

/// What the Today widget reads and ticks without reaching the vault.
final class TodayDigestTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
    private var vault: Vault { Vault(root: root.appendingPathComponent("vault", isDirectory: true)) }
    private var store: TodayDigestStore { TodayDigestStore(folder: root.appendingPathComponent("group", isDirectory: true)) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
        _ = try vault.save("- [ ] Call the bank\n- [ ] Water the plants\n- [x] Done already\n\nSlept well.\n", to: vault.todayPath(), base: "")
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private var shown: [String] { store.read()?.tasks.map(\.text) ?? [] }

    func testTheWidgetReadsWhatTheAppLeft() throws {
        XCTAssertNil(store.read(), "nothing before the app opens")
        XCTAssertTrue(try store.publish(from: vault))
        XCTAssertEqual(shown, ["Call the bank", "Water the plants"])
        XCTAssertEqual(store.read()?.preview.contains("Slept well."), true)
        XCTAssertFalse(try store.publish(from: vault), "nothing new: no redraw")
        XCTAssertNil(store.read(now: .now + 86_400), "tomorrow starts empty")
        XCTAssertTrue(try store.publish(from: Vault(root: root.appendingPathComponent("gone"))))
        XCTAssertNil(store.read(), "a vault that cannot be read shows nothing, not the last one")
    }

    func testATickWaitsForTheAppAndLandsOnce() throws {
        _ = try store.publish(from: vault)
        let path = vault.todayPath(), before = try vault.read(path)
        try store.tick(try XCTUnwrap(store.read()?.tasks.first).id)
        XCTAssertEqual(shown, ["Water the plants"], "gone from the widget at once")
        XCTAssertEqual(try vault.read(path), before, "the widget never writes in the vault")
        XCTAssertEqual(store.applyTicks(to: vault), [path])
        XCTAssertTrue(try vault.read(path).hasPrefix("- [x] Call the bank\n- [ ] Water the plants\n"))
        XCTAssertEqual(store.applyTicks(to: vault), [])
    }

    /// The same note with the same task in two vaults: only the one ticked.
    func testATickWaitsForItsOwnVault() throws {
        let other = Vault(root: root.appendingPathComponent("other", isDirectory: true)), path = vault.todayPath()
        try FileManager.default.createDirectory(at: other.root, withIntermediateDirectories: true)
        _ = try other.save(try vault.read(path), to: path, base: "")
        _ = try store.publish(from: vault)
        try store.tick(try XCTUnwrap(store.read()?.tasks.first).id)
        XCTAssertEqual(store.applyTicks(to: other), [])
        _ = try store.publish(from: other)
        XCTAssertEqual(shown, ["Call the bank", "Water the plants"])
        XCTAssertEqual(store.applyTicks(to: vault), [path], "it waited for its vault")
    }

    /// Lines written above it while it waited: the task is found by its words,
    /// and one ticked by hand meanwhile stays ticked.
    func testATickFindsItsTaskAfterTheNoteChanged() throws {
        _ = try store.publish(from: vault)
        for task in try XCTUnwrap(store.read()).tasks { try store.tick(task.id) }
        let path = vault.todayPath(), now = try vault.read(path)
        _ = try vault.save("A new first line.\n\n" + now.replacingOccurrences(of: "- [ ] Water", with: "- [x] Water"), to: path, base: now)
        _ = store.applyTicks(to: vault)
        XCTAssertTrue(try vault.read(path).hasPrefix("A new first line.\n\n- [x] Call the bank\n- [x] Water the plants\n"))
    }
}
