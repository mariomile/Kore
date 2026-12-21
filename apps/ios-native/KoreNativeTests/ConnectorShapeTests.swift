import XCTest
@testable import Kore_Native

/// The shared connector settings block against what Worker 0.15.0 answers
/// and takes (apps/cloud/src/connector-settings.ts, connector-apply.ts,
/// packages/core/src/connectors/note-shape.ts).
final class ConnectorShapeTests: XCTestCase {
    private let readwise = ReadwiseCloud.Status.source
    private func body(_ change: ConnectorShapeChange) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(change), as: UTF8.self)
    }
    private func checked(_ change: ConnectorShapeChange, _ current: ConnectorShape = ReadwiseCloud.defaults) throws -> ConnectorShapeChange {
        try ConnectorShapeRules.checked(change, current: current, offers: ReadwiseCloud.offers, source: readwise)
    }

    func testOffAndRenamedPropertiesReadAsTheWorkerWritesThem() throws {
        let json = #"{"folder":"","pattern":"{title}","type":"X","tags":["inbox"],"daily":"Links","properties":{"url":"link","raccolta":false},"body":[{"id":"own_notes","on":true},{"id":"card","on":false}]}"#
        let shape = try JSONDecoder().decode(ConnectorShape.self, from: Data(json.utf8))
        XCTAssertEqual(shape.daily, .key("Links"))
        XCTAssertEqual(shape.properties["url"], .key("link"))
        XCTAssertEqual(shape.properties["raccolta"], .off)
        XCTAssertEqual(shape.body.map(\.id), ["own_notes", "card"], "the user's order")
        XCTAssertEqual(try JSONDecoder().decode(ConnectorShape.self, from: Data(json.replacingOccurrences(of: #""Links""#, with: "false").utf8)).daily, .off)
    }

    func testOnlyWhatChangesIsSentAndOffIsFalse() throws {
        XCTAssertEqual(try body(.init(type: "Highlight")), #"{"type":"Highlight"}"#)
        XCTAssertEqual(try body(ReadwiseCloud.defaults.turning(property: "cover", on: false)), #"{"properties":{"cover":false}}"#)
        XCTAssertEqual(try body(.init(daily: .off)), #"{"daily":false}"#)
        XCTAssertEqual(try body(ReadwiseCloud.defaults.turning(section: "summary", on: true)),
                       #"{"body":[{"id":"cover","on":true},{"id":"highlights","on":true},{"id":"summary","on":true}]}"#)
    }

    func testAChangeIsCheckedWithTheWorkersRules() throws {
        let tidy = try checked(.init(folder: " /Library/Highlights/ ", pattern: "{title}", type: " #Highlight "))
        XCTAssertEqual(tidy, .init(folder: "Library/Highlights", pattern: "{title}", type: "Highlight"))
        XCTAssertThrowsError(try checked(.init(folder: ".obsidian/readwise")), "a hidden folder")
        XCTAssertThrowsError(try checked(.init(pattern: "{isbn}")), "not a Readwise field")
        XCTAssertThrowsError(try checked(.init(pattern: "Highlights")), "every note would share one name")
        XCTAssertThrowsError(try checked(.init(type: "Books/Readwise")), "a type has its own page")
        XCTAssertEqual(try checked(.init(tags: ["#to read", "books/fiction", "books/fiction"])).tags, ["to-read", "books/fiction"])
        XCTAssertThrowsError(try checked(.init(daily: .key("  "))))
    }

    func testAPropertyKeyIsOneYamlTakesAndNoOneElseHas() throws {
        XCTAssertEqual(try checked(ShapeField.property("url").change(" source_url ")).properties, ["url": .key("source_url")])
        XCTAssertThrowsError(try checked(ShapeField.property("url").change("source url")), "a space")
        XCTAssertThrowsError(try checked(ShapeField.property("url").change("tags")), "Kore writes tags")
        XCTAssertThrowsError(try checked(ShapeField.property("url").change("readwise_id")), "the id stays the source's")
        XCTAssertThrowsError(try checked(ShapeField.property("url").change("author")), "two fields under one key")
        XCTAssertThrowsError(try checked(.init(properties: ["isbn": .key("isbn")])), "not a field Readwise writes")
        XCTAssertNoThrow(try checked(ReadwiseCloud.defaults.turning(property: "cover", on: false)))
    }

    func testALeftFieldChangesNothing() {
        let current = ReadwiseCloud.defaults
        XCTAssertEqual(current.applying(.init(folder: "Input/Readwise", type: "Readwise")), current)
        XCTAssertNotEqual(current.applying(.init(tags: ["books"])), current)
    }

    func testDraggedSectionsLandWhereTheyWereDropped() {
        let body = ReadwiseCloud.defaults.body
        let shape = ReadwiseCloud.defaults
        XCTAssertEqual(body.map(\.id), ["cover", "highlights", "summary"])
        XCTAssertEqual(shape.moving(sections: [2], to: 0).body?.map(\.id), ["summary", "cover", "highlights"])
        XCTAssertEqual(shape.moving(sections: [0], to: 3).body?.map(\.id), ["highlights", "summary", "cover"])
        XCTAssertEqual(ReadwiseCloud.defaults.moving(section: "cover", onto: "summary")?.body?.map(\.id), ["highlights", "summary", "cover"])
        XCTAssertEqual(ReadwiseCloud.defaults.moving(section: "summary", onto: "cover")?.body?.map(\.id), ["summary", "cover", "highlights"])
        XCTAssertNil(ReadwiseCloud.defaults.moving(section: "cover", onto: "cover"))
    }

    func testAFieldChipAddsToTheFileName() {
        XCTAssertEqual(ReadwiseCloud.defaults.addingField("author").pattern, "{category}/{title} {author}")
        XCTAssertEqual(ReadwiseCloud.defaults.addingField("title", to: " ").pattern, "{title}")
    }

    func testTheApplyLineSaysWhatTheButtonDoes() {
        XCTAssertTrue(ConnectorShapeRules.applyLine(notes: 698, applying: nil, last: nil)
                       .hasPrefix("New notes use these settings; Apply brings the 698 notes already written in line."))
        XCTAssertEqual(ConnectorShapeRules.applyTitle(notes: 1, working: false), "Apply to 1 note")
        XCTAssertEqual(ConnectorShapeRules.applyLine(notes: 698, applying: .init(done: 60, total: 698), last: nil), "Updating 60 of 698 notes…")
        let last = ApplyResult(done: 698, moved: 12, failed: 1, linksLeft: 0, at: "2026-12-21T14:00:00Z")
        XCTAssertTrue(ConnectorShapeRules.applyLine(notes: 698, applying: nil, last: last).contains("Last update: 698 notes, 12 moved, 1 left as they were."))
    }

    func testApplyProgressReadsFromTheStatus() throws {
        let json = #"{"connected":true,"username":"m","notes":143,"applying":{"done":60,"total":143},"lastApplied":{"done":10,"moved":2,"failed":0,"linksLeft":1,"at":"2026-12-21T14:00:00.000Z"}}"#
        let s = try JSONDecoder().decode(XBookmarks.Status.self, from: Data(json.utf8))
        XCTAssertEqual(s.applying, ApplyProgress(done: 60, total: 143))
        XCTAssertEqual(s.lastApplied?.linksLeft, 1)
    }

    func testGranolaKeepsTheVaultsLayoutWhenItMovesToKoreCloud() throws {
        var device = ConnectorSettings()
        device.folder = "Meetings/Granola"
        device.pattern = "{year}/{date} {title}"
        device.tags = ["meeting", "work"]
        device.dailyLink = true
        device.options = ["transcript": true]
        XCTAssertEqual(GranolaCloud.layout(device), .init(folder: "Meetings/Granola", pattern: "{year}/{date} {title}", tags: ["meeting", "work"],
                                                          daily: .key("Meetings"),
                                                          body: [.init(id: "summary", on: true), .init(id: "my_notes", on: false),
                                                                 .init(id: "transcript", on: true)]))
        let untouched = GranolaCloud.layout(ConnectorSettings())
        XCTAssertEqual(untouched.folder, ConnectorDef.granola.defaultFolder)
        XCTAssertEqual(untouched.daily, .off, "no daily link on the device, none on Kore Cloud")
        XCTAssertNil(untouched.type, "the Worker's own type, Granola")
    }

    @MainActor private final class Order { var steps: [String] = [] }

    /// Two edits a moment apart: the second waits its turn, it is not dropped.
    @MainActor func testCallsToKoreCloudWaitTheirTurn() async {
        UserDefaults.standard.set("connected", forKey: "KoreReadwiseFixture")
        defer { UserDefaults.standard.removeObject(forKey: "KoreReadwiseFixture") }
        let model = ReadwiseCloudModel()
        let order = Order()
        let first = Task { await model.run { _ in order.steps.append("first in"); try await Task.sleep(nanoseconds: 50_000_000); order.steps.append("first out") } }
        await Task.yield()
        let others = ["second", "third"].map { name in Task { await model.run { _ in order.steps.append(name) } } }
        _ = await first.value
        for other in others { let done: Void? = await other.value; XCTAssertNotNil(done) }
        XCTAssertEqual(order.steps, ["first in", "first out", "second", "third"])
        XCTAssertFalse(model.busy)
    }

    @MainActor func testARefusedEditIsSaidInItsCardAndChangesNothing() async {
        UserDefaults.standard.set("connected", forKey: "KoreReadwiseFixture")
        defer { UserDefaults.standard.removeObject(forKey: "KoreReadwiseFixture") }
        let model = ReadwiseCloudModel()
        await model.refresh()
        let refused = await model.save(ShapeField.property("url").change("tags"))
        XCTAssertFalse(refused)
        XCTAssertNotNil(model.shapeProblem(.properties))
        XCTAssertNil(model.shapeProblem(.place))
        XCTAssertNil(model.problem, "not on the source's row, which is off screen")
        // Apply takes the text still in a field first, and stops when it is refused.
        await model.applyToNotes(unsaved: [ShapeField.pattern.change("{isbn}")])
        XCTAssertNil(model.status?.lastApplied, "nothing applied with the old file name")
        await model.applyToNotes(unsaved: [ShapeField.folder.change("Books")])
        XCTAssertEqual(model.status?.settings?.folder, "Books")
        XCTAssertNotNil(model.status?.lastApplied)
    }
}
