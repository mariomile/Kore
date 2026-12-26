import XCTest
@testable import Kore_Native

/// Bases into type views, as core bases/to-type-views.test.ts and
/// convert-fields.test.ts.
final class BaseConvertTests: XCTestCase {
    private func plan(_ yaml: String, path: String = "Projects.base") throws -> BaseConvert.Plan {
        BaseConvert.plan(path: path, base: try BaseFile.parse(yaml))
    }

    func testABaseOverOneTagBecomesItsTabs() throws {
        let yaml = """
        filters:
          and:
            - file.hasTag("project")
            - file.ext == "md"
        views:
          - type: kanban
            name: Board
            groupBy:
              property: note.status
              direction: ASC
            order: [file.name, owner]
          - type: table
            name: Active
            filters:
              and:
                - status == "Active"
            sort:
              - property: file.mtime
                direction: DESC
            limit: 10
        """
        guard case let .converted(tag, views, columns, notes) = try plan(yaml) else { return XCTFail("converted") }
        XCTAssertEqual(tag, "project")
        XCTAssertEqual(views.map(\.id), ["base-projects-1", "base-projects-2"])
        XCTAssertEqual(views[0].view, .board)
        XCTAssertEqual(views[0].group, "status")
        XCTAssertEqual(views[1].filters, [ViewFilter(key: "status", op: .is, text: "Active")])
        XCTAssertEqual(views[1].sorts, [ViewSort(key: ViewSort.updated, ascending: false)])
        XCTAssertEqual(columns.map(\.key), ["status", "owner"])
        XCTAssertTrue(notes.contains { $0.contains("limit of 10") })
    }

    func testFoldersFormulasAndTwoTagsAreLeftAsBases() throws {
        guard case .skipped = try plan("filters:\n  and:\n    - file.inFolder(\"Projects\")\nviews:\n  - type: table\n    name: T\n") else { return XCTFail("folder") }
        guard case .skipped = try plan("filters:\n  and:\n    - file.hasTag(\"a\")\n    - file.hasTag(\"b\")\nviews:\n  - type: table\n    name: T\n") else { return XCTFail("two tags") }
        guard case .skipped = try plan("filters:\n  or:\n    - file.hasTag(\"a\")\nviews:\n  - type: table\n    name: T\n") else { return XCTFail("or") }
    }

    func testMergeReplacesTheSameBasesTabsAndKeepsTheUsers() {
        let mine = SavedView(id: "mine", name: "Mine", view: .table)
        let old = SavedView(id: "base-p-1", name: "Old", view: .table)
        let new = SavedView(id: "base-p-1", name: "New", view: .board)
        let extra = SavedView(id: "base-p-2", name: "Extra", view: .grid)
        XCTAssertEqual(BaseConvert.merge([mine, old], [new, extra]).map(\.name), ["Mine", "New", "Extra"])
    }

    func testFieldsAreTypedOnlyWhenEveryValueAgrees() {
        XCTAssertEqual(BaseConvert.field(key: "n", name: "n", values: [.number(1), .number(2)]).type, "number")
        XCTAssertEqual(BaseConvert.field(key: "d", name: "d", values: [.string("2026-12-01"), .string("2026-12-02")]).type, "date")
        XCTAssertEqual(BaseConvert.field(key: "s", name: "s", values: [.string("A"), .string("A"), .string("B"), .string("B")]).type, "select")
        XCTAssertEqual(BaseConvert.field(key: "m", name: "m", values: [.string("x"), .number(1)]).type, "text")
        XCTAssertEqual(BaseConvert.field(key: "e", name: "e", values: []).type, "text")
    }
}
