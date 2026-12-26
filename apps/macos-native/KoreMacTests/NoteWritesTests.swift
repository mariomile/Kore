import XCTest
@testable import Kore_Native

/// A rename, move or delete waits for the saves of what it takes (second
/// Astra report, item 2): the last save of each file decides, even when two
/// end in the same turn before the waiter runs again.
@MainActor
final class NoteWritesTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/tmp/kore-writes-\(UUID().uuidString)")
    private var a: URL { folder.appendingPathComponent("A.md") }
    private var b: URL { folder.appendingPathComponent("B.md") }
    private var elsewhere: URL { URL(fileURLWithPath: "/tmp/kore-writes-other-\(UUID().uuidString).md") }

    /// Starts `settled(target)`, then runs `results` in one turn, without a pause.
    private func settled(_ writes: NoteWrites, _ target: URL, after results: () -> Void) async -> Bool {
        let waiting = Task { await writes.settled(target) }
        while writes.waiting == 0 { await Task.yield() }
        results()
        return await waiting.value
    }

    func testTheLastOfTwoSavesInOneTurnDecides() async {
        for (first, last) in [(true, false), (false, true), (true, true), (false, false)] {
            let writes = NoteWrites()
            writes.began(a)
            writes.began(a)
            let ok = await settled(writes, a) {
                writes.ended(a, landed: first)
                writes.ended(a, landed: last)
            }
            XCTAssertEqual(ok, last, "first \(first), last \(last)")
        }
    }

    func testOneFailedFileInAFolderBlocksIt() async {
        let writes = NoteWrites()
        writes.began(a)
        writes.began(b)
        let ok = await settled(writes, folder) {
            writes.ended(a, landed: false)
            writes.ended(b, landed: true)
        }
        XCTAssertFalse(ok, "B landing doesn't make up for A")
    }

    func testAnotherFilesFailureDoesNotCount() async {
        let writes = NoteWrites(), other = elsewhere
        writes.began(a)
        writes.began(other)
        let ok = await settled(writes, a) {
            writes.ended(other, landed: false)
            writes.ended(a, landed: true)
        }
        XCTAssertTrue(ok)
    }

    func testNothingPendingIsSettled() async {
        let ok = await NoteWrites().settled(a)
        XCTAssertTrue(ok)
    }
}
