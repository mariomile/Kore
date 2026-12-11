import XCTest
@testable import Kore_Native

/// The Bases engine, ported from packages/core/src/bases: the cases of
/// run-view.test.ts, base-database.test.ts, base-fields.test.ts,
/// base-file-edit.test.ts and new-note.test.ts.
final class BaseEngineTests: XCTestCase {
    private static let now: Double = BaseDates.calendar.date(from: DateComponents(year: 2026, month: 10, day: 10, hour: 12))!.timeIntervalSince1970 * 1000
    private static let day = BaseValue.dayMs

    private static func row(_ path: String, tags: [String] = [], properties: [String: FrontmatterValue] = [:],
                            mtime: Double = now - day, links: [String] = [], backlinks: [String] = []) -> BaseRow {
        BaseRow(path: path, title: BaseValues.basenameOf(path), mtime: mtime, ctime: now - 10 * day, size: 1000,
                tags: tags, properties: properties, links: links, backlinks: backlinks)
    }

    private let vault = BaseVault(rows: [
        BaseEngineTests.row("Active/Projects/Kore/Kore.md", tags: ["type/project"], properties: ["status": .string("active")],
            mtime: BaseEngineTests.now - 2 * BaseEngineTests.day, backlinks: ["Journal/Daily/09-10-2026.md"]),
        BaseEngineTests.row("Active/Projects/Kore/Ship bases.md", tags: ["flow/live"], properties: ["status": .string("in-progress"), "priority": .number(2)]),
        BaseEngineTests.row("Active/Projects/Captoo/Captoo.md", tags: ["type/project"], properties: ["status": .string("hold")], mtime: BaseEngineTests.now - 30 * BaseEngineTests.day),
        BaseEngineTests.row("CRM/People/Ada.md", tags: ["type/person"], properties: ["last_contact": .string("2026-08-01")]),
        BaseEngineTests.row("Journal/Daily/09-10-2026.md", links: ["Active/Projects/Kore/Kore.md"]),
    ])

    private func evaluate(_ source: String, _ path: String) throws -> BaseValue {
        let target = vault.rows.first { $0.path == path }!
        let context = BaseContext(row: target, now: Self.now, formulas: [:], titleOf: vault.titleOf, resolve: vault.resolve)
        return try BaseExpression.evaluate(source, context)
    }

    // MARK: Expressions (run-view.test.ts)

    func testReadsFileFieldsFoldersTagsAndProperties() throws {
        let kore = "Active/Projects/Kore/Kore.md"
        XCTAssertEqual(try evaluate(#"file.basename == file.folder.split("/")[2]"#, kore), .bool(true))
        XCTAssertEqual(try evaluate(#"file.inFolder("Active/Projects") && file.hasTag("type")"#, kore), .bool(true))
        XCTAssertEqual(try evaluate(#"status == "active" && file.ext == "md""#, kore), .bool(true))
        XCTAssertEqual(try evaluate("!file.backlinks", "CRM/People/Ada.md"), .bool(true))
        XCTAssertEqual(try evaluate("file.backlinks.length", kore), .number(1))
        XCTAssertEqual(try evaluate(#"file.hasLink("Kore")"#, "Journal/Daily/09-10-2026.md"), .bool(true))
    }

    func testDoesDateAndDurationArithmeticLikeObsidian() throws {
        let ada = "CRM/People/Ada.md"
        XCTAssertEqual(try evaluate("(now() - file.mtime).days.round(0)", ada), .number(1))
        XCTAssertEqual(try evaluate("(today() - date(last_contact)).days > 30", ada), .bool(true))
        XCTAssertEqual(try evaluate(#"date(last_contact).format("DD/MM/YYYY")"#, ada), .string("01/08/2026"))
        XCTAssertEqual(try evaluate(#"if(missing, "yes", "no")"#, ada), .string("no"))
        XCTAssertEqual(try evaluate(#"file.tags.filter(value.startsWith("type/")).join(", ")"#, ada), .string("type/person"))
        XCTAssertEqual(try evaluate(#"date("2026-10-01") + "7d""#, ada).text, "2026-10-08")
        XCTAssertEqual(try evaluate(#""Ab" + 1 + null"#, ada), .string("Ab1"))
        XCTAssertEqual(try evaluate("7 % 3 * 2 - -1", ada), .number(3))
    }

    /// core's evaluate.ts reads `this` as null (Kore's own rule, not Obsidian's).
    func testReadsThisAsNullAsCoreDoes() throws {
        guard case .null = try evaluate("this", "CRM/People/Ada.md") else { return XCTFail("this is not null") }
    }

    func testReportsSyntaxAndEvaluationErrors() {
        XCTAssertThrowsError(try evaluate("file.nope(", "CRM/People/Ada.md")) { XCTAssertEqual($0 as? BaseError, .syntax("unexpected end of file.nope(")) }
        XCTAssertThrowsError(try evaluate("file.nope()", "CRM/People/Ada.md")) { XCTAssertEqual($0 as? BaseError, .evaluation("unknown file method nope")) }
        XCTAssertThrowsError(try evaluate("bogus(1)", "CRM/People/Ada.md")) { XCTAssertEqual($0 as? BaseError, .evaluation("unknown function bogus")) }
        XCTAssertThrowsError(try evaluate("a = 1", "CRM/People/Ada.md"))
    }

    // MARK: Running a view (run-view.test.ts)

    private let definition = try! BaseFile.parse("""
    filters:
      or:
        - and:
            - file.inFolder("Active/Projects")
            - file.basename == file.folder.split("/")[2]
        - file.hasTag("flow/live")
    formulas:
      days_idle: (now() - file.mtime).days.round(0)
      kind: if(file.basename == file.folder.split("/")[2], "Progetto", "Task")
    properties:
      formula.days_idle:
        displayName: Days idle
    views:
      - type: table
        name: Stale
        filters:
          and:
            - formula.days_idle > 7
        order:
          - file.name
          - formula.days_idle
      - type: kanban
        name: Progetti
        filters: 'formula.kind == "Progetto"'
        groupBy:
          property: status
          direction: ASC
        groupOrder: [active, hold]
        sort:
          - property: formula.days_idle
            direction: DESC
    """)

    func testFiltersComputesFormulasAndLabelsColumns() {
        XCTAssertEqual(definition.formulaNames, ["days_idle", "kind"])
        let result = BaseRun.run(definition, view: 0, vault: vault, now: Self.now)
        XCTAssertEqual(result.columns.map(\.label), ["Name", "Days idle"])
        XCTAssertEqual(result.rows.map(\.title), ["Captoo"])
        XCTAssertEqual(result.rows[0].cells.map(\.text), ["Captoo", "30"])
        XCTAssertEqual(result.rows[0].cells[0].links, [BaseCellLink(path: "Active/Projects/Captoo/Captoo.md", title: "Captoo")])
    }

    func testGroupsAPluginKanbanViewInItsDeclaredColumnOrder() {
        let result = BaseRun.run(definition, view: 1, vault: vault, now: Self.now)
        XCTAssertEqual(result.layout, .board)
        XCTAssertTrue(result.approximated)
        XCTAssertEqual(result.groups?.map(\.key), ["active", "hold"])
        XCTAssertEqual(result.groups?.map { $0.rows.map(\.title) }, [["Kore"], ["Captoo"]])
        XCTAssertEqual(result.groupEditKey, "status")
    }

    func testMarksNotePropertyColumnsEditableAndComputedOnesReadOnly() throws {
        let base = try BaseFile.parse("""
        views:
          - type: table
            name: All
            filters: file.inFolder("Active/Projects")
            order: [file.name, note.status, priority, formula.x]
        formulas:
          x: '1'
        """)
        let result = BaseRun.run(base, view: 0, vault: vault, now: Self.now)
        XCTAssertEqual(result.columns.map(\.editKey), [nil, "status", "priority", nil])
        XCTAssertEqual(BaseRun.editableKey("file.mtime"), nil)
        XCTAssertEqual(BaseRun.editableKey("tags"), nil)
        XCTAssertEqual(BaseRun.editableKey("note.aliases"), nil)
        XCTAssertEqual(BaseRun.editableKey("note.Due date"), "Due date")
    }

    func testTreatsABrokenFilterAsNoMatch() throws {
        XCTAssertEqual(BaseRun.run(try BaseFile.parse("filters: file.nope("), view: 0, vault: vault, now: Self.now).rows, [])
        XCTAssertThrowsError(try BaseFile.parse("- a\n- b")) { XCTAssertEqual($0 as? BaseError, .file("a base must be a YAML mapping")) }
    }

    // MARK: Database (base-database.test.ts, base-fields.test.ts)

    private static let jobs = """
    filters:
      and:
        - file.inFolder("Jobs")
        - status
    formulas:
      role: file.basename.replace("Application ", "")
    properties:
      formula.role:
        displayName: Candidatura
    views:
      - type: kanban
        name: Board
        groupBy:
          property: status
          direction: ASC
        groupOrder: [to-apply, submitted, screen]
        order: [formula.role, next]
      - type: table
        name: Tabella
        order: [file.name, formula.role, status, submitted]
        filters:
          and:
            - status != "rejected"
        sort:
          - property: submitted
            direction: DESC
    """

    private func note(_ path: String, _ frontmatter: [String: FrontmatterValue]) -> BaseNote {
        BaseNote(path: path, modified: Date(timeIntervalSince1970: 0), created: Date(timeIntervalSince1970: 0), size: 1,
                 frontmatter: frontmatter, tags: [], links: [])
    }

    private var jobNotes: [BaseNote] {
        [
            note("Jobs/Application Acme.md", ["status": .string("submitted"), "submitted": .string("2026-11-10"), "next": .string("wait")]),
            note("Jobs/Application Globex.md", ["status": .string("screen"), "submitted": .string("2026-11-02")]),
            note("Jobs/Application Stark.md", ["status": .string("rejected"), "submitted": .string("2026-10-01")]),
            note("Jobs/Notes.md", [:]),
        ]
    }

    func testReadsAKanbanViewAsABoardGroupedInTheBaseLaneOrder() throws {
        let database = baseDatabase(try BaseFile.parse(Self.jobs), view: 0, notes: jobNotes, now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(database.view.layout, .board)
        XCTAssertEqual(database.view.group, "status")
        XCTAssertEqual(database.fields.first { $0.key == "status" },
                       SchemaProperty(name: "status", key: "status", type: "select", options: ["to-apply", "submitted", "screen", "rejected"], target: nil))
        XCTAssertEqual(database.fields.last, SchemaProperty(name: "Candidatura", key: "formula.role", type: "text", options: [], target: nil))
        XCTAssertEqual(database.view.columns, ["formula.role", "next"])
        XCTAssertEqual(database.view.rows.first { $0.path == "Jobs/Application Acme.md" }?.computed, ["formula.role": .string("Acme")])
        XCTAssertFalse(database.editableKeys.contains("formula.role"))
        XCTAssertTrue(database.editableKeys.contains("status"))
        XCTAssertEqual(database.views, [BaseViewSummary(index: 0, name: "Board", layout: .board), BaseViewSummary(index: 1, name: "Tabella", layout: .table)])
    }

    func testListsAViewsRowsTheWayTheBaseEngineFiltersAndSortsThem() throws {
        let view = baseDatabase(try BaseFile.parse(Self.jobs), view: 1, notes: jobNotes, now: Date(timeIntervalSince1970: 0)).view
        XCTAssertEqual(view.layout, .table)
        XCTAssertEqual(view.sorts, [ViewSort(key: "submitted", ascending: false)])
        XCTAssertEqual(view.rows.map(\.path), ["Jobs/Application Acme.md", "Jobs/Application Globex.md"])
        XCTAssertEqual(view.advanced, [.expression(#"status != "rejected""#)])
    }

    func testWritesPageSortsAndColumnTogglesBackAsBaseIds() throws {
        XCTAssertEqual(BaseDatabases.baseSort([ViewSort(key: ViewSort.title, ascending: true), ViewSort(key: "formula.role", ascending: false)]),
                       [BaseSort(property: "file.name", ascending: true), BaseSort(property: "formula.role", ascending: false)])
        let table = try BaseFile.parse(Self.jobs).views[1]
        XCTAssertEqual(BaseDatabases.columnsToggled(table, "status"), ["file.name", "formula.role", "submitted"])
        XCTAssertEqual(BaseDatabases.columnsToggled(table, "next"), ["file.name", "formula.role", "status", "submitted", "next"])
    }

    func testReadsEachFieldsKindFromItsNotes() throws {
        let base = try BaseFile.parse("""
        filters: file.inFolder("Jobs")
        formulas:
          days: 1
        properties:
          note.next:
            displayName: Prossimo passo
        """)
        let vault = BaseVault(notes: [
            note("Jobs/A.md", ["status": .string("submitted"), "tier": .number(1), "remote": .bool(true), "submitted": .string("2026-11-10"), "next": .string("call")]),
            note("Jobs/B.md", ["status": .string("submitted"), "tier": .number(2), "remote": .bool(false), "next": .string("wait"), "tags": .list(["x"])]),
            note("Jobs/C.md", ["status": .string("screen"), "links": .list(["a", "b"])]),
            note("Other/D.md", ["status": .string("other"), "unrelated": .string("x")]),
        ])
        let members = BaseDatabases.members(base, vault, now: 0)
        XCTAssertEqual(members.map(\.path), ["Jobs/A.md", "Jobs/B.md", "Jobs/C.md"])
        let fields = BaseDatabases.fieldSet(base, members: members).fields
        XCTAssertEqual(fields.map { [$0.id, $0.label, $0.type] }, [
            ["file.name", "Name", "text"],
            ["note.links", "links", "multiselect"],
            ["note.next", "Prossimo passo", "text"],
            ["note.remote", "remote", "checkbox"],
            ["note.status", "status", "select"],
            ["note.submitted", "submitted", "date"],
            ["note.tier", "tier", "number"],
            ["formula.days", "days", "formula"],
            ["file.mtime", "Modified", "updated"],
            ["file.ctime", "Created", "created"],
            ["file.folder", "Folder", "text"],
            ["file.tags", "Tags", "multiselect"],
        ])
    }

    func testReadsAFieldOfSingleWikiLinksAsARelation() throws {
        let base = try BaseFile.parse("filters: file.inFolder(\"P\")")
        let vault = BaseVault(notes: [
            note("P/A.md", ["owner": .string("[[Ada Lovelace]]"), "see": .string("[[X]] and more")]),
            note("P/B.md", ["owner": .string("[[Grace Hopper]]"), "see": .string("[[Y]]")]),
        ])
        let fields = BaseDatabases.fieldSet(base, members: BaseDatabases.members(base, vault, now: 0)).noteFields
        XCTAssertEqual(fields.map { [$0.key ?? "", $0.type] }, [["owner", "relation"], ["see", "text"]])
    }

    // MARK: YAML blocks (the yaml package core parses .base files with)

    func testReadsLiteralAndFoldedBlockScalarsInABase() throws {
        let base = try BaseFile.parse("""
        filters: |
          file.inFolder("Active/Projects")
        formulas:
          idle: >-
            (now() -
            file.mtime).days.round(0)
          note: |-
            line one
              indented

            after a blank
        properties:
          formula.idle:
            displayName: >
              Days
              idle
        views:
          - type: table
            name: Idle
            order:
              - |-
                formula.idle
        """)
        XCTAssertEqual(base.formulas["idle"], "(now() - file.mtime).days.round(0)")
        XCTAssertEqual(base.formulas["note"], "line one\n  indented\n\nafter a blank")
        XCTAssertEqual(base.formulaNames, ["idle", "note"])
        XCTAssertEqual(base.displayNames["formula.idle"], "Days idle\n")
        XCTAssertEqual(base.views.first?.order, ["formula.idle"])
        let result = BaseRun.run(base, view: 0, vault: vault, now: Self.now)
        XCTAssertEqual(result.rows.map(\.title).sorted(), ["Captoo", "Kore", "Ship bases"])
        XCTAssertEqual(result.rows.first { $0.title == "Captoo" }?.cells.last?.text, "30")
    }

    func testBlockScalarChompingAndIndentIndicators() {
        let yaml = TypeYAML.parse("""
        clip: |
          a
          b


        strip: |-
          a
        keep: |+
          a

        explicit: |2
            deeper
          base
        folded: >
          one
          two

          three
            kept
          four
        quoted: "tab\\tand \\"quote\\" and \\\\ slash"
        after: plain
        """)
        XCTAssertEqual(yaml["clip"] as? String, "a\nb\n")
        XCTAssertEqual(yaml["strip"] as? String, "a")
        XCTAssertEqual(yaml["keep"] as? String, "a\n\n")
        XCTAssertEqual(yaml["explicit"] as? String, "  deeper\nbase\n")
        XCTAssertEqual(yaml["folded"] as? String, "one two\nthree\n  kept\nfour\n")
        XCTAssertEqual(yaml["quoted"] as? String, "tab\tand \"quote\" and \\ slash")
        XCTAssertEqual(yaml["after"] as? String, "plain")
    }

    // MARK: New notes (new-note.test.ts)

    func testReadsWhatEveryMatchingNoteMustCarryFromTheAndChain() throws {
        let base = try BaseFile.parse("""
        filters:
          and:
            - file.inFolder("Active/Projects/")
            - 'file.hasTag("type/project") && note.status == "active"'
            - or:
                - priority == 1
                - priority == 2
        views:
          - type: table
            filters: '1 == done && file.mtime > now() && formula.age == 3'
        """)
        let prefill = BaseNewNote.prefill([base.filters, base.views[0].filters])
        XCTAssertEqual(prefill, BaseNewNotePrefill(folder: "Active/Projects", properties: ["status": .string("active"), "done": .number(1)], tags: ["type/project"]))
    }

    func testTellsWhetherANewNotePassesTheFiltersThePrefillCouldNotSatisfy() throws {
        let base = try BaseFile.parse("""
        filters: file.hasTag("type/project")
        views:
          - type: table
            filters:
              or:
                - status == "active"
                - status == "hold"
        """)
        XCTAssertTrue(BaseRun.noteFitsView(base, view: 0, path: "notes/idea.md", title: "Idea", properties: ["status": .string("hold")], tags: ["type/project"], now: 0))
        XCTAssertFalse(BaseRun.noteFitsView(base, view: 0, path: "notes/idea.md", title: "Idea", properties: [:], tags: ["type/project"], now: 0))
    }

    // MARK: Editing (base-file-edit.test.ts)

    private static let board = """
    filters:
      and:
        - file.inFolder("Jobs")
        - status
    formulas:
      role: file.basename.replace("Application ", "")
    properties:
      formula.role:
        displayName: Candidatura
    views:
      # The pipeline, one lane per status.
      - type: kanban
        name: Board
        groupBy:
          property: status
          direction: ASC
        groupOrder:
          - to-apply
          - submitted
          -
        order:
          - formula.role
          - next
        columnOrders:
          note.status:
            - to-apply
      - type: table
        name: Tabella
        order:
          - formula.role
          - status
        sort:
          - property: submitted
            direction: DESC

    """

    func testChangesOneKeyAndLeavesEveryOtherLineAsItWas() throws {
        let next = try BaseFileEdit.edit(Self.board, view: 1, .type("cards"))
        XCTAssertEqual(next, Self.board.replacingOccurrences(of: "  - type: table", with: "  - type: cards"))
    }

    func testWritesSortsAndGroupingTheWayObsidianDoesAndReadsThemBack() throws {
        var next = try BaseFileEdit.edit(Self.board, view: 1, .sort([BaseSort(property: "note.status", ascending: true)]))
        next = try BaseFileEdit.edit(next, view: 1, .group("note.tier"))
        XCTAssertTrue(next.contains("direction: ASC"))
        let view = try BaseFile.parse(next).views[1]
        XCTAssertEqual(view.sort, [BaseSort(property: "note.status", ascending: true)])
        XCTAssertEqual(view.groupBy, BaseGroupBy(property: "note.tier", ascending: true, order: []))
    }

    func testKeepsALaneOrderWhileTheGroupingStaysAndDropsItOnAChange() throws {
        XCTAssertEqual(try BaseFileEdit.edit(Self.board, view: 0, .group("status")), Self.board)
        let regrouped = try BaseFile.parse(BaseFileEdit.edit(Self.board, view: 0, .group("tier")))
        XCTAssertEqual(regrouped.views[0].groupBy, BaseGroupBy(property: "tier", ascending: true, order: []))
    }

    func testRemovesASortAGroupingOrTheColumnsWhenTheyAreEmptied() throws {
        let cleared = try BaseFileEdit.edit(
            BaseFileEdit.edit(BaseFileEdit.edit(Self.board, view: 1, .sort([])), view: 1, .columns([])),
            view: 0, .group(nil))
        let views = try BaseFile.parse(cleared).views
        XCTAssertEqual(views[1].sort, [])
        XCTAssertEqual(views[1].order, [])
        XCTAssertNil(views[0].groupBy)
        XCTAssertFalse(cleared.contains("groupOrder"))
        XCTAssertTrue(cleared.contains("columnOrders"))
        XCTAssertTrue(cleared.contains("# The pipeline"))
    }

    func testMovesTheNextKeyOntoTheDashLineWhenTheFirstGoes() throws {
        let text = "views:\n  - groupBy:\n      property: a\n    name: X\n"
        let next = try BaseFileEdit.edit(text, view: 0, .group(nil))
        XCTAssertEqual(next, "views:\n  - name: X\n")
    }

    func testRoundTripsTheBarRulesInAllAndAnyModes() throws {
        let filters = [
            ViewFilter(key: "status", op: .is, text: "submitted"),
            ViewFilter(key: "tier", op: .gt, text: "1"),
            ViewFilter(key: "next", op: .notEmpty, text: ""),
            ViewFilter(key: "Prossimo passo", op: .contains, text: "call"),
        ]
        for match in [FilterMatch.all, .any] {
            let text = try BaseFileEdit.edit(Self.board, view: 1, .filters(BaseViewFilterState(filters: filters, match: match, advanced: [])))
            XCTAssertEqual(BaseFileEdit.filterState(try BaseFile.parse(text).views[1]), BaseViewFilterState(filters: filters, match: match, advanced: []))
        }
    }

    func testORsTwoPicksOfOnePropertyUnderAll() throws {
        let filters = [
            ViewFilter(key: "status", op: .is, text: "screen"),
            ViewFilter(key: "status", op: .is, text: "interview"),
            ViewFilter(key: "tier", op: .lt, text: "3"),
        ]
        let text = try BaseFileEdit.edit(Self.board, view: 1, .filters(BaseViewFilterState(filters: filters, match: .all, advanced: [])))
        XCTAssertEqual(try BaseFile.parse(text).views[1].filters,
                       .and([.or([.expression(#"status == "screen""#), .expression(#"status == "interview""#)]), .expression("tier < 3")]))
        XCTAssertEqual(BaseFileEdit.filterState(try BaseFile.parse(text).views[1]), BaseViewFilterState(filters: filters, match: .all, advanced: []))
    }

    func testKeepsTheRulesTheBarCannotShowBesideTheOnesItEdits() throws {
        let withFormula = try BaseFileEdit.edit(Self.board, view: 1, .filters(BaseViewFilterState(filters: [], match: .all, advanced: [.expression(#"formula.role != """#)])))
        let state = BaseFileEdit.filterState(try BaseFile.parse(withFormula).views[1])
        let anyOf = [ViewFilter(key: "status", op: .is, text: "screen"), ViewFilter(key: "tier", op: .gt, text: "1")]
        let edited = try BaseFileEdit.edit(withFormula, view: 1, .filters(BaseViewFilterState(filters: anyOf, match: .any, advanced: state.advanced)))
        XCTAssertEqual(BaseFileEdit.filterState(try BaseFile.parse(edited).views[1]),
                       BaseViewFilterState(filters: anyOf, match: .any, advanced: [.expression(#"formula.role != """#)]))
        let cleared = try BaseFileEdit.edit(edited, view: 1, .filters(BaseViewFilterState(filters: [], match: .all, advanced: [])))
        XCTAssertNil(try BaseFile.parse(cleared).views[1].filters)
    }

    func testAddsRenamesMovesAndRemovesViews() throws {
        let base = try BaseFile.parse(Self.board)
        var text = try BaseFileEdit.addView(Self.board, type: "cards", name: BaseFileEdit.freeName(base.views, "Board"), from: base.views[1])
        var views = try BaseFile.parse(text).views
        XCTAssertEqual(views.map { [$0.name, $0.type] }, [["Board", "kanban"], ["Tabella", "table"], ["Board 2", "cards"]])
        XCTAssertEqual(views[2].order, ["formula.role", "status"])
        XCTAssertEqual(views[2].sort, [BaseSort(property: "submitted", ascending: false)])

        text = try BaseFileEdit.moveView(BaseFileEdit.edit(text, view: 2, .name("Gallery")), from: 2, to: 0)
        views = try BaseFile.parse(text).views
        XCTAssertEqual(views.map(\.name), ["Gallery", "Board", "Tabella"])

        text = try BaseFileEdit.removeView(text, at: 1)
        XCTAssertEqual(try BaseFile.parse(text).views.map(\.name), ["Gallery", "Tabella"])
        XCTAssertTrue(text.contains("formulas:"))
    }

    func testNeverRemovesTheLastViewAndGivesABaseWithoutViewsItsFirst() throws {
        XCTAssertThrowsError(try BaseFileEdit.removeView("views:\n  - type: table\n    name: Only\n", at: 0))
        let text = try BaseFileEdit.edit("filters: status\n", view: 0, .type("cards"))
        XCTAssertEqual(try BaseFile.parse(text).views.map(\.type), ["cards"])
        XCTAssertEqual(try BaseFile.parse(text).filters, .expression("status"))
    }
}
