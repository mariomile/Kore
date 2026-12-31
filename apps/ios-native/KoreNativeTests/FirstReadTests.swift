import XCTest
@testable import Kore_Native

/// Tauri #975: the first read of a big vault says how far it is, paced.
final class FirstReadTests: XCTestCase {
    private func at(_ total: Int, _ done: Int) -> FirstReadProgress {
        FirstReadProgress(done: done, total: total, worked: done, fromEmpty: true)
    }

    func testLabelHasThousandsSeparators() {
        XCTAssertEqual(at(5_000, 1_234).label, "Preparing notes… \(1_234.formatted()) of \(5_000.formatted())")
        XCTAssertNotEqual(1_234.formatted(), "1234", "with a thousands separator")
    }

    func testShownOnlyForABigReadThatReallyRead() {
        XCTAssertFalse(at(99, 99).shown, "a small vault never shows it")
        XCTAssertFalse(at(5_000, 99).shown, "not before 100 files were read")
        XCTAssertTrue(at(5_000, 100).shown)
        XCTAssertFalse(FirstReadProgress(done: 500, total: 5_000, worked: 500, fromEmpty: false).shown, "a refresh with a list to answer from stays quiet")
    }

    func testTicksArePacedButStartEndAndTotalGoAtOnce() {
        var pacer = ProgressPacer()
        let t0 = ContinuousClock.now
        XCTAssertTrue(pacer.admit(at(5_000, 0), now: t0), "the start")
        XCTAssertFalse(pacer.admit(at(5_000, 10), now: t0 + .milliseconds(100)), "a tick inside 250 ms")
        XCTAssertFalse(pacer.admit(at(5_000, 20), now: t0 + .milliseconds(249)))
        XCTAssertTrue(pacer.admit(at(5_000, 30), now: t0 + .milliseconds(250)), "a tick after 250 ms")
        XCTAssertTrue(pacer.admit(at(6_000, 31), now: t0 + .milliseconds(260)), "a changed total")
        XCTAssertTrue(pacer.admit(at(6_000, 6_000), now: t0 + .milliseconds(270)), "the end")
        XCTAssertFalse(pacer.admit(at(6_000, 6_000), now: t0 + .milliseconds(900)), "nothing new")
    }

    /// A vault never read before.
    private func newVault(of count: Int) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("first-read-\(UUID().uuidString)")
        addTeardownBlock {
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for i in 0..<count { try "# n\(i)\n".write(to: root.appendingPathComponent("n\(i).md"), atomically: false, encoding: .utf8) }
        return root
    }

    func testAWalkReportsItsProgressPaced() throws {
        let root = try newVault(of: 300)
        let heard = OSAllocatedUnfairLockBox()
        let listed = Vault(root: root).listNotes { heard.append($0) }
        XCTAssertEqual(listed.count, 300)
        let ticks = heard.values
        XCTAssertEqual(ticks.first?.done, 0, "the start goes out")
        XCTAssertEqual(ticks.last?.done, 300, "the end goes out")
        XCTAssertLessThan(ticks.count, 20, "not one tick per file")
    }

    /// A search opened by a link is there before the list: it does not read
    /// the whole vault itself, with nothing on screen meanwhile.
    func testASearchBeforeTheFirstReadAnswersAtOnce() async throws {
        let vault = Vault(root: try newVault(of: 300))
        let index = try XCTUnwrap(vault.index)
        XCTAssertEqual(vault.search(.parse("n7"), waits: false), [])
        XCTAssertTrue(index.isBehind, "the read is still to come")
        let isSettled = await index.settled()
        XCTAssertTrue(isSettled)
        XCTAssertEqual(vault.search(.parse("n7"), waits: false)?.first?.title, "n7")
    }

    /// The page waiting for its full answer can start the read before the
    /// list asks for it: the list says how far that one is.
    func testTheListHearsOfAFirstReadSomeoneElseStarted() async throws {
        let vault = Vault(root: try newVault(of: 4_000))
        let index = try XCTUnwrap(vault.index)
        async let isSettled = index.settled()
        while !index.isReadingNotes { await Task.yield() }
        let heard = OSAllocatedUnfairLockBox()
        XCTAssertEqual(vault.listNotes { heard.append($0) }.count, 4_000)
        XCTAssertTrue(heard.values.contains(where: \.shown))
        let settled = await isSettled
        XCTAssertTrue(settled)
    }
}

private final class OSAllocatedUnfairLockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [FirstReadProgress] = []
    func append(_ value: FirstReadProgress) { lock.withLock { list.append(value) } }
    var values: [FirstReadProgress] { lock.withLock { list } }
}
