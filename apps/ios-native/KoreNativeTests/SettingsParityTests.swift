import XCTest
@testable import Kore_Native

/// Note templates on disk (create, rename, delete) and the Date & time,
/// Tasks and Automations settings in Kore's own format.
final class TemplateFilesTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("templates-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func read(_ path: String) throws -> String { try String(contentsOf: vault.url(for: path), encoding: .utf8) }

    func testCreateWritesSlugFileWithTitleFrontmatterAndMakesTheFolder() throws {
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("templates").path))
        let path = try NoteTemplates.create(named: "  Weekly Plan!  ", in: vault)
        XCTAssertEqual(path, "templates/weekly-plan.md")
        XCTAssertEqual(try read(path), "---\ntitle: Weekly Plan!\n---\n")
        XCTAssertEqual(NoteTemplates.list(in: vault).map(\.title), ["Weekly Plan!"])
        // The name is metadata: inserting it adds no heading.
        XCTAssertEqual(NoteTemplates.body(try read(path)), "")
    }

    func testCreateWithATakenNameGetsADashSuffix() throws {
        XCTAssertEqual(try NoteTemplates.create(named: "Meeting", in: vault), "templates/meeting.md")
        XCTAssertEqual(try NoteTemplates.create(named: "Meeting", in: vault), "templates/meeting-2.md")
        XCTAssertEqual(try NoteTemplates.create(named: "meeting", in: vault), "templates/meeting-3.md")
    }

    func testCreateRefusesAnEmptyName() {
        XCTAssertThrowsError(try NoteTemplates.create(named: "   ", in: vault))
    }

    func testRenameMovesTheFileAndRewritesTheFrontmatterTitle() throws {
        let path = try NoteTemplates.create(named: "Meeting", in: vault)
        let renamed = try NoteTemplates.rename(path, to: "Standup", in: vault)
        XCTAssertEqual(renamed, "templates/standup.md")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: path).path))
        XCTAssertEqual(try read(renamed), "---\ntitle: Standup\n---\n")
    }

    func testRenameRewritesTheLeadingHeadingThatNamesIt() throws {
        try FileManager.default.createDirectory(at: vault.url(for: "templates"), withIntermediateDirectories: true)
        try "# Meeting\n\n## Agenda\n".write(to: vault.url(for: "templates/meeting.md"), atomically: true, encoding: .utf8)
        let renamed = try NoteTemplates.rename("templates/meeting.md", to: "Standup", in: vault)
        XCTAssertEqual(try read(renamed), "# Standup\n\n## Agenda\n")
    }

    func testRenameOfAFilenameOnlyTemplateMovesTheFileAndAuthorsNoTitle() throws {
        try FileManager.default.createDirectory(at: vault.url(for: "templates"), withIntermediateDirectories: true)
        try "Some body\n".write(to: vault.url(for: "templates/plain.md"), atomically: true, encoding: .utf8)
        let renamed = try NoteTemplates.rename("templates/plain.md", to: "Fancy", in: vault)
        XCTAssertEqual(renamed, "templates/fancy.md")
        XCTAssertEqual(try read(renamed), "Some body\n")
    }

    func testRenameToTheSameSlugKeepsThePathAndOnlyRetitles() throws {
        let path = try NoteTemplates.create(named: "Meeting", in: vault)
        XCTAssertEqual(try NoteTemplates.rename(path, to: "MEETING", in: vault), path)
        XCTAssertEqual(try read(path), "---\ntitle: MEETING\n---\n")
    }

    func testRenameOntoATakenNameGetsASuffix() throws {
        _ = try NoteTemplates.create(named: "Standup", in: vault)
        let path = try NoteTemplates.create(named: "Meeting", in: vault)
        XCTAssertEqual(try NoteTemplates.rename(path, to: "Standup", in: vault), "templates/standup-2.md")
    }

    func testDeleteMovesTheFileToTheVaultTrash() throws {
        let path = try NoteTemplates.create(named: "Meeting", in: vault)
        let trashed = try NoteTemplates.trash(path, in: vault)
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: path).path))
        XCTAssertEqual(trashed, ".trash/meeting.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.url(for: trashed).path))
        XCTAssertEqual(NoteTemplates.list(in: vault), [])
    }

    func testTheTemplatesFolderFollowsTheVaultsObsidianSetting() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        try #"{"folder":"Models"}"#.write(to: root.appendingPathComponent(".obsidian/templates.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try NoteTemplates.create(named: "Idea", in: vault), "Models/idea.md")
    }
}

final class DateTimeSettingsTests: XCTestCase {
    private var suite: UserDefaults!
    private var saved: UserDefaults!

    override func setUp() {
        saved = DatePrefs.defaults
        suite = UserDefaults(suiteName: "date-prefs-\(UUID().uuidString)")
        DatePrefs.defaults = suite
    }

    override func tearDown() {
        DatePrefs.defaults = saved
    }

    private let day = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 9, hour: 20, minute: 22))!

    func testDefaultsAreKoresDefaults() {
        XCTAssertEqual(DatePrefs.dateFormat, .mdy)
        XCTAssertEqual(DatePrefs.timeFormat, .h12)
        XCTAssertEqual(DatePrefs.weekStart, .monday)
        XCTAssertFalse(DatePrefs.taskReminders)
    }

    func testWritesTheSettingsDocumentsKeysAndValues() {
        DatePrefs.dateFormat = .dmy
        DatePrefs.timeFormat = .h24
        DatePrefs.weekStart = .saturday
        DatePrefs.taskReminders = true
        XCTAssertEqual(suite.string(forKey: "dateFormat"), "dmy")
        XCTAssertEqual(suite.string(forKey: "timeFormat"), "24h")
        XCTAssertEqual(suite.string(forKey: "weekStartDay"), "saturday")
        XCTAssertEqual(suite.object(forKey: "taskReminders") as? Bool, true)
    }

    func testReadsTheSettingsDocumentsValuesAndFallsBackOnNonsense() {
        suite.set("iso", forKey: "dateFormat")
        suite.set("24h", forKey: "timeFormat")
        suite.set("sunday", forKey: "weekStartDay")
        XCTAssertEqual(DatePrefs.dateFormat, .iso)
        XCTAssertEqual(DatePrefs.timeFormat, .h24)
        XCTAssertEqual(DatePrefs.weekStart, .sunday)
        suite.set("us", forKey: "dateFormat")
        suite.set("military", forKey: "timeFormat")
        suite.set("friday", forKey: "weekStartDay")
        XCTAssertEqual(DatePrefs.dateFormat, .mdy)
        XCTAssertEqual(DatePrefs.timeFormat, .h12)
        XCTAssertEqual(DatePrefs.weekStart, .monday)
    }

    func testDateLabelsAsDatesTs() {
        XCTAssertEqual(DatePrefs.dayLabel(day, .mdy), "Tue, June 9th, 2026")
        XCTAssertEqual(DatePrefs.dayLabel(day, .dmy), "Tue, 9th June, 2026")
        XCTAssertEqual(DatePrefs.dayLabel(day, .iso), "2026-06-09")
        XCTAssertEqual(DatePrefs.fullDate(day, .mdy), "June 9th, 2026")
        XCTAssertEqual(DatePrefs.fullDate(day, .dmy), "9th June, 2026")
        XCTAssertEqual(DatePrefs.mobileDayTitle(day, .mdy), "Tuesday, June 9")
        XCTAssertEqual(DatePrefs.mobileDayTitle(day, .dmy), "Tuesday 9 June")
        XCTAssertEqual(DatePrefs.mobileDayTitle(day, .iso), "2026-06-09")
        XCTAssertEqual(DatePrefs.weekdayShortDate(day, .mdy), "Tue, Jun 9")
        XCTAssertEqual(DatePrefs.weekdayShortDate(day, .dmy), "Tue 9 Jun")
    }

    func testShortDateGainsTheYearAwayFromTheCurrentOne() {
        XCTAssertEqual(DatePrefs.shortDate(day, now: day, .mdy), "Jun 9")
        XCTAssertEqual(DatePrefs.shortDate(day, now: day, .dmy), "9 Jun")
        let later = Calendar.current.date(byAdding: .year, value: 1, to: day)!
        XCTAssertEqual(DatePrefs.shortDate(day, now: later, .mdy), "Jun 9, 2026")
        XCTAssertEqual(DatePrefs.shortDate(day, now: later, .dmy), "9 Jun 2026")
        XCTAssertEqual(DatePrefs.shortDate(day, now: later, .iso), "2026-06-09")
    }

    func testTimeFollowsTheSetting() {
        XCTAssertEqual(DatePrefs.time(day, .h12), "8:22pm")
        XCTAssertEqual(DatePrefs.time(day, .h24), "20:22")
        DatePrefs.timeFormat = .h24
        XCTAssertEqual(DatePrefs.time(day), "20:22")
        DatePrefs.timeFormat = .h12
        XCTAssertEqual(DatePrefs.time(day), "8:22pm")
    }

    func testRecencyIsTheTimeTodayThenYesterdayWeekdayAndDate() {
        let now = day
        let ago = { (days: Int) in Calendar.current.date(byAdding: .day, value: -days, to: now)! }
        XCTAssertEqual(DatePrefs.recency(now, now: now), "8:22pm")
        XCTAssertEqual(DatePrefs.recency(ago(1), now: now), "Yesterday")
        XCTAssertEqual(DatePrefs.recency(ago(3), now: now), "Sat")
        XCTAssertEqual(DatePrefs.recency(ago(10), now: now), "May 30")
        XCTAssertEqual(DatePrefs.dateTime(now, now: now), "Jun 9, 8:22pm")
    }

    func testWeekStartSetsTheCalendarsFirstWeekday() {
        for (start, weekday) in [(DatePrefs.WeekStart.sunday, 1), (.monday, 2), (.saturday, 7)] {
            DatePrefs.weekStart = start
            XCTAssertEqual(DatePrefs.calendar.firstWeekday, weekday)
        }
    }

    func testMonthGridStartsOnTheChosenDay() {
        let weekday = { (date: Date) in Calendar.current.component(.weekday, from: date) }
        DatePrefs.weekStart = .saturday
        XCTAssertEqual(weekday(MonthGrid.weeks(of: day).first!.first!), 7)
        DatePrefs.weekStart = .sunday
        XCTAssertEqual(weekday(MonthGrid.weeks(of: day).first!.first!), 1)
        DatePrefs.weekStart = .monday
        XCTAssertEqual(weekday(MonthGrid.weeks(of: day).first!.first!), 2)
    }

    func testTheDateFormatReachesTheTemplateDate() {
        DatePrefs.dateFormat = .dmy
        XCTAssertEqual(NoteTemplates.dayLabel(day), "Tue, 9th June, 2026")
        DatePrefs.timeFormat = .h24
        XCTAssertEqual(DatePrefs.time(day), "20:22")
    }

    func testTaskRemindersFollowTheSetting() {
        XCTAssertFalse(TaskReminders.enabled())
        DatePrefs.taskReminders = true
        XCTAssertTrue(TaskReminders.enabled())
    }
}

final class AutomationsSettingsTests: XCTestCase {
    private var saved: UserDefaults!
    private var suite: UserDefaults!

    override func setUp() {
        saved = AgentRoutineStore.defaults
        suite = UserDefaults(suiteName: "routines-\(UUID().uuidString)")
        AgentRoutineStore.defaults = suite
    }

    override func tearDown() { AgentRoutineStore.defaults = saved }

    func testRoutinesRoundTripInKoresDocumentShape() throws {
        let routine = AgentRoutine.instantiate(AgentRoutine.memoryCurator, graphRoot: "/vault", now: Date(timeIntervalSince1970: 1_800_000_000))
        AgentRoutineStore.save([routine])
        XCTAssertEqual(AgentRoutineStore.load(), [routine])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(suite.data(forKey: "agentRoutines"))) as? [[String: Any]]).first
        XCTAssertEqual(Set(json?.keys ?? [:].keys), ["id", "graphRoot", "name", "agentSlug", "prompt", "script", "schedule", "enabled", "lastRunMs", "lastChangedPaths", "runs", "consecutiveFailures", "retryAtMs", "retryContext"])
        XCTAssertEqual(json?["schedule"] as? [String: AnyHashable], ["kind": "weekly", "weekday": 0, "time": "18:00"])
        XCTAssertEqual(json?["lastRunMs"] as? Double, 1_800_000_000_000)
        XCTAssertTrue(json?["agentSlug"] is NSNull)
    }

    func testReadsAnEntryTheMacWroteAndDropsTheMalformedOnes() {
        let document = """
        [{"id":"a","graphRoot":"/v","name":"Brief","agentSlug":null,"prompt":"Do it","script":"git log","schedule":{"kind":"daily","time":"08:00"},"enabled":true,"lastRunMs":1,"lastChangedPaths":["a.md"],"runs":[{"startedMs":2,"status":"ok","error":null,"changedPaths":[]}],"consecutiveFailures":1,"retryAtMs":null,"retryContext":null},
         {"id":"b","name":"Books","prompt":"p","schedule":{"kind":"event","event":"row-updated","tag":"books"}},
         {"id":"c","name":"Bad time","prompt":"p","schedule":{"kind":"daily","time":"25:00"}},
         {"id":"d","name":"","prompt":"p","schedule":{"kind":"daily","time":"08:00"}},
         "nonsense"]
        """
        suite.set(Data(document.utf8), forKey: "agentRoutines")
        let routines = AgentRoutineStore.load()
        XCTAssertEqual(routines.map(\.id), ["a", "b"])
        XCTAssertEqual(routines[0].script, "git log")
        XCTAssertEqual(routines[0].runs.first?.status, "ok")
        XCTAssertEqual(routines[1].schedule, .event(event: .rowUpdated, tag: "books"))
        // The schema's catch defaults.
        XCTAssertTrue(routines[1].enabled)
        XCTAssertNil(routines[1].graphRoot)
        XCTAssertEqual(routines[1].consecutiveFailures, 0)
    }

    func testScheduleLabels() {
        let make = { (schedule: AgentRoutine.Schedule) in AgentRoutine.make(name: "x", prompt: "y", agentSlug: nil, script: nil, schedule: schedule, graphRoot: nil) }
        XCTAssertEqual(make(.daily(time: "08:00")).scheduleLabel, "Daily at 08:00")
        XCTAssertEqual(make(.weekly(weekday: 0, time: "18:00")).scheduleLabel, "Sundays at 18:00")
        XCTAssertEqual(make(.event(event: .rowCreated, tag: "books")).scheduleLabel, "When a #books row is created")
        XCTAssertEqual(make(.event(event: .rowUpdated, tag: "books")).scheduleLabel, "When a #books row is updated")
    }

    func testTheDraftBuildsAndEditsRoutines() throws {
        var draft = RoutineDraft()
        XCTAssertFalse(draft.valid)
        draft.name = " Morning brief "
        draft.prompt = "Summarise"
        XCTAssertTrue(draft.valid)
        let made = try XCTUnwrap(draft.routine(graphRoot: "/v"))
        XCTAssertEqual(made.name, "Morning brief")
        XCTAssertEqual(made.schedule, .daily(time: "08:00"))
        XCTAssertEqual(made.graphRoot, "/v")
        XCTAssertTrue(made.enabled)
        var edit = RoutineDraft(editing: made)
        edit.kind = .event
        XCTAssertFalse(edit.valid, "an event schedule needs a type")
        edit.tag = "books"
        var done = made
        done.lastRunMs = 5
        done.runs = [.init(startedMs: 5, status: "ok", error: nil, changedPaths: [])]
        edit = RoutineDraft(editing: done)
        edit.name = "Renamed"
        let saved = try XCTUnwrap(edit.routine(graphRoot: "/v"))
        XCTAssertEqual(saved.id, made.id)
        XCTAssertEqual(saved.name, "Renamed")
        XCTAssertEqual(saved.runs.count, 1, "the run history rides along")
    }

    func testLastRunLabel() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var routine = AgentRoutine.make(name: "x", prompt: "y", agentSlug: nil, script: nil, schedule: .daily(time: "08:00"), graphRoot: nil, now: now)
        XCTAssertEqual(routine.lastRunLabel(now: now), "ran today")
        routine.lastRunMs = nil
        XCTAssertEqual(routine.lastRunLabel(now: now), "never run")
        routine.lastRunMs = (now.timeIntervalSince1970 - 86_400 * 1.5) * 1000
        XCTAssertEqual(routine.lastRunLabel(now: now), "ran yesterday")
        routine.lastRunMs = (now.timeIntervalSince1970 - 86_400 * 4.5) * 1000
        XCTAssertEqual(routine.lastRunLabel(now: now), "ran 4 days ago")
    }
}

final class ObsidianImportPlanTests: XCTestCase {
    func testMovesDailiesAttachmentsAndTemplatesAndKeepsTheRest() {
        let mapping = ObsidianImportMapping(daily: ("Journal", "YYYY-MM-DD"), attachments: "files", templates: "Tpl")
        let plan = ObsidianImport.plan(mapping, paths: ["Journal/2026-06-09.md", "Journal/notes.md", "files/pic.png", "files/sub/doc.pdf", "Tpl/meeting.md", "Ideas.md"])
        XCTAssertEqual(plan.moves, [
            .init(from: "Journal/2026-06-09.md", to: "daily/2026-06-09.md", kind: .daily),
            .init(from: "Tpl/meeting.md", to: "templates/meeting.md", kind: .template),
            .init(from: "files/pic.png", to: "assets/pic.png", kind: .attachment),
            .init(from: "files/sub/doc.pdf", to: "assets/sub/doc.pdf", kind: .attachment),
        ].sorted { $0.from < $1.from })
        XCTAssertTrue(plan.conflicts.isEmpty)
        XCTAssertEqual(ObsidianImport.lines(plan, mapping), [
            "1 daily note moves from Journal/YYYY-MM-DD to daily/YYYY-MM-DD.",
            "2 attachments move from files to assets/.",
            "1 template moves from Tpl to templates/.",
        ])
    }

    func testADestinationHeldByAFileThatStaysIsAConflict() {
        let mapping = ObsidianImportMapping(daily: nil, attachments: "files", templates: nil)
        let plan = ObsidianImport.plan(mapping, paths: ["files/pic.png", "assets/PIC.png"])
        XCTAssertTrue(plan.moves.isEmpty)
        XCTAssertEqual(plan.conflicts.map(\.reason), [.occupied])
    }

    func testTwoMovesOntoOnePathKeepTheFirst() {
        let mapping = ObsidianImportMapping(daily: nil, attachments: "files", templates: nil)
        let plan = ObsidianImport.plan(mapping, paths: ["files/pic.png", "files/PIC.png"])
        XCTAssertEqual(plan.moves.map(\.from), ["files/PIC.png"])
        XCTAssertEqual(plan.conflicts.map(\.move.from), ["files/pic.png"], "it stays where it is")
        XCTAssertEqual(plan.conflicts.map(\.reason), [.duplicate])
    }

    func testAFileNamedAlmostLikeADayIsNotADaily() {
        let mapping = ObsidianImportMapping(daily: ("a", "YYYY-MM-DD"), attachments: nil, templates: nil)
        let plan = ObsidianImport.plan(mapping, paths: ["a/2026-06-09.md", "a/2026-6-9.md"])
        XCTAssertEqual(plan.moves.map(\.from), ["a/2026-06-09.md"])
        XCTAssertTrue(plan.conflicts.isEmpty)
    }

    func testExcludedFoldersAreLeftOut() {
        let mapping = ObsidianImportMapping(daily: nil, attachments: nil, templates: nil, exclude: ["Archive"])
        let plan = ObsidianImport.plan(mapping, paths: ["Archive/old.md", "Archive/x/y.png", "Keep.md"])
        XCTAssertEqual(plan.excluded, ["Archive/old.md", "Archive/x/y.png"])
        XCTAssertEqual(ObsidianImport.lines(plan, mapping), ["2 files are left out of the conversion."])
    }

    func testAVaultRootRoleNeverSweepsEverything() {
        let mapping = ObsidianImportMapping(daily: nil, attachments: "", templates: "")
        XCTAssertTrue(ObsidianImport.plan(mapping, paths: ["a.md", "b.png"]).moves.isEmpty)
    }

    func testFoldersIncludeAncestors() {
        XCTAssertEqual(ObsidianImport.folders(of: ["a/b/c.md", "d.md", "a/e.png"]), ["a", "a/b"])
    }
}
