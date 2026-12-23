import XCTest
@testable import Kore_Native

final class LineEndingTests: XCTestCase {
    func testOnlyAWindowsLineEndingCounts() {
        XCTAssertFalse(NoteEditor.Coordinator.hasCRLF(""))
        XCTAssertFalse(NoteEditor.Coordinator.hasCRLF("# Boat\n\nPaint it.\n"))
        XCTAssertFalse(NoteEditor.Coordinator.hasCRLF("old\rMac"))
        XCTAssertTrue(NoteEditor.Coordinator.hasCRLF("# Barca \u{1F6F6}\r\n"))
    }
}
