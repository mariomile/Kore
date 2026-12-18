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

    func testTheWidgetReadsWhatTheAppLeft() throws {
        XCTAssertEqual(store.read().tasks, [], "nothing before the app opens")
        XCTAssertTrue(try store.publish(from: vault))
        XCTAssertEqual(store.read().tasks.map(\.text), ["Call the bank", "Water the plants"])
        XCTAssertTrue(store.read().preview.contains("Slept well."))
        XCTAssertFalse(try store.publish(from: vault), "nothing new: no redraw")
        XCTAssertEqual(store.read(now: .now + 86_400).tasks, [], "tomorrow starts empty")
    }

    func testATickWaitsForTheAppAndLandsOnce() throws {
        _ = try store.publish(from: vault)
        let before = try vault.read(vault.todayPath())
        try store.tick(try XCTUnwrap(store.read().tasks.first).id)
        XCTAssertEqual(store.read().tasks.map(\.text), ["Water the plants"], "gone from the widget at once")
        XCTAssertEqual(try vault.read(vault.todayPath()), before, "the widget never writes in the vault")
        XCTAssertEqual(store.applyTicks(to: Vault(root: root.appendingPathComponent("gone"))), [], "no vault: it waits")
        XCTAssertEqual(store.applyTicks(to: vault), [vault.todayPath()])
        XCTAssertTrue(try vault.read(vault.todayPath()).hasPrefix("- [x] Call the bank\n- [ ] Water the plants\n"))
        XCTAssertEqual(store.applyTicks(to: vault), [])
    }

    /// Lines written above it while it waited: the task is found by its words,
    /// and one ticked by hand meanwhile stays ticked.
    func testATickFindsItsTaskAfterTheNoteChanged() throws {
        _ = try store.publish(from: vault)
        for task in store.read().tasks { try store.tick(task.id) }
        let path = vault.todayPath(), now = try vault.read(path)
        _ = try vault.save("A new first line.\n\n" + now.replacingOccurrences(of: "- [ ] Water", with: "- [x] Water"), to: path, base: now)
        _ = store.applyTicks(to: vault)
        XCTAssertTrue(try vault.read(path).hasPrefix("A new first line.\n\n- [x] Call the bank\n- [x] Water the plants\n"))
    }
}
