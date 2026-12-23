import XCTest
@testable import Kore_Native

/// Notes opened, written, saved and closed leave no file open behind them:
/// a process that runs out of them can save no more. Nothing is cut or pasted
/// here: the simulator's pasteboard keeps a file open for each text it is
/// given, with or without a note.
@MainActor
final class OpenFilesTests: XCTestCase {
    private static let rounds = 30

    /// What each open descriptor stands for: a path, or its kind when it has none.
    private func open() -> [Int32: String] {
        var found: [Int32: String] = [:]
        for file in 0..<getdtablesize() {
            var info = stat()
            guard fstat(file, &info) == 0 else {
                if errno != EBADF { found[file] = "no file (\(errno))" }
                continue
            }
            var name = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let isNamed = name.withUnsafeMutableBytes { fcntl(file, F_GETPATH, $0.baseAddress!) } != -1
            found[file] = isNamed ? String(cString: name) : "kind \(String(info.st_mode & S_IFMT, radix: 8))"
        }
        return found
    }

    /// Runs `round` until what it opens once is open, then thirty times more.
    private func expectNothingLeftOpen(_ step: String, line: UInt = #line, _ round: () -> Void) {
        for _ in 0..<3 { autoreleasepool(invoking: round) }
        EditorHarness.spin(1)
        let before = open()
        for _ in 0..<Self.rounds { autoreleasepool(invoking: round) }
        EditorHarness.spin(1)
        let after = open(), left = after.filter { before[$0.key] != $0.value }
        print("open files, \(step): \(before.count) before, \(after.count) after \(Self.rounds) rounds")
        for (name, files) in Dictionary(grouping: left.values, by: { $0 }).sorted(by: { $0.value.count > $1.value.count }).prefix(40) {
            print("open files, \(step): \(files.count) x \(name)")
        }
        XCTAssertLessThan(after.count - before.count, Self.rounds / 3, "\(step) leaves files open", line: line)
    }

    func testANoteOpenedAndClosed() {
        expectNothingLeftOpen("open and close") { EditorHarness("# Berth\n\n- one|").tearDown() }
    }

    func testANoteWrittenSavedAndReadAgain() {
        expectNothingLeftOpen("write and save") {
            let harness = EditorHarness("# Berth\n\n- one|")
            harness.type(" two")
            harness.save()
            harness.reopen()
            harness.tearDown()
        }
    }
}
