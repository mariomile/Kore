import AppKit
import XCTest
@testable import Kore_Native

/// Tasks from the keyboard, several at once (use-task-keyboard.ts,
/// use-list-selection.ts): what a key means, how a selection grows, and
/// that changes land on the tasks picked even as their lines move.
@MainActor
final class TaskDeskTests: XCTestCase {
    private func key(_ letter: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = [], _ context: TaskKey.Context = .init()) -> TaskKey? {
        TaskKey(keyCode: code, letter: letter, flags: flags, context: context)
    }

    func testLettersAreCommandsOnTheListAndWordsInTheField() {
        let list = TaskKey.Context(selected: 2), field = TaskKey.Context(editing: true, selected: 1)
        XCTAssertEqual(key("m", list), .moveTo)
        XCTAssertNil(key("m", field), "typed")
        XCTAssertEqual(key("M", [.command, .shift], field), .moveTo)
        XCTAssertNil(key("m"), "nothing selected")
        XCTAssertEqual(key("a", .command, list), .selectAll)
        XCTAssertNil(key("a", .command, field), "selects the words")
        XCTAssertEqual(key("\u{F700}", code: 126, [.shift, .numericPad, .function], field), .move(-1, extending: true))
        XCTAssertEqual(key("t", TaskKey.Context(awaitsView: true)), .show(.today))
        XCTAssertNil(key("t"))
        XCTAssertNil(key("\u{7F}", code: 51, list), "Backspace alone never deletes words")
        XCTAssertEqual(key("\u{7F}", code: 51, .command, list), .remove)
    }

    private func key(_ letter: String, _ context: TaskKey.Context) -> TaskKey? { key(letter, code: 0, [], context) }
    private func key(_ letter: String, code: UInt16, _ context: TaskKey.Context) -> TaskKey? { key(letter, code: code, [], context) }

    func testShiftGrowsAndShrinksTheRunFromItsAnchor() {
        let order = ["a", "b", "c", "d"]
        var rows = RowSelection()
        rows.move(1, extending: false, order: order)
        XCTAssertEqual(rows.sole, "a")
        rows.select("b")
        rows.move(1, extending: true, order: order)
        rows.move(1, extending: true, order: order)
        XCTAssertEqual(rows.kept(in: order), ["b", "c", "d"])
        rows.move(-1, extending: true, order: order)
        XCTAssertEqual(rows.kept(in: order), ["b", "c"])
        _ = rows.click("a", order: order, flags: .shift)
        XCTAssertEqual(rows.kept(in: order), ["a", "b"], "the other way from the same anchor")
    }

    // MARK: On a vault

    private var root: URL!
    private var store: VaultStore?

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        store = nil
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }

    /// A desk over the tasks of one note, read from its file. The desk holds its store weakly,
    /// as a page's does: the test keeps it.
    private func desk(_ note: String) async throws -> TaskDesk {
        try note.write(to: root.appendingPathComponent("List.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadTasks()
        let desk = TaskDesk()
        desk.attach(store, nil)
        desk.show((store.tasks ?? []).sorted { $0.offset < $1.offset })
        self.store = store
        return desk
    }

    private var note: String { (try? String(contentsOf: root.appendingPathComponent("List.md"), encoding: .utf8)) ?? "" }

    func testPriorityCyclesTheWholeSelectionTwice() async throws {
        let desk = try await desk("- [ ] one\n- [ ] same\n- [ ] same\n")
        desk.selectAll()
        desk.cycleSelectionPriority()
        desk.cycleSelectionPriority()
        await desk.settled()
        XCTAssertEqual(note, "- [ ] !! one\n- [ ] !! same\n- [ ] !! same\n")
        XCTAssertEqual(desk.selection.count, 3, "still selected though every line moved")
    }

    func testTypedWordsAreKeptWhenTheSelectionMovesOn() async throws {
        let desk = try await desk("- [ ] one\n- [ ] two\n")
        desk.move(1, extending: false)
        XCTAssertEqual(desk.draft, "one")
        desk.draft = "one, at length"
        desk.move(1, extending: false)
        await desk.settled()
        XCTAssertEqual(note, "- [ ] one, at length\n- [ ] two\n")
        XCTAssertEqual(desk.editing?.text, "two", "the next row is being edited, at its new place")
        desk.draft = "gone"
        desk.cancel()
        await desk.settled()
        XCTAssertEqual(note, "- [ ] one, at length\n- [ ] two\n", "Esc writes nothing")
    }

    func testDeletingTheSelectionLeavesTheRest() async throws {
        let desk = try await desk("- [ ] same\n- [ ] keep\n- [ ] same\n")
        desk.selectAll()
        desk.move(-1, extending: true)
        desk.removeSelection()
        await desk.settled()
        XCTAssertEqual(note, "- [ ] same\n")
        XCTAssertTrue(desk.selection.isEmpty)
    }
}
