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

    func testAWalkReportsItsProgressPaced() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("first-read-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for i in 0..<300 { try "# n\(i)\n".write(to: root.appendingPathComponent("n\(i).md"), atomically: false, encoding: .utf8) }
        let heard = OSAllocatedUnfairLockBox()
        let listed = Vault(root: root).listNotes { heard.append($0) }
        XCTAssertEqual(listed.count, 300)
        let ticks = heard.values
        XCTAssertEqual(ticks.first?.done, 0, "the start goes out")
        XCTAssertEqual(ticks.last?.done, 300, "the end goes out")
        XCTAssertLessThan(ticks.count, 20, "not one tick per file")
    }

    /// Before and after on a synthetic vault (`KORE_PERF_VAULT`, e.g. 5k
    /// notes): the read alone, and the read publishing its paced progress
    /// to the main actor. Skipped without the vault.
    @MainActor
    func testFirstReadTimeWithAndWithoutProgress() async throws {
        guard let path = ProcessInfo.processInfo.environment["KORE_PERF_VAULT"] else { throw XCTSkip("set KORE_PERF_VAULT to time a first read") }
        let vault = Vault(root: URL(fileURLWithPath: path))
        func run(_ publish: Bool) async -> Double {
            VaultIndex.forget(vault.root)
            let start = ContinuousClock.now
            let count = await Task.detached { () -> Int in
                publish ? vault.listNotes { p in Task { @MainActor in _ = p.label } }.count : vault.listNotes().count
            }.value
            XCTAssertGreaterThan(count, 0)
            let d = ContinuousClock.now - start
            return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        }
        var before: [Double] = [], after: [Double] = []
        for _ in 0..<5 { before.append(await run(false)); after.append(await run(true)) }
        func median(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        print("[first-read-perf] before \(Int(median(before))) ms, after \(Int(median(after))) ms (medians of 5)")
    }
}

private final class OSAllocatedUnfairLockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [FirstReadProgress] = []
    func append(_ value: FirstReadProgress) { lock.withLock { list.append(value) } }
    var values: [FirstReadProgress] { lock.withLock { list } }
}
