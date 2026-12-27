import XCTest
@testable import Kore_Native

/// What the vault's map shows from where it is looked at, and what a click there opens.
final class MapSceneTests: XCTestCase {
    private var map: VaultMap!
    private let size = CGSize(width: 1100, height: 700), room = CGSize(width: 1100, height: 648)

    override func setUpWithError() throws { map = try MapFixture.map() }

    private func scene(_ scope: MapScope = .whole, spot: MapSpot? = nil, lit: Set<Int>? = nil, closer: Double = 1) -> MapScene {
        let whole = MapCamera(fitting: map.geometry.box(of: []), in: room), camera = MapCamera(fitting: map.geometry.box(of: scope.groups), in: room)
        let crossing: VaultMap.Crossing? = if case .pair(let first, let second) = scope { map.crossing(first, second) } else { nil }
        let state = MapScene.State(scope: scope, crossing: crossing, spot: spot, lit: lit, size: size, room: room, fitted: whole.scale, scopeFitted: camera.scale)
        return MapScene(map, camera: camera.zoomed(by: closer, about: CGPoint(x: 550, y: 324), fitted: whole.scale), state: state) { text, _ in Double(text.count) * 7 }
    }

    private func group(_ name: String) throws -> Int { try XCTUnwrap(map.groups.firstIndex { $0.name == name }) }

    // MARK: Whole map

    func testEveryGroupIsNamedWithItsCountAndNoNameIsOnAnother() {
        let scene = scene()
        XCTAssertEqual(Set(scene.tags.map(\.name)), ["Harbor", "Orchard", "Bakery", "Museum"])
        XCTAssertEqual(Set(scene.tags.map(\.detail)), ["40"])
        XCTAssertTrue(scene.names.isEmpty)
        for (place, tag) in scene.tags.enumerated() {
            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(tag.box))
            XCTAssertFalse(scene.tags.dropFirst(place + 1).contains { $0.box.intersects(tag.box) })
        }
    }

    func testAClickOpensAGroupByItsNameItsNotesOrTheLineToAnother() throws {
        let scene = scene(), harbor = try group("Harbor"), orchard = try group("Orchard")
        let tag = try XCTUnwrap(scene.tags.first { $0.group == harbor })
        XCTAssertEqual(scene.spot(at: CGPoint(x: tag.box.midX, y: tag.box.midY), anyNote: false), .group(harbor))
        let hub = map.groups[harbor].hub, at = scene.camera.screen(map.point(of: hub))
        XCTAssertEqual(scene.spot(at: at, anyNote: false), .group(harbor))
        XCTAssertEqual(scene.spot(at: at, anyNote: true), .note(hub))
        let line = try XCTUnwrap(scene.lines.first { Set([$0.bond.first, $0.bond.second]) == [harbor, orchard] })
        XCTAssertEqual(scene.spot(at: line.point(at: 0.5), anyNote: false), .bond(line.bond.first, line.bond.second))
        XCTAssertNil(scene.spot(at: CGPoint(x: 1, y: 1), anyNote: false))
    }

    func testPointingAtAGroupSaysHowItIsLinkedWithTheOthers() throws {
        let harbor = try group("Harbor"), orchard = try group("Orchard"), museum = try group("Museum")
        let scene = scene(spot: .group(harbor))
        XCTAssertEqual(scene.tags.first { $0.group == orchard }?.detail, "6 links")
        XCTAssertEqual(scene.full.indices.filter { scene.full[$0] }, [harbor, orchard].sorted())
        XCTAssertEqual(scene.tags.first { $0.group == museum }?.isFaded, true)
    }

    // MARK: Inside

    func testAnOpenGroupNamesTheGroupsItsLinesLeadTo() throws {
        let orchard = try group("Orchard"), scene = scene(.group(orchard))
        XCTAssertEqual(Set(scene.tags.map(\.name)), ["Harbor", "Bakery"])
        XCTAssertTrue(scene.tags.allSatisfy { $0.isExit && $0.detail == "6 links" })
        let exit = try XCTUnwrap(scene.tags.first)
        XCTAssertEqual(scene.spot(at: CGPoint(x: exit.box.midX, y: exit.box.midY), anyNote: false), .group(exit.group))
        let hub = map.groups[orchard].hub
        XCTAssertEqual(scene.spot(at: scene.camera.screen(map.point(of: hub)), anyNote: false), .note(hub))
        XCTAssertTrue(self.scene(.group(orchard), closer: 1.1).names.allSatisfy { map.group(of: $0.note) == orchard })
    }

    func testTwoOpenGroupsNameOnlyTheNotesThatTieThem() throws {
        let harbor = try group("Harbor"), orchard = try group("Orchard"), scene = scene(.pair(harbor, orchard))
        XCTAssertFalse(scene.names.isEmpty)
        XCTAssertTrue(scene.names.allSatisfy { map.crossing(harbor, orchard).notes.contains($0.note) })
        let ties = map.crossing(harbor, orchard)
        XCTAssertEqual(ties.first.count, 6)
        XCTAssertTrue(ties.first.allSatisfy { map.group(of: $0.note) == harbor && $0.links == 1 })
    }

    func testAPointedNoteIsNamedWithTheNotesItIsLinkedWith() throws {
        let orchard = try group("Orchard"), note = map.groups[orchard].members[5], linked = Set(map.linked(with: note))
        let scene = scene(.group(orchard), spot: .note(note), lit: linked.union([note]))
        XCTAssertEqual(scene.names.first?.note, note)
        XCTAssertTrue(scene.names.dropFirst().allSatisfy { linked.contains($0.note) })
    }

    func testArrowsGoToTheNearestGroupThatWay() throws {
        let centres = map.geometry.centres, left = try XCTUnwrap(centres.indices.min { centres[$0].x < centres[$1].x })
        guard case .group(let next) = scene(spot: .group(left)).next(toward: CGSize(width: 1, height: 0)) else { return XCTFail("no group") }
        XCTAssertGreaterThan(centres[next].x, centres[left].x)
        XCTAssertNil(scene(spot: .group(left)).next(toward: CGSize(width: -1, height: 0)))
        XCTAssertNotNil(scene().next(toward: CGSize(width: 1, height: 0)))
    }

    // MARK: A small vault

    func testASmallVaultNamesNearlyEveryNote() throws {
        for (count, fewest) in [(20, 20), (59, 56)] {
            let notes = (0..<count).map { VaultLinks.Note(path: "Note \($0).md", title: "Quiet note \($0)") }
            map = try MapFixture.map(VaultLinks(notes: notes, links: (1..<count).filter { $0 % 5 > 0 }.map { VaultLinks.Link($0, $0 / 4) }))
            let camera = MapCamera(fitting: map.geometry.box(of: []), in: CGSize(width: 900, height: 600))
            let state = MapScene.State(size: CGSize(width: 900, height: 652), room: CGSize(width: 900, height: 600), fitted: camera.scale, scopeFitted: camera.scale)
            let scene = MapScene(map, camera: camera, state: state) { text, _ in Double(text.count) * 6 }
            XCTAssertGreaterThanOrEqual(scene.names.count, fewest, "of \(count)")
        }
    }

    func testASmallVaultOpensItsUnlinkedNotesAndNoGroup() throws {
        map = try MapFixture.map(VaultLinks(notes: [.init(path: "A.md", title: "A"), .init(path: "B.md", title: "B")], links: []))
        XCTAssertEqual(MapScope(.unlinked, on: map), .unlinked)
        XCTAssertEqual(MapScope(.group("A.md"), on: map), .whole)
    }

    // MARK: Where the page is

    func testATabFindsItsGroupAgain() throws {
        let harbor = try group("Harbor"), orchard = try group("Orchard")
        let part = GraphPart.pair(map.notes[map.groups[harbor].hub].path, map.notes[map.groups[orchard].hub].path)
        XCTAssertEqual(try JSONDecoder().decode(GraphPart.self, from: JSONEncoder().encode(part)), part)
        XCTAssertEqual(MapScope(part, on: map), .pair(harbor, orchard))
        XCTAssertEqual(MapScope(.pair("Work/Notes/Harbor 0.md", "Work/Notes/Harbor 4.md"), on: map), .group(harbor))
        XCTAssertEqual(MapScope(.group("Gone.md"), on: map), .whole)
        XCTAssertEqual(GraphPart.group("Work/Harbor.md").after([Departure(path: "Work", movedTo: "Archive")]), .group("Archive/Harbor.md"))
    }

    func testAGroupFitsWithTheGroundAroundIt() throws {
        let harbor = try group("Harbor")
        for room in [CGSize(width: 732, height: 290), CGSize(width: 700, height: 640)] {
            let camera = MapCamera(fitting: map.geometry.box(of: [harbor]), in: room), pad = MapScene.pad(at: camera.scale)
            XCTAssertTrue(CGRect(origin: .zero, size: room).contains(camera.screen(map.geometry.boxes[harbor]).insetBy(dx: -pad, dy: -pad)))
        }
    }

    func testZoomKeepsWhatIsUnderThePointer() {
        let camera = MapCamera(fitting: map.geometry.box(of: []), in: room), point = CGPoint(x: 300, y: 200)
        let closer = camera.zoomed(by: 2, about: point, fitted: camera.scale)
        XCTAssertEqual(closer.place(point).x, camera.place(point).x, accuracy: 1e-9)
        XCTAssertEqual(camera.zoomed(by: 0.01, about: point, fitted: camera.scale).scale, camera.scale * 0.7, accuracy: 1e-9)
        let flight = MapFlight(from: camera, to: closer, start: Date(timeIntervalSinceReferenceDate: 0))
        XCTAssertEqual(flight.camera(at: Date(timeIntervalSinceReferenceDate: 0), in: size).scale, camera.scale, accuracy: 1e-9)
        XCTAssertEqual(flight.camera(at: Date(timeIntervalSinceReferenceDate: 1), in: size), closer)
    }

    func testSearchPutsTitlesThatStartWithTheWordsFirst() {
        XCTAssertEqual(map.notes(named: "museum").first.map { map.notes[$0].title }, "Museum")
        XCTAssertEqual(map.notes(named: "ÓRCHARD 1").count, 11)
        XCTAssertEqual(map.groups(named: "bak").map { map.groups[$0].name }, ["Bakery"])
        XCTAssertTrue(map.notes(named: "  ").isEmpty)
    }
}
