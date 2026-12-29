import EventKit
import XCTest

/// Walks Kore Native screen by screen for the overview video
/// (bench/video/kore-native-overview.mp4). One test per section, so each can
/// be recorded on its own; `testPrepare` sets the simulator up first and is
/// never recorded. Every caption change is written with its time to
/// `$KORE_MARKS/<section>.txt`, which bench/video/make-overview.sh turns into
/// the on-screen captions.
///
///     KORE_VAULT=<synthetic vault> KORE_MARKS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/TourTests/test01Daily …
///
/// Never point KORE_VAULT at a real vault: the tour edits, renames and ticks.
final class TourTests: XCTestCase {
    let app = XCUIApplication()
    private var marks: [String] = []
    private var section = ""

    override func setUp() {
        continueAfterFailure = true
    }

    /// The last line of each marks file is where the clip ends.
    override func tearDown() {
        if !section.isEmpty { mark("END") }
    }

    // MARK: Helpers

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func launch(_ name: String) {
        section = name
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreDemoChat", "YES", "-chat.name", "Mario"]
        // Settings turns "Open on folders" on; every other section starts on
        // the plain list and the default text size.
        if name != "07-settings" { app.launchArguments += ["-list.openOnFolders", "NO", "-editor.textSize", "17"] }
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.5)
    }

    /// A caption from now on.
    private func mark(_ text: String) {
        marks.append(String(format: "%.3f\t%@", Date().timeIntervalSince1970, text))
        guard let dir = env["KORE_MARKS"] else { return }
        try? marks.joined(separator: "\n").write(toFile: "\(dir)/\(section).txt", atomically: true, encoding: .utf8)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func drag(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, hold: Double = 0.05, velocity: XCUIGestureVelocity = .default) {
        pt(x1, y1).press(forDuration: hold, thenDragTo: pt(x2, y2), withVelocity: velocity, thenHoldForDuration: 0.1)
    }

    /// Types like a person, so the words can be read as they land.
    private func type(_ text: String) {
        for ch in text { app.typeText(String(ch)); p(0.03) }
    }

    private func tapIfThere(_ element: XCUIElement, wait: Double = 2) {
        if element.waitForExistence(timeout: wait) { element.tap() }
    }

    /// The copy on screen: the day pager keeps its neighbours alive off to the sides.
    private func onScreen(_ query: XCUIElementQuery, _ label: String) -> XCUIElement? {
        let width = app.frame.width
        return query.matching(identifier: label).allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }
    }

    private func swipeBack() { drag(2, 420, 330, 420, velocity: .fast) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_MARKS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag).png"))
    }

    private func dayLabel(_ offset: Int) -> String {
        let day = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEEE, d MMMM yyyy"
        return f.string(from: day)
    }

    // MARK: Setup (not recorded)

    /// Two meetings today and one tomorrow in the simulator's calendar, and
    /// a placeholder Anthropic key so the model sheet shows the effort
    /// control. The demo engine answers every chat: no request leaves.
    func testPrepare() throws {
        let store = EKEventStore()
        let done = expectation(description: "calendar")
        store.requestFullAccessToEvents { _, _ in done.fulfill() }
        wait(for: [done], timeout: 10)
        if let calendar = store.defaultCalendarForNewEvents {
            let today = Calendar.current.startOfDay(for: .now)
            let existing = store.events(matching: store.predicateForEvents(withStart: today, end: today.addingTimeInterval(86400 * 2), calendars: nil))
            for (title, dayOffset, hour, minutes) in [("Standup con il team", 0, 10, 30), ("Call con Giulia", 0, 16, 60), ("Demo Project Atlas", 1, 11, 45)]
            where !existing.contains(where: { $0.title == title }) {
                let event = EKEvent(eventStore: store)
                event.title = title
                event.calendar = calendar
                event.startDate = today.addingTimeInterval(Double(dayOffset) * 86400 + Double(hour) * 3600)
                event.endDate = event.startDate.addingTimeInterval(Double(minutes) * 60)
                try store.save(event, span: .thisEvent)
            }
        }

        launch("prepare")
        // Calendar access the way a person gives it: the system asks once.
        p(1)
        if let ask = onScreen(app.buttons, "Show today's events") {
            ask.tap()
            p(2.5)
            shot("prepare-alert")
            let monitor = addUIInterruptionMonitor(withDescription: "calendar") { alert in
                let allow = alert.buttons["Allow Full Access"].firstMatch
                guard allow.exists else { return false }
                allow.tap()
                return true
            }
            // The monitor runs on the next interaction with the app.
            app.swipeUp(velocity: .slow)
            p(1)
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allow = springboard.buttons["Allow Full Access"].firstMatch
            if allow.exists { allow.tap() }
            removeUIInterruptionMonitor(monitor)
            p(2)
            shot("prepare-calendar")
        }
        app.buttons["Chat"].firstMatch.tap()
        p(2)
        let model = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Model:'")).firstMatch
        model.tap()
        p(1.5)
        let field = app.secureTextFields.firstMatch
        if field.waitForExistence(timeout: 2) {
            field.tap()
            app.typeText("sk-ant-demo-placeholder")
            app.buttons["Save"].tap()
            p(1)
        }
        shot("prepare")
    }

    // MARK: 1. Daily

    func test01Daily() {
        launch("01-daily")
        mark("Daily: la nota di oggi")
        p(3)
        mark("Le riunioni di oggi dal calendario")
        p(1.5)
        if let standup = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Standup con il team'")).allElementsBoundByIndex.first(where: { $0.frame.minX >= 0 && $0.frame.minX < 402 }) {
            standup.tap()
            p(1.8)
            shot("01-dialog")
            tapIfThere(app.buttons["Add to daily note"])
            p(2.5)
            shot("01-meeting")
            pt(37, 82).tap()  // the round back button
            p(2)
        }
        mark("Scorri tra i giorni")
        drag(360, 200, 60, 200, velocity: .fast)  // off the text: on a block it selects
        p(1.8)
        drag(40, 640, 360, 640, velocity: .fast)
        p(1.2)
        drag(40, 640, 360, 640, velocity: .fast)
        p(1.8)
        drag(360, 200, 60, 200, velocity: .fast)  // off the text: on a block it selects
        p(1.5)
        shot("01-swiped")
        mark("Tocca un giorno della settimana")
        app.buttons[dayLabel(-3)].firstMatch.tap()
        p(2.2)
        tapIfThere(app.buttons["Back to today"])
        p(2)
        shot("01-before-tick")
        mark("Spunta un'attività")
        pt(32, 400).tap()
        p(1.6)
        pt(32, 346).tap()
        p(2.2)
        shot("01-after-tick")
    }

    // MARK: 2. Editor

    func test02Editor() {
        launch("02-editor")
        app.buttons["Notes"].firstMatch.tap()
        app.named("All notes").tap()
        p(1)
        app.buttons["Project Atlas"].firstMatch.tap()
        mark("Editor: Markdown dal vivo")
        p(2.5)
        mark("Tocca un [[link]]: apre la nota")
        pt(320, 384).tap()
        p(2.5)
        swipeBack()
        p(1.8)
        mark("Tieni premuto e trascina un blocco")
        pt(200, 356).press(forDuration: 0.7, thenDragTo: pt(200, 402), withVelocity: .slow, thenHoldForDuration: 0.5)
        p(2)
        shot("02-dragged")
        mark("Scrivi: liste che continuano da sole")
        pt(385, 513).tap()
        p(1)
        type("\nSync with Kore Cloud")
        p(0.6)
        type("\n\n")
        p(0.6)
        mark("Menu / : titolo, attività, citazione, foto")
        type("/")
        p(1.6)
        shot("02-slash")
        tapIfThere(app.descendants(matching: .any)["slash.heading2"].firstMatch)
        p(0.4)
        type("Prossimi passi\n")
        type("/task")
        p(1.2)
        tapIfThere(app.descendants(matching: .any)["slash.todo"].firstMatch)
        type("Preparare la demo per venerdì\n\n")
        type("/")
        p(1)
        tapIfThere(app.descendants(matching: .any)["slash.quote"].firstMatch)
        type("Meno feature, più risultati.\n\n")
        type("/")
        p(1)
        tapIfThere(app.descendants(matching: .any)["slash.image"].firstMatch)
        p(6)
        shot("02-picker")
        if env["KORE_DEBUG"] != nil { print("TREE-PICKER\n" + app.debugDescription) }
        let photo = app.images.matching(identifier: "PXGGridLayout-Info").element(boundBy: 0)
        if photo.waitForExistence(timeout: 3) { photo.tap() }
        p(1)
        shot("02-picked")
        tapIfThere(app.buttons["Add"].firstMatch, wait: 1)
        p(3)
        tapIfThere(app.buttons["Hide keyboard"], wait: 1)
        p(2)
        shot("02-after-image")
        mark("Menu ••• della nota: rinomina, sposta, elimina")
        app.buttons["Note actions"].firstMatch.tap()
        p(2)
        shot("02-menu")
        tapIfThere(app.buttons["Rename…"])
        p(2.2)
        tapIfThere(app.buttons["Cancel"])
        p(1)
        app.buttons["Note actions"].firstMatch.tap()
        p(1)
        tapIfThere(app.buttons["Move to…"])
        p(2.2)
        shot("02-move")
        drag(200, 300, 200, 860, velocity: .fast)
        p(1.5)
    }

    // MARK: 3. All notes

    func test03Notes() {
        launch("03-notes")
        app.buttons["Notes"].firstMatch.tap()
        app.named("All notes").tap()
        mark("Tutte le note")
        p(2)
        mark("Cerca: parole e significato")
        let field = app.textFields["Search anything…"].firstMatch
        field.tap()
        p(1)
        for ch in "riunione" { field.typeText(String(ch)); p(0.03) }
        p(3.5)
        shot("03-search")
        app.typeText("\n")
        p(1)
        tapIfThere(app.buttons["Clear search"])
        p(1)
        mark("Filtri")
        tapIfThere(app.buttons["Pinned"])
        p(2)
        tapIfThere(app.buttons["Pinned"])
        p(1)
        tapIfThere(app.buttons["File type"])
        p(1.5)
        shot("03-filetype")
        let pdf = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'PDF'")).firstMatch
        if pdf.waitForExistence(timeout: 1.5) {
            pdf.tap()
            p(2)
            shot("03-pdf")
            tapIfThere(app.buttons["Reset"], wait: 1)
            p(1)
        } else {
            app.tap()
        }
        mark("Lista o schede")
        for layout in ["Cards", "List"] {
            app.buttons["View and filters"].firstMatch.tap()
            p(1.2)
            app.buttons[layout].firstMatch.tap()
            p(0.6)
            app.buttons["Done"].firstMatch.tap()
            p(2)
        }
        mark("Scorri una nota: azioni rapide")
        // Row positions on the List layout of the synthetic vault, in points.
        drag(360, 360, 110, 360, velocity: .slow)
        p(2.2)
        shot("03-swipe")
        drag(110, 360, 380, 360, velocity: .slow)
        p(1)
        mark("Tieni premuto: anteprima")
        pt(150, 562).press(forDuration: 1.2)
        p(2.8)
        shot("03-preview")
        pt(200, 70).tap()
        p(1.2)
        mark("Cartelle")
        tapIfThere(app.buttons["Folders"])
        p(2)
        let projects = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Projects'")).firstMatch
        if projects.waitForExistence(timeout: 2) { projects.tap() }
        p(2.5)
        shot("03-folder")
        mark("Indietro con lo swipe")
        swipeBack()
        p(2)
    }

    // MARK: 4. Tasks

    func test04Tasks() {
        launch("04-tasks")
        app.buttons["Tasks"].firstMatch.tap()
        mark("Attività: tutte quelle delle note")
        p(2)
        tapIfThere(app.buttons["Upcoming"])
        p(2)
        tapIfThere(app.buttons["Inbox"])
        p(2)
        tapIfThere(app.buttons["Today"])
        p(1.5)
        mark("Spunta e annulla")
        app.buttons["Mark as done"].firstMatch.tap()
        p(1.6)
        shot("04-toast")
        tapIfThere(app.buttons["Undo"])
        p(2)
        mark("Modifica: data e priorità")
        app.staticTexts["Book the dentist"].firstMatch.press(forDuration: 1.0)
        p(1.5)
        tapIfThere(app.buttons["Edit"])
        p(1.8)
        tapIfThere(app.buttons["Tomorrow"])
        p(1)
        tapIfThere(app.buttons["High priority"])
        p(1.5)
        shot("04-edit")
        tapIfThere(app.buttons["Save"].firstMatch)
        p(2.5)
    }

    // MARK: 5. Chat

    func test05Chat() {
        launch("05-chat")
        mark("Chat con le tue note")
        app.buttons["Chat"].firstMatch.tap()
        p(3)
        mark("Menu +: foto, fotocamera, note")
        tapIfThere(app.buttons["Add"])
        p(2.8)
        shot("05-plus")
        tapIfThere(app.buttons["Close add menu"])
        p(1)
        mark("Scegli modello ed effort")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Model:'")).firstMatch.tap()
        p(1.8)
        tapIfThere(app.buttons["High effort"].firstMatch, wait: 1)
        p(1)
        shot("05-model")
        tapIfThere(app.buttons.matching(NSPredicate(format: "identifier ENDSWITH 'claude-sonnet-5-6'")).firstMatch, wait: 1)
        p(1.2)
        mark("Chiedi: risponde dalle tue note")
        pt(150, 757).tap()
        p(0.6)
        type("Cosa ho oggi?")
        p(0.6)
        app.buttons["Send"].firstMatch.tap()
        p(2.4)
        shot("05-thinking")
        p(5.5)
        shot("05-reply")
        mark("Le chat recenti e Made with AI")
        app.buttons["Chats"].firstMatch.tap()
        p(2.2)
        tapIfThere(app.buttons["Made with AI"].firstMatch)
        p(2.8)
        shot("05-made")
        tapIfThere(app.buttons["Close"].firstMatch)
        p(1)
        pt(385, 450).tap()
        p(1)
        app.buttons["Close"].firstMatch.tap()
        p(1.5)
    }

    // MARK: 6. Tab bar

    func test06TabBar() {
        launch("06-tabbar")
        mark("Tieni premuta una tab: i recenti")
        app.buttons["Daily"].firstMatch.press(forDuration: 1.0)
        p(2)
        shot("06-daily-menu")
        tapIfThere(app.buttons["Yesterday"].firstMatch)
        p(2.2)
        app.buttons["Notes"].firstMatch.press(forDuration: 1.0)
        p(2)
        shot("06-notes-menu")
        tapIfThere(app.buttons["Project Atlas"].firstMatch)
        p(2.2)
        app.buttons["Chat"].firstMatch.press(forDuration: 1.0)
        p(2)
        shot("06-chat-menu")
        app.collectionViews.buttons.firstMatch.tap()
        p(3)
        app.buttons["Close"].firstMatch.tap()
        p(1.2)
        mark("Nuovo: daily, attività, nota, voce")
        app.openCapture("daily")
        p(2)
        shot("06-new")
        tapIfThere(app.buttons["Note"].firstMatch)
        p(1.5)
        type("Idee per Natale\nRegali per la famiglia")
        p(2)
    }

    // MARK: 7. Settings

    func test07Settings() {
        launch("07-settings")
        mark("Impostazioni")
        app.openSettings()
        p(2)
        mark("Dimensione del testo")
        let sizes = app.segmentedControls.firstMatch.buttons
        if sizes.count >= 4 {
            sizes.element(boundBy: 3).tap()
            p(1.5)
            sizes.element(boundBy: 2).tap()
            p(1.2)
            sizes.element(boundBy: 1).tap()
            p(1.2)
        }
        mark("Apri sulle cartelle")
        app.switches["Open on folders"].switches.firstMatch.tap()
        p(1.8)
        mark("Kore Cloud: abbina il Mac")
        let sync = app.navigationBars["Sync"]
        for _ in 0..<3 where !sync.exists {
            let row = app.buttons["Kore Cloud"].firstMatch
            if row.isHittable { row.tap() } else { pt(200, 395).tap() }
            _ = sync.waitForExistence(timeout: 2)
        }
        p(2.5)
        shot("07-cloud")
        sync.buttons.firstMatch.tap()
        p(1)
        mark("Info")
        app.swipeUp()
        p(2.2)
        shot("07-about")
        for _ in 0..<4 where !app.buttons["Settings"].firstMatch.isHittable { app.navigationBars.buttons.firstMatch.tap(); Thread.sleep(forTimeInterval: 0.8) }
        p(1)
        mark("La seconda tab ora apre le cartelle")
        app.buttons["Folders"].firstMatch.tap()
        p(2.5)
    }

    // MARK: 8. Share sheet and Spotlight

    func test08Share() {
        section = "08-share"
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCUIDevice.shared.system.open(URL(string: "https://example.com")!)
        p(5)
        mark("Condividi da Safari in Kore")
        safari.buttons["MoreMenuButton"].firstMatch.tap()
        p(1.5)
        let share = safari.buttons["Share"].firstMatch
        if share.waitForExistence(timeout: 5) { share.tap() }
        p(2.5)
        shot("08-sheet")
        // The share sheet is a remote view: tap the Kore Native icon by position.
        safari.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 333, dy: 657)).tap()
        p(3)
        safari.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: 246)).tap()
        p(1)
        for ch in "Da leggere stasera" { safari.typeText(String(ch)); p(0.03) }
        p(1.2)
        shot("08-extension")
        mark("Salvato nella nota di oggi")
        let save = safari.buttons["Save"].firstMatch
        if save.waitForExistence(timeout: 3) { save.tap() }
        p(2.5)
        shot("08-saved")
    }

    // MARK: 10. Dark mode

    func test10Dark() {
        launch("10-dark")
        mark("Tema scuro")
        p(2.5)
        app.buttons["Notes"].firstMatch.tap()
        app.named("All notes").tap()
        p(1.2)
        app.buttons["Project Atlas"].firstMatch.tap()
        p(2.5)
        app.buttons["Chat"].firstMatch.tap()
        p(2)
        pt(150, 757).tap()
        p(0.6)
        type("Riassumi la settimana")
        app.buttons["Send"].firstMatch.tap()
        p(12)
        shot("10-dark-chat")
    }
}
