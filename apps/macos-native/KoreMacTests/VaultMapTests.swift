import XCTest
@testable import Kore_Native

/// The groups the whole vault makes, their names, and the places its notes keep.
final class VaultMapTests: XCTestCase {
    private func map(_ links: VaultLinks, after before: SavedArrangement? = nil) throws -> VaultMap { try MapFixture.map(links, after: before) }

    /// Notes drawn on one another.
    private func overlaps(_ map: VaultMap) -> Int {
        let (x, y) = (map.arrangement.x, map.arrangement.y)
        return map.notes.indices.reduce(0) { sum, one in
            sum + map.notes.indices.dropFirst(one + 1).count { other in
                hypot(x[one] - x[other], y[one] - y[other]) < map.radii[one] + map.radii[other]
            }
        }
    }

    // MARK: Groups

    func testLinksMakeTheGroupsAcrossFolders() throws {
        let map = try map(MapFixture.vault())
        XCTAssertEqual(Set(map.groups.map(\.name)), ["Harbor", "Orchard", "Bakery", "Museum"])
        XCTAssertEqual(map.groups.map(\.members.count), [40, 40, 40, 40])
        XCTAssertEqual(map.groups[try XCTUnwrap(map.group(at: "Work/Notes/Harbor 4.md"))].name, "Harbor")
        XCTAssertEqual(map.bonds.map(\.links), [6, 6, 6])
    }

    func testNotesWithNoLinksGoWhereTheirFolderIs() throws {
        let loose = (0..<5).map { VaultLinks.Note(path: "Work/Museum/Ticket \($0).md", title: "Ticket \($0)") }
        let map = try map(MapFixture.vault(notes: loose))
        let museum = try XCTUnwrap(map.groups.firstIndex { $0.name == "Museum" })
        for note in loose { XCTAssertEqual(map.group(at: note.path), museum) }
        XCTAssertEqual(map.unlinked.count, 5)
        XCTAssertEqual(map.groups[museum].held, 40)
        XCTAssertEqual(map.groups[museum].reason, "Their links hold them together, and most are in Museum.")
    }

    func testAFolderOfUnlinkedNotesIsAGroupWithItsName() throws {
        let clips = (0..<30).map { VaultLinks.Note(path: "Library/Clips/Clip \($0).md", title: "Clip \($0)") }
        let map = try map(MapFixture.vault(notes: clips))
        let group = map.groups[try XCTUnwrap(map.group(at: clips[0].path))]
        XCTAssertEqual(group.name, "Clips")
        XCTAssertEqual(group.members.count, 30)
        XCTAssertEqual(group.reason, "Same folder, Clips, and no links between them.")
    }

    func testDaysFollowTheNotesInsteadOfJoiningThem() throws {
        let days = (1...28).map { VaultLinks.Note(path: "daily/2026-02-\($0).md", title: "February \($0)", isDay: true) }
        // Each day links to one note of every subject.
        let links = days.indices.flatMap { day in (0..<4).map { (160 + day, $0 * 40 + day) } }
        let map = try map(MapFixture.vault(notes: days, links: links))
        XCTAssertTrue(Set(map.groups.map(\.name)).isSuperset(of: ["Harbor", "Orchard", "Bakery", "Museum"]))
        XCTAssertFalse(map.groups.contains { map.notes[$0.hub].isDay && $0.name != "Daily notes" })
    }

    func testASmallVaultIsOneGroup() throws {
        let few = VaultLinks(notes: (0..<59).map { .init(path: "A/\($0).md", title: "\($0)") }, links: [.init(0, 1)])
        XCTAssertFalse(try map(few).isGrouped)
        XCTAssertEqual(try map(VaultLinks(notes: [], links: [])).groups.count, 0)
    }

    // MARK: Places

    func testNoNoteIsOnAnother() throws {
        XCTAssertEqual(overlaps(try map(MapFixture.vault())), 0)
    }

    func testTheSameVaultIsDrawnTheSameEveryTime() throws {
        XCTAssertEqual(try map(MapFixture.vault()).arrangement, try map(MapFixture.vault()).arrangement)
    }

    // MARK: After an edit

    func testANewNoteLandsBesideItsLinkAndNothingElseMoves() throws {
        let old = MapFixture.vault(), before = try map(old)
        let new = MapFixture.vault(notes: [.init(path: "Inbox/Lighthouse.md", title: "Lighthouse")], links: [(160, 7)])
        let after = try map(new, after: SavedArrangement(before.arrangement, of: old))
        XCTAssertEqual(Array(after.arrangement.x.dropLast()), before.arrangement.x)
        XCTAssertEqual(Array(after.arrangement.y.dropLast()), before.arrangement.y)
        XCTAssertEqual(after.group(of: 160), after.group(of: 7))
        XCTAssertLessThan(hypot(after.arrangement.x[160] - after.arrangement.x[7], after.arrangement.y[160] - after.arrangement.y[7]), 60)
        XCTAssertEqual(overlaps(after), 0)
    }

    func testANoteWhoseLinksAllChangeMovesToItsNewGroup() throws {
        let old = MapFixture.vault(), before = try map(old)
        let moved = 39 // The last of the first subject: linked with its hub and one more.
        let links = old.links.filter { $0.first != moved && $0.second != moved } + (40..<46).map { VaultLinks.Link(moved, $0) }
        let after = try map(VaultLinks(notes: old.notes, links: links), after: SavedArrangement(before.arrangement, of: old))
        XCTAssertEqual(after.groups[after.group(of: moved)].name, "Orchard")
        XCTAssertEqual(after.arrangement.x.indices.filter { after.arrangement.x[$0] != before.arrangement.x[$0] }, [moved])
    }

    func testSavedPlacesComeBackFromTheirFile() throws {
        let links = MapFixture.vault(), before = try map(links)
        let file = try JSONEncoder().encode(SavedArrangement(before.arrangement, of: links))
        XCTAssertEqual(try map(links, after: JSONDecoder().decode(SavedArrangement.self, from: file)).arrangement, before.arrangement)
    }

    // MARK: From the vault

    func testTheMapReadsTheNotesAndTheirLinks() throws {
        let vault = try TestVault()
        defer { vault.remove() }
        try vault.write("Work/Plans/Deep/Harbor.md", "---\ntags: [project]\n---\n# Harbor\n\n[[Orchard]] and [[Orchard]] again, [[Lighthouse]].\n")
        try vault.write("Orchard.md", "# Orchard\n\n[[Harbor]]\n")
        try vault.write("daily/2026-02-03.md", "[[Orchard]] [[lighthouse]]\n")
        try vault.write("Diary.md", "---\nprivate: true\n---\n# Diary\n")
        let links = try XCTUnwrap(vault.vault.links(daily: false))
        XCTAssertEqual(links.notes.map(\.path), ["Diary.md", "Orchard.md", "Work/Plans/Deep/Harbor.md"])
        XCTAssertEqual(links.links, [.init(1, 2)])
        XCTAssertEqual(links.notes.map(\.folder), ["", "", "Work/Plans"])
        XCTAssertEqual(links.notes.map(\.tag), [nil, nil, "project"])
        XCTAssertEqual(links.notes.map(\.isPrivate), [true, false, false])
        let withDays = try XCTUnwrap(vault.vault.links(daily: true))
        XCTAssertEqual(withDays.notes.count(where: \.isDay), 1)
        XCTAssertEqual(withDays.links.count, 2)
        let missing = vault.vault.missingNames(limit: 5)
        XCTAssertEqual(missing.count, 1)
        XCTAssertEqual(missing.first.map(\.links), [2])
        XCTAssertEqual(missing.first.first?.name.lowercased(), "lighthouse")
    }

    func testTheMostLinkedNotesCountEachNoteOnce() throws {
        let vault = try TestVault()
        defer { vault.remove() }
        try vault.write("Harbor.md", "# Harbor\n\n[[Harbor]] itself, and [[Orchard]].\n")
        try vault.write("Orchard.md", "# Orchard\n\n[[Harbor]] and [[Harbor]] again.\n")
        try vault.write("Bakery.md", "# Bakery\n\n[[Harbor]]\n")
        try vault.write("daily/2026-02-03.md", "[[Orchard]] [[Bakery]]\n")
        let linked = vault.vault.mostLinked(5)
        XCTAssertEqual(linked.map(\.title), ["Harbor", "Orchard"])
        XCTAssertEqual(linked.map(\.links), [2, 1])
        XCTAssertEqual(vault.vault.mostLinked(1).map(\.path), ["Harbor.md"])
    }

    func testFoldersWithTheSameNameSayWhereTheyAre() throws {
        let map = try map(MapFixture.vault())
        XCTAssertEqual(["Work/Notes", "Home/Notes", "Work/Museum"].map(map.folderTitle), ["Work/Notes", "Home/Notes", "Museum"])
    }

    func testTheMapWithDaysKeepsThePlacesOfTheOneWithout() throws {
        let vault = try TestVault()
        defer { vault.remove() }
        for number in 0..<70 { try vault.write("Notes/Note \(number).md", "# Note \(number)\n\n[[Note \(number / 7)]]\n") }
        try vault.write("daily/2026-02-03.md", "Rain.\n")
        let without = try XCTUnwrap(VaultMap.read(vault.vault, daily: false)), with = try XCTUnwrap(VaultMap.read(vault.vault, daily: true, or: without))
        XCTAssertEqual(with.notes.count, 71)
        for (place, note) in without.notes.enumerated() {
            XCTAssertEqual(without.arrangement.x[place], with.arrangement.x[try XCTUnwrap(with.place(of: note.path))], accuracy: 1e-9, note.title)
        }
    }

    func testTheNextLaunchFindsEveryNoteInItsPlace() throws {
        let vault = try TestVault()
        defer { vault.remove() }
        for number in 0..<70 { try vault.write("Notes/Note \(number).md", "# Note \(number)\n\n[[Note \(number / 7)]]\n") }
        let first = try XCTUnwrap(VaultMap.read(vault.vault, daily: false))
        try vault.write("Notes/Late.md", "# Late\n\n[[Note 3]]\n")
        vault.vault.index?.refresh()
        let next = try XCTUnwrap(VaultMap.read(vault.vault, daily: false))
        XCTAssertEqual(next.notes.count, 71)
        // The note it links has one more tie, so it may move; the others stay.
        for (place, note) in first.notes.enumerated() where note.title != "Note 3" {
            let now = try XCTUnwrap(next.place(of: note.path))
            XCTAssertEqual(first.arrangement.x[place], next.arrangement.x[now], accuracy: 1e-9, note.title)
        }
        let kept = VaultIndex.companion("map", for: vault.root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        VaultIndex.forget(vault.root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
    }
}

enum MapFixture {
    /// Four subjects of 40 notes, each around its own hub, in folders that cut
    /// across two of them, with a few links between one and the next.
    static func vault(notes extra: [VaultLinks.Note] = [], links extraLinks: [(Int, Int)] = []) -> VaultLinks {
        var notes: [VaultLinks.Note] = [], links: [VaultLinks.Link] = []
        for (subject, name) in ["Harbor", "Orchard", "Bakery", "Museum"].enumerated() {
            let first = notes.count
            for number in 0..<40 {
                let folder = subject == 3 ? "Work/Museum" : number % 2 == 0 ? "Work/Notes" : "Home/Notes"
                notes.append(.init(path: "\(folder)/\(name) \(number).md", title: number == 0 ? name : "\(name) \(number)", tag: number % 5 == 0 ? "person" : nil))
                if number > 0 { links.append(.init(first, first + number)) }
                if number > 1 { links.append(.init(first + number, first + number / 2)) }
            }
            if subject > 0 { for number in 1...6 { links.append(.init(first + number, first - 40 + number)) } }
        }
        return VaultLinks(notes: notes + extra, links: links + extraLinks.map { .init($0.0, $0.1) })
    }

    static func map(_ links: VaultLinks = vault(), after before: SavedArrangement? = nil) throws -> VaultMap {
        VaultMap(links: links, arrangement: try XCTUnwrap(VaultArrangement.make(for: links, after: before)))
    }
}
