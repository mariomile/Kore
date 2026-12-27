import XCTest
@testable import Kore_Native

/// "On this day" reads a note's made day as core's loadOnThisDay does.
final class OnThisDayCoreTests: XCTestCase {
    func testEveryCreatedAndDateDayIsKept() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "---\ncreated: 2026-12-11T10:00\ndate: 2025-12-11\n---\n# Both\n".write(to: root.appendingPathComponent("Both.md"), atomically: true, encoding: .utf8)
        try "---\ndate: \"2024-12-11\"\n---\n# Quoted\n".write(to: root.appendingPathComponent("Quoted.md"), atomically: true, encoding: .utf8)
        try "# No frontmatter\n".write(to: root.appendingPathComponent("Plain.md"), atomically: true, encoding: .utf8)
        let days = Vault(root: root).createdDays(of: ["Both.md", "Quoted.md", "Plain.md"])
        XCTAssertEqual(days["Both.md"], ["2026-12-11", "2025-12-11"])
        XCTAssertEqual(days["Quoted.md"], ["2024-12-11"])
        XCTAssertNil(days["Plain.md"])

        // Both days are kept, so the earliest on the asked day wins (core's min(madeDay)).
        let store = await VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        let asked = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12)))
        let section = await store.onThisDay(asked)
        XCTAssertEqual(section.years.map { "\($0.year) \($0.made.map(\.path))" }, [#"2025 ["Both.md"]"#, #"2024 ["Quoted.md"]"#])
        XCTAssertEqual(section.made.map(\.path), [], "Both is shown once, on its first day")
    }

    func testADayOfShortLinesReadsAsOneParagraph() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "---\ntags: [a]\n---\n# Plan\n- one\n- [ ] two\n\n> three\nfour [[Note|five]]\n".write(to: root.appendingPathComponent("Day.md"), atomically: true, encoding: .utf8)
        let vault = Vault(root: root)
        let note = try XCTUnwrap(vault.summary(of: "Day.md"))
        XCTAssertEqual(VaultStore.excerpt(of: note, in: vault), "Plan one two three four five")
    }

    @MainActor func testWhatWasMadeSaysWhen() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "# Idea\n".write(to: root.appendingPathComponent("Idea.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: "on-this-day")
        let note = try XCTUnwrap(store.vault.summary(of: "Idea.md"))
        let day = try XCTUnwrap(CivilDay(stored: "2026-12-11")?.start())
        let found = OnThisDay(made: [note], years: [.init(year: 2025, daily: nil, made: [note]), .init(year: 2023, daily: nil, made: [note])])
        XCTAssertEqual(found.items(on: day, in: store).map(\.detail), ["Created 1 year ago", "Created 3 years ago", "Created this day"])
    }
}
