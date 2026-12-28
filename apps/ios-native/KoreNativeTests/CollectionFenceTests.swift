import XCTest
@testable import Kore_Native

final class CollectionFenceTests: XCTestCase {
    func testParsesEveryLineCoreWrites() throws {
        let fence = try XCTUnwrap(CollectionFence.parse("""
        tag: project
        view: board
        sort: due desc
        sort: $title
        group: status
        match: any
        filter: status = Done
        filter: owner ~ Ada
        filter: due > 2026-01-01
        filter: notes is empty
        filter: owner is set
        hide: owner
        """))
        XCTAssertEqual(fence.selection, .tag("project"))
        XCTAssertEqual(fence.view, .board)
        XCTAssertEqual(fence.sorts, [ViewSort(key: "due", ascending: false), ViewSort(key: "$title", ascending: true)])
        XCTAssertEqual(fence.group, "status")
        XCTAssertEqual(fence.match, .any)
        XCTAssertEqual(fence.filters.map(\.op), [.is, .contains, .gt, .empty, .notEmpty])
        XCTAssertEqual(fence.filters.first?.text, "Done")
        XCTAssertEqual(fence.hidden, ["owner"])
    }

    /// A line a newer Kore wrote is still there after a change made here.
    func testALineItDoesNotKnowStays() throws {
        var fence = try XCTUnwrap(CollectionFence.parse("tag: project\nshade: Warm Grey\nview: board"))
        fence.view = .grid
        XCTAssertEqual(fence.body, "tag: project\nview: grid\nshade: Warm Grey")
    }

    func testATimelineAndASavedViewRoundTrip() throws {
        let body = "tag: project\nsaved: active\nview: timeline\nstart: begins\nend: due\nzoom: quarter"
        let fence = try XCTUnwrap(CollectionFence.parse(body))
        XCTAssertEqual(fence.saved, "active")
        XCTAssertEqual(fence.body, body)
        XCTAssertNil(fence.detached(as: fence.lens).saved)
        let views = [SavedView(id: "x", name: "Active", view: .table), SavedView(id: "active", name: "Late", view: .table)]
        XCTAssertEqual(fence.savedView(in: views)?.name, "Late", "the id wins over a name")
        XCTAssertEqual(fence.savedView(in: [views[0]])?.id, "x", "as a person types it")
    }

    /// The block the chat is told to write is one the app reads, whole.
    func testTheChatsGuideShowsABlockTheAppReads() throws {
        let example = try XCTUnwrap(CollectionFence.guide.components(separatedBy: "```").dropFirst().first)
        let body = example.split(separator: "\n").dropFirst().joined(separator: "\n")
        XCTAssertEqual(CollectionFence.parse(body)?.body.split(separator: "\n").sorted(), body.split(separator: "\n").sorted())
    }

    func testBodyRoundTripsAndLeavesDefaultsOut() throws {
        let body = """
        tag: project
        view: board
        sort: due desc
        group: status
        match: any
        filter: status = Done
        filter: notes is empty
        hide: owner
        """
        XCTAssertEqual(try XCTUnwrap(CollectionFence.parse(body)).body, body)
        XCTAssertEqual(CollectionFence(selection: .tag("project")).body, "tag: project")
        XCTAssertEqual(CollectionFence(selection: .tag("project")).block, "```collection\ntag: project\n```")
    }

    func testBareTagAndDefinition() {
        XCTAssertEqual(CollectionFence.parse("#project\nview: grid")?.selection, .tag("project"))
        XCTAssertEqual(CollectionFence.parse("#project\nview: grid")?.view, .grid)
        XCTAssertEqual(CollectionFence.parse("collection: Reading list")?.selection, .definition("Reading list"))
        XCTAssertEqual(CollectionFence.parse("collection: Reading list")?.body, "collection: Reading list")
    }

    func testNoSelectionStaysCodeAndBadLinesAreSkipped() throws {
        XCTAssertNil(CollectionFence.parse("view: board"))
        let fence = try XCTUnwrap(CollectionFence.parse("tag: project\nview: gallery\nsort: a b c\nfilter: nonsense"))
        XCTAssertEqual(fence.view, .table)
        XCTAssertEqual(fence.sorts, [])
        XCTAssertEqual(fence.filters, [])
    }

    func testLensRoundTrip() throws {
        let board = try XCTUnwrap(CollectionFence.parse("tag: project\nview: board\ngroup: status"))
        XCTAssertEqual(board.lens.group, "status")
        XCTAssertEqual(board.lens.tableGroup, "status", "one line for both, so a table keeps it")
        XCTAssertEqual(board.with(board.lens), board)
        let table = try XCTUnwrap(CollectionFence.parse("tag: project\ngroup: status"))
        XCTAssertEqual(table.lens.tableGroup, "status")
        XCTAssertEqual(table.with(table.lens), table)
    }
}
