import XCTest
@testable import Kore_Native

/// The shell group of the 0.3.20 parity pass: the operations pill line, the
/// task text field, the week strip's browsing, a type's icon and parents,
/// and Settings search.
@MainActor
final class ShellParityTests: XCTestCase {
    // MARK: Operations pills

    func testPillLineIsLabelThenMessage() {
        XCTAssertEqual(Operations.line("Moving note", "Name taken"), "Moving note: Name taken")
        XCTAssertEqual(Operations.line("Moving note", nil), "Moving note")
        XCTAssertEqual(Operations.line("Moving note", ""), "Moving note")
    }

    func testFailuresQueueAndDismiss() {
        let queue = Operations()
        queue.fail("Trashing note", "Busy")
        queue.warn("Editing task")
        XCTAssertEqual(queue.items.map(\.text), ["Trashing note: Busy", "Editing task"])
        XCTAssertEqual(queue.items.map(\.failed), [true, false])
        queue.dismiss(queue.items[0].id)
        XCTAssertEqual(queue.items.map(\.label), ["Editing task"])
    }

    func testTheSameFailureAgainTakesThePlaceOfTheFirst() {
        let queue = Operations()
        queue.fail("Moving note", "Taken")
        queue.fail("Moving note", "Busy")
        queue.fail("Moving note", "Taken")
        XCTAssertEqual(queue.items.map(\.text), ["Moving note: Busy", "Moving note: Taken"])
    }

    // MARK: Task text

    func testTaskTextIsOneLine() {
        XCTAssertEqual(TaskTextEditor.oneLine("a\nb\r\n\nc"), "a b c")
        XCTAssertEqual(TaskTextEditor.oneLine("plain"), "plain")
    }

    func testLinkQueryIsTheWordsAfterTheBrackets() throws {
        let text = "call [[Ann" as NSString
        let query = try XCTUnwrap(TaskTextEditor.Coordinator.query(in: text, caret: text.length, trigger: "[["))
        XCTAssertEqual(query.text, "Ann")
        XCTAssertEqual(query.range, NSRange(location: 7, length: 3))
        XCTAssertNil(TaskTextEditor.Coordinator.query(in: "[[Ann]] and" as NSString, caret: 11, trigger: "[["), "closed link")
    }

    func testTagQueryNeedsAWordStart() throws {
        let text = "buy milk #sho" as NSString
        XCTAssertEqual(TaskTextEditor.Coordinator.query(in: text, caret: text.length, trigger: "#")?.text, "sho")
        XCTAssertNil(TaskTextEditor.Coordinator.query(in: "a#b" as NSString, caret: 3, trigger: "#"))
    }

    // MARK: Week strip

    func testBrowsingMovesTheShownWeekNotTheSelection() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let selected = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 9)))
        XCTAssertEqual(WeekStrip.shown(selected: selected, browsed: 0, calendar: calendar), selected)
        let next = WeekStrip.shown(selected: selected, browsed: 1, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.day], from: selected, to: next).day, 7)
        // Browsed away, the title names the middle of that week; at home, the selection.
        XCTAssertEqual(WeekStrip.visibleDay(selected: selected, browsed: 0, calendar: calendar), selected)
        let visible = WeekStrip.visibleDay(selected: selected, browsed: 1, calendar: calendar)
        let start = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: next)?.start)
        XCTAssertEqual(calendar.dateComponents([.day], from: start, to: visible).day, 3)
    }

    // MARK: Type icon and builds on

    func testIconAndParentsRoundTripWithoutTouchingTheRest() throws {
        let text = "---\nkore: tag\nicon: \"🚀\"\nextends: [Person]\nproperties: []\n---\nBody\n"
        var d = TypeDefinition.read(tag: "lead", text: text)
        XCTAssertEqual(d.icon, "🚀")
        XCTAssertEqual(d.parents, ["person"])
        // Nothing changed: the file's own spelling stays.
        XCTAssertTrue(try d.written(over: text).contains("icon: \"🚀\"\nextends: [Person]"))
        d.icon = "icon:users"
        d.parents = ["person", "company"]
        let out = try d.written(over: text)
        let read = TypeDefinition.read(tag: "lead", text: out)
        XCTAssertEqual(read.icon, "icon:users")
        XCTAssertEqual(read.parents, ["person", "company"])
        XCTAssertTrue(out.hasSuffix("Body\n"))
        d.icon = nil
        d.parents = []
        let cleared = try d.written(over: out)
        XCTAssertFalse(cleared.contains("icon:"))
        XCTAssertFalse(cleared.contains("extends:"))
    }

    func testParentCandidatesLeaveOutLoops() {
        let builds = ["lead": ["person"], "vip": ["lead"], "company": []]
        let types = ["person", "lead", "vip", "company"]
        // Person builds on nothing: lead and vip build on it, so they would close a loop.
        XCTAssertEqual(TypeDefinition.parentCandidates(own: "person", types: types, builds: builds), ["company"])
        XCTAssertEqual(TypeDefinition.parentCandidates(own: "vip", types: types, builds: builds), ["person", "lead", "company"])
    }

    func testIconPickerSearch() {
        XCTAssertEqual(TypeIconPicker.symbols(matching: "").count, TagSymbols.all.count)
        let found = TypeIconPicker.symbols(matching: "FOLD").map(\.name)
        XCTAssertTrue(found.contains("folder"), "\(found)")
        XCTAssertTrue(found.allSatisfy { $0.contains("fold") }, "\(found)")
    }

    // MARK: Settings search

    func testSearchFindsControlsInPlace() {
        XCTAssertTrue(SettingsSection.matching("corners").contains(.appearance))
        XCTAssertTrue(SettingsSection.matching("corners").first { $0 == .appearance }?.showsInline == true)
        XCTAssertTrue(SettingsSection.matching("youtube").contains(.links))
        XCTAssertFalse(SettingsSection.matching("youtube").contains(.ai))
        XCTAssertEqual(EditorPrefs.choices.map(\.title), ["Small", "Medium", "Large"])
    }

    func testEverySectionShowsInPlace() {
        XCTAssertTrue(SettingsSection.allCases.allSatisfy(\.showsInline))
    }

    func testDynamicLabelsAreSearchable() {
        XCTAssertFalse(SettingsSection.matching("zorblax").contains(.graph))
        XCTAssertTrue(SettingsSection.matching("zorblax", labels: [.graph: ["Zorblax"]]).contains(.graph))
        XCTAssertTrue(SettingsSection.matching("acme/notes", labels: [.backup: ["acme/notes"]]).contains(.backup))
        XCTAssertTrue(SettingsSection.matching("9.9.9", labels: [.about: ["9.9.9 (1)"]]).contains(.about))
        XCTAssertTrue(SettingsSection.matching("my gateway", labels: [.ai: ["My Gateway"]]).contains(.ai))
    }

    func testSyncShowsOnceWhenBothSectionsMatch() {
        let hits = SettingsSection.matching("github")
        XCTAssertTrue(hits.contains(.status) && hits.contains(.backup))
        let shown = SettingsSection.inline(hits)
        XCTAssertTrue(shown.contains(.status))
        XCTAssertFalse(shown.contains(.backup))
        XCTAssertEqual(SettingsSection.inline([.backup]), [.backup])
    }

    func testRemainingSectionsMatchTheirWords() {
        XCTAssertTrue(SettingsSection.matching("semantic").contains(.search))
        XCTAssertTrue(SettingsSection.matching("by meaning").contains(.search))
        XCTAssertTrue(SettingsSection.matching("week starts on").contains(.dateTime))
        XCTAssertTrue(SettingsSection.matching("remind me").contains(.tasks))
        XCTAssertTrue(SettingsSection.matching("codex").contains(.agents))
        XCTAssertTrue(SettingsSection.matching("episodes").contains(.memory))
        XCTAssertTrue(SettingsSection.matching("calendar").contains(.calendar))
        XCTAssertTrue(SettingsSection.matching("readwise").contains(.connectors))
        XCTAssertTrue(SettingsSection.matching("privacy").contains(.about))
        XCTAssertTrue(SettingsSection.matching("transcription").contains(.audio))
        XCTAssertTrue(SettingsSection.matching("add prompt").contains(.prompts))
    }
}
