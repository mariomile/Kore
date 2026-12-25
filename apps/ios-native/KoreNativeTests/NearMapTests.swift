import XCTest
@testable import Kore_Native

/// The map around one note: who gets a name, and that names never touch.
final class NearMapTests: XCTestCase {
    private func note(_ name: String) -> LinkedNote {
        LinkedNote(note: NoteSummary(path: name + ".md", title: name, preview: "", modified: .now, folder: ""),
                   type: nil, isDaily: false, isPrivate: false, isReplaced: false)
    }

    private func group(_ relation: String?, _ count: Int) -> RelationGroup {
        RelationGroup(kind: relation.map { .relation(key: $0, side: .out) } ?? .link, title: relation ?? "Other links",
                      members: (0..<count).map { .init(end: .note(note("\(relation ?? "link") note number \($0)")), written: relation.map { .init(relation: $0, side: .out) }) })
    }

    private func overlaps(_ map: NearMap, _ style: NearMap.Style) -> [String] {
        let frames = map.dots.filter { $0.kind != .further }.map { dot -> (String, CGRect) in
            let width = dot.kind == .center ? style.centerWidth : min(style.nameWidth, Double(dot.title.count) * 6.3)
            return (dot.id, CGRect(x: dot.at.x - width / 2, y: dot.at.y - 6, width: width, height: 28))
        }
        return frames.indices.flatMap { first in
            frames.indices.dropFirst(first + 1).filter { frames[first].1.intersects(frames[$0].1) }.map { "\(frames[first].0) x \(frames[$0].0)" }
        }
    }

    func testNoRelationTakesTheRoomOfAnother() {
        let shown = NearMap.shown([group("project", 30), group("owner", 1), group("client", 4), group(nil, 20)], .page)
        XCTAssertEqual(shown.map(\.members.count), [10, 1, 4, 3])
        XCTAssertEqual(NearMap.shown([group(nil, 40)], .phone).map(\.members.count), [6])
        let many = (0..<12).map { group("relation \($0)", 2) } + [group(nil, 5)]
        XCTAssertEqual(NearMap.shown(many, .phone).map(\.members.count), [1, 1, 1, 1, 1, 1, 2], "a phone names eight notes at most")
    }

    func testNamesNeverTouchAndStayInside() {
        let groups = [group("project", 30), group("owner", 1), group("client", 4), group(nil, 20)]
        for (style, size) in [(NearMap.Style.page, CGSize(width: 620, height: 600)), (.beside, CGSize(width: 480, height: 300)), (.phone, CGSize(width: 402, height: 276))] {
            let map = NearMap(center: note("Atlas"), groups: groups, style: style, size: size)
            XCTAssertEqual(overlaps(map, style), [])
            XCTAssertTrue(map.dots.allSatisfy { CGRect(origin: .zero, size: size).contains($0.at) })
            XCTAssertEqual(map.names.isEmpty, !style.writesRelations)
        }
    }

    func testTellsWhatIsLeftOut() {
        let map = NearMap(center: note("Atlas"), groups: [group(nil, 40)], style: .page, size: CGSize(width: 700, height: 600))
        XCTAssertEqual(map.dot(NearMap.moreID)?.kind, .more(25))
        XCTAssertNil(NearMap(center: note("Atlas"), groups: [group(nil, 3)], style: .page, size: CGSize(width: 700, height: 600)).dot(NearMap.moreID))
    }

    func testASuggestionHasNoLine() {
        let like = RelationSuggestion(note: note("Orion"), reason: .similar, relation: nil)
        let map = NearMap(center: note("Atlas"), groups: [], suggestions: [like], style: .page, size: CGSize(width: 700, height: 600))
        XCTAssertEqual(map.dot("Orion.md")?.isHollow, true)
        XCTAssertEqual(map.lines, [])
    }

    func testTwoStepsShowFourFromEachNoteOnce() {
        let far = (0..<6).map { note("far \($0)") }
        let first = group(nil, 2).members.map(\.id)
        let map = NearMap(center: note("Atlas"), groups: [group(nil, 2)], further: [first[0]: far + [note("Atlas")], first[1]: far],
                          style: .page, size: CGSize(width: 700, height: 600))
        XCTAssertEqual(map.further, 6)
        XCTAssertEqual(map.furtherLeftOut, 0)
        XCTAssertEqual(map.dots.filter { $0.kind == .further }.count, 6)
    }

    func testReadsTheSecondStepFromTheVault() throws {
        let vault = try TestVault()
        defer { vault.remove() }
        try vault.write("A.md", "[[B]]\n")
        try vault.write("B.md", "[[C]]\n")
        try vault.write("C.md", "")
        XCTAssertEqual(vault.vault.linkedNotes(with: ["B.md"])["B.md"].map { Set($0.map(\.id)) }, ["A.md", "C.md"])
    }
}
