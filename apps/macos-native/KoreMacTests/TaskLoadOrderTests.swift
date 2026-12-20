import XCTest
@testable import Kore_Native

/// Task scans overlap, one per change (second Astra report, item 6): a scan
/// that ends after a newer one never lands, for the open list, its error and
/// the ticked list alike.
@MainActor
final class TaskLoadOrderTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("task-order-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }

    private func item(_ text: String, checked: Bool = false) -> TaskItem {
        TaskItem(notePath: "List.md", offset: 0, raw: "- [ ] " + text, text: text, noteTitle: "List", noteModified: Date(), checked: checked)
    }

    /// A scan held until `release` is signalled.
    private final class Gate: @unchecked Sendable {
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
    }

    func testAnOlderScanEndingLastIsDropped() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        let gate = Gate(), old = [item("old")], new = [item("new")]
        let a = Task { await store.loadTasks { _ in gate.started.signal(); gate.release.wait(); return old } }
        await Task.detached { gate.started.wait() }.value
        await store.loadTasks { _ in new }
        XCTAssertEqual(store.tasks?.map(\.text), ["new"])
        gate.release.signal()
        await a.value
        XCTAssertEqual(store.tasks?.map(\.text), ["new"], "the older scan didn't put its list back")
    }

    func testAnOlderFailureEndingLastShowsNoError() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        let gate = Gate(), new = [item("new")]
        let a = Task { await store.loadTasks { _ in gate.started.signal(); gate.release.wait(); throw CocoaError(.fileReadUnknown) } }
        await Task.detached { gate.started.wait() }.value
        await store.loadTasks { _ in new }
        gate.release.signal()
        await a.value
        XCTAssertFalse(store.tasksFailed)
        XCTAssertEqual(store.tasks?.map(\.text), ["new"])
    }

    func testAnOlderTickedScanEndingLastIsDropped() async throws {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        let gate = Gate(), old = [item("old", checked: true)], new = [item("new", checked: true)]
        let a = Task { await store.loadCompletedTasks { _ in gate.started.signal(); gate.release.wait(); return old } }
        await Task.detached { gate.started.wait() }.value
        await store.loadCompletedTasks { _ in new }
        gate.release.signal()
        await a.value
        XCTAssertEqual(store.completedTasks?.map(\.text), ["new"])
    }
}
