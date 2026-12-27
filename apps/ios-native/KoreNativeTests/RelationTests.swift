import XCTest
@testable import Kore_Native

/// The relations of a note: how they are grouped around it, and what naming
/// or removing one writes in its properties.
final class RelationTests: XCTestCase {
    private var vault: TestVault!
    override func setUpWithError() throws { vault = try TestVault() }
    override func tearDown() { vault.remove() }

    private func groups(_ path: String) -> [String] {
        (vault.vault.surroundings(of: path)?.groups ?? []).map { "\($0.title): " + $0.members.map(\.title).sorted().joined(separator: ", ") }
    }

    func testGroupsNamedRelationsBeforeOtherLinks() throws {
        try vault.write("Atlas.md", """
            ---
            up: "[[Home]]"
            owner: "[[Ada]]"
            related: ["[[Orion]]"]
            sponsor: "[[Not Yet]]"
            ---
            With [[Ada]], [[Colors]], [[Sketch]] and [[2026-03-01]].
            """)
        for name in ["Home", "Ada", "Orion", "Colors"] { try vault.write("\(name).md", "# \(name)\n") }
        try vault.write("Lyra.md", "---\nRelated: \"[[Atlas]]\"\n---\n")
        try vault.write("Call.md", "---\nproject: \"[[Atlas]]\"\n---\n")
        try vault.write("Plan.md", "---\nproject: \"[[Atlas]]\"\n---\n")
        try vault.write("New Atlas.md", "---\nsupersedes: \"[[Atlas]]\"\n---\n")
        try vault.write("daily/2026-01-02.md", "[[Atlas]]\n")
        let found = groups("Atlas.md")
        XCTAssertEqual(found.map { $0.split(separator: ":")[0] }, ["Owner", "Related", "Sponsor", "In this project", "Replaced by", "Other links", "Daily notes"])
        XCTAssertEqual(Array(found.prefix(6)), ["Owner: Ada", "Related: Lyra, Orion", "Sponsor: Not Yet", "In this project: Call, Plan", "Replaced by: New Atlas", "Other links: Colors, Sketch"])
        XCTAssertEqual(groups("Ada.md"), ["Owner of: Atlas"])
    }

    func testCountsOneRelationWhateverItsSpelling() throws {
        try vault.write("A.md", "---\nMain Contact: \"[[B]]\"\nup: \"[[C]]\"\n---\n")
        try vault.write("B.md", "---\nmain-contact: \"[[A]]\"\n---\n")
        try vault.write("C.md", "---\nmain-contact: \"[[A]]\"\n---\n")
        let counts = vault.vault.relationCounts()
        XCTAssertEqual(counts.map(\.name), ["main-contact"])
        XCTAssertEqual(counts.map(\.count), [3])
    }

    private func add(_ link: String, _ relation: String, single: Bool = false, to text: String) throws -> String? {
        try RelationEdit.adding(link, under: relation, single: single, in: text) { "[[\($0)]]" == link }
    }

    func testAddsToWhatThePropertyHolds() throws {
        XCTAssertEqual(try add("[[Ada]]", "Main contact", to: "Hello\n"), "---\nmain-contact: \"[[Ada]]\"\n---\nHello\n")
        XCTAssertEqual(try add("[[Bea]]", "owner", to: "---\nOwner: \"[[Ada]]\"\nx: 1\n---\n"), "---\nOwner:\n  - \"[[Ada]]\"\n  - \"[[Bea]]\"\nx: 1\n---\n")
        XCTAssertEqual(try add("[[Bea]]", "owner", to: "---\nowner: Ada Lane\n---\n"), "---\nowner:\n  - Ada Lane\n  - \"[[Bea]]\"\n---\n")
        XCTAssertEqual(try add("[[C]]", "team", to: "---\nteam: [\"[[A]]\", \"[[B|Bee]]\"]\n---\n"), "---\nteam:\n  - \"[[A]]\"\n  - \"[[B|Bee]]\"\n  - \"[[C]]\"\n---\n")
        XCTAssertEqual(try add("[[C]]", "team", to: "---\nteam: [[A]], [[B]]\n---\n"), "---\nteam:\n  - \"[[A]]\"\n  - \"[[B]]\"\n  - \"[[C]]\"\n---\n")
        XCTAssertNil(try add("[[A]]", "team", to: "---\nteam: \"[[A]]\"\n---\n"))
    }

    func testAPropertyForOneNoteIsReplaced() throws {
        XCTAssertEqual(try add("[[Bea]]", "owner", single: true, to: "---\nowner: \"[[Ada]]\"\n---\n"), "---\nowner: \"[[Bea]]\"\n---\n")
    }

    func testRefusesWhatWouldLoseWords() {
        for text in ["---\nowner: met [[Ada]] in May\n---\n", "---\nowner:\n  name: \"[[Ada]]\"\n---\n", "---\nowner:\n  # first\n  - \"[[Ada]]\"\n---\n"] {
            XCTAssertThrowsError(try add("[[Bea]]", "owner", to: text), text) { XCTAssertEqual($0 as? RelationEdit.Refusal, .notLinks("owner")) }
        }
        XCTAssertEqual(RelationEdit.refusal(of: "Tags"), .reserved("Tags"))
        XCTAssertEqual(RelationEdit.refusal(of: "a: b"), .badName)
        XCTAssertNil(RelationEdit.refusal(of: "Città di origine"))
    }

    func testRemovesOneLinkAndThePropertyWithTheLast() throws {
        let team = "---\nteam:\n  - \"[[A]]\"\n  - \"[[B|Bee]]\"\n---\nText\n"
        let left = try RelationEdit.removing(from: "Team", in: team) { $0 == "A" }
        XCTAssertEqual(left, "---\nteam: \"[[B|Bee]]\"\n---\nText\n")
        XCTAssertEqual(try RelationEdit.removing(from: "team", in: left) { $0 == "B" }, "Text\n")
        XCTAssertThrowsError(try RelationEdit.removing(from: "team", in: "Text\n") { _ in true }) { XCTAssertEqual($0 as? RelationEdit.Refusal, .gone) }
    }
}
