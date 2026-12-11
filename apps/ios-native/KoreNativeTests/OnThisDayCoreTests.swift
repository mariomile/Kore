import XCTest
@testable import Kore_Native

/// "On this day" reads a note's made day as core's loadOnThisDay does.
final class OnThisDayCoreTests: XCTestCase {
    func testEveryCreatedAndDateDayIsKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "---\ncreated: 2026-12-11T10:00\ndate: 2025-12-11\n---\n# Both\n".write(to: root.appendingPathComponent("Both.md"), atomically: true, encoding: .utf8)
        try "---\ndate: \"2024-12-11\"\n---\n# Quoted\n".write(to: root.appendingPathComponent("Quoted.md"), atomically: true, encoding: .utf8)
        try "# No frontmatter\n".write(to: root.appendingPathComponent("Plain.md"), atomically: true, encoding: .utf8)
        let days = Vault(root: root).createdDays(of: ["Both.md", "Quoted.md", "Plain.md"])
        // Both days are kept, so the earliest on the asked day wins (core's min(madeDay)).
        XCTAssertEqual(days["Both.md"], ["2026-12-11", "2025-12-11"])
        XCTAssertEqual(days["Both.md"]?.filter { $0.hasSuffix("-12-11") && $0 <= "2026-12-11" }.min(), "2025-12-11")
        XCTAssertEqual(days["Quoted.md"], ["2024-12-11"])
        XCTAssertNil(days["Plain.md"])
    }
}
