import AppKit
import XCTest

/// End-to-end flows on the real app (Mario 2026-12-18: no release without
/// them): the built app, a vault on disk, mouse and keys as a person uses
/// them. CI passes the vault as `TEST_RUNNER_KORE_UITEST_VAULT`.
class KoreFlowTestCase: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// A failed flow leaves its screen in the log, and its elements. XCTest
    /// records its warnings here too, which fail nothing: those only leave their words.
    override func record(_ issue: XCTIssue) {
        guard issue.severity == .error else {
            print("[e2e] warning in \(name): \(issue.compactDescription)")
            return super.record(issue)
        }
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "failed-" + name.filter { $0.isLetter || $0.isNumber }
        screen.lifetime = .keepAlways
        add(screen)
        super.record(issue)
    }

    /// Every flow starts in the same window, its sidebar open: macOS and Kore
    /// keep both as the flow before left them, and one that stopped half way
    /// in a small window took forty others down with it. On GitHub's Macs the
    /// screen is 1024 points wide: a wider window has buttons past its edge,
    /// where no click lands.
    static let knownSize = CGSize(width: min(1280, CGDisplayBounds(CGMainDisplayID()).width), height: 696)
    static let knownWindow = ["-KoreWindowSize", "\(Int(knownSize.width))x\(Int(knownSize.height))", "-kore.mac.sidebar", "YES"]

    /// `extra`: more launch arguments (`-KoreDemoEvents`: three meetings a day).
    /// A size among them stands in place of the known one.
    /// `vault`: the variable that names the vault (ci/seed-flows.py sets them).
    func launch(_ extra: [String] = [], vault name: String = "KORE_UITEST_VAULT", environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = environment
        let vault = ProcessInfo.processInfo.environment[name] ?? ""
        XCTAssertFalse(vault.isEmpty, "\(name) names the test vault")
        // The flows' typed words stay as typed: a Mac with autocorrect on
        // turned the agent's word into another.
        // The person wrote a moment ago: what agents did in the vault before
        // is not news on every flow's daily.
        app.launchArguments = ["-KoreVaultPath", vault, "-ApplePersistenceIgnoreState", "YES",
                               "-kore.agentInk.ownerLast.\(vault)", "\(Int(Date().timeIntervalSince1970 * 1000))",
                               "-NSAutomaticSpellingCorrectionEnabled", "NO", "-NSAutomaticCapitalizationEnabled", "NO"]
        let sized = extra.contains("-KoreWindowSize")
        app.launchArguments += (sized ? Array(Self.knownWindow.suffix(2)) : Self.knownWindow) + extra
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 30), "the window opens")
        for _ in 0..<20 where !sized && abs(window.frame.width - Self.knownSize.width) > 8 { usleep(250_000) }
        answerSystemQuestion(app)
        return app
    }

    /// The test vault, as the app writes it.
    var testVault: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "") }

    /// Waits until the note on disk passes `check` (the app writes, the runner reads).
    func waitForFile(_ rel: String, timeout: TimeInterval = 15, _ check: (String) -> Bool) -> String {
        let end = Date().addingTimeInterval(timeout)
        var text = ""
        repeat {
            text = (try? String(contentsOf: testVault.appendingPathComponent(rel), encoding: .utf8)) ?? ""
            if check(text) { return text }
            usleep(300_000)
        } while Date() < end
        return text
    }

    /// Allows what macOS asks about the app (the microphone, which a sound
    /// card with an input asks for as a video plays). GitHub's Macs come with
    /// it allowed; elsewhere the question stays over the window and hides
    /// what is under it, in every flow after.
    func answerSystemQuestion(_ app: XCUIApplication) {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let hosts = Set(windows.compactMap { window -> String? in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return nil }
            return ["com.apple.UserNotificationCenter", "com.apple.SecurityAgent", "com.apple.coreservices.uiagent"].contains(id) ? id : nil
        })
        for host in hosts {
            let allow = XCUIApplication(bundleIdentifier: host).buttons["Allow"].firstMatch
            guard allow.exists else { continue }
            let words = XCUIApplication(bundleIdentifier: host).staticTexts.allElementsBoundByIndex.map { ($0.value as? String) ?? $0.label }
            print("[e2e] macOS asked, from \(host): allowed \(words)")
            allow.click()
            app.activate()
        }
    }

    func shot(_ app: XCUIApplication, _ name: String) {
        answerSystemQuestion(app)
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        expectWholeLeadingEdges(app, in: name)
    }

    /// Every picture a flow takes is also measured: nothing in an open popover
    /// or Kore dialog starts to the left of it, where it would be cut off.
    private func expectWholeLeadingEdges(_ app: XCUIApplication, in shot: String) {
        guard let tree = try? app.snapshot() else { return print("\(shot): its edges could not be measured") }
        func check(_ item: XCUIElementSnapshot, inside panel: XCUIElementSnapshot?) {
            if let panel, [.staticText, .button, .textField].contains(item.elementType), !item.frame.isEmpty {
                XCTAssertGreaterThanOrEqual(item.frame.minX, panel.frame.minX - 1,
                                            "\(shot): “\(item.label)” \(item.identifier) is cut off on the left")
            }
            let isPanel = item.elementType == .popover || item.identifier == "kore.dialog"
            for child in item.children { check(child, inside: isPanel ? item : panel) }
        }
        check(tree, inside: nil)
    }

    /// How many sampled pixels of `element` stand out from its corner on screen: a
    /// web view can hold its words for accessibility and still paint nothing.
    func inks(in element: XCUIElement) -> Int {
        element.screenshot().image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }.map { inks(in: $0) } ?? 0
    }

    /// The same in a part of the window, measured in parts of its size: the
    /// picture of a page longer than the window holds what lies around it.
    func inks(_ app: XCUIApplication, in part: CGRect) -> Int {
        guard let whole = app.windows.firstMatch.screenshot().image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
        let size = CGAffineTransform(scaleX: CGFloat(whole.width), y: CGFloat(whole.height))
        return whole.cropping(to: part.applying(size).integral).map { inks(in: NSBitmapImageRep(cgImage: $0)) } ?? 0
    }

    private func inks(in map: NSBitmapImageRep) -> Int {
        guard let ground = map.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB) else { return 0 }
        var found = 0
        for x in stride(from: 0, to: map.pixelsWide, by: 3) {
            for y in stride(from: 0, to: map.pixelsHigh, by: 3) {
                guard let ink = map.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let away = abs(ink.redComponent - ground.redComponent) + abs(ink.greenComponent - ground.greenComponent) + abs(ink.blueComponent - ground.blueComponent)
                if away > 0.5 { found += 1 }
            }
        }
        return found
    }

    func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// The first element that goes by `name`: macOS 27 gives a menu button its
    /// words as the title, macOS 26 as the label; plain words are a value, a
    /// heading's a label (and `staticTexts` never finds a heading).
    func named(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR title == %@ OR value == %@", name, name, name)).firstMatch
    }

    /// Opens `button`'s menu and picks `title` from it. On macOS 27 a pull-down
    /// menu shows on screen but not among the app's elements: there its first
    /// word is typed, which selects it as it does for a person, then Return.
    /// The caller checks what the pick did. A right-click menu needs none of this.
    func pick(_ app: XCUIApplication, _ title: String, from button: XCUIElement) {
        button.click()
        pickOpen(app, title)
    }

    /// The same from a menu that is already open.
    func pickOpen(_ app: XCUIApplication, _ title: String) {
        let item = app.menuItems[title].firstMatch
        if item.waitForExistence(timeout: 3) { return item.click() }
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "menu-\(title.replacingOccurrences(of: " ", with: "-").lowercased())"
        screen.lifetime = .keepAlways
        add(screen)
        pickOpenByKeys(app, title)
    }

    /// Picks from an open menu with the keyboard alone.
    func pickOpenByKeys(_ app: XCUIApplication, _ title: String) {
        // The first word only: a space picks the selected item at once.
        app.typeText(String(title.lowercased().prefix { $0 != " " }))
        app.typeKey(.return, modifierFlags: [])
        // The menu fades out, and takes a click that comes before it is gone.
        sleep(1)
    }

    /// Picks `path` in the open panel showing now: Go to Folder, then its button.
    func choose(_ app: XCUIApplication, _ path: String, button: String) {
        let pick = app.buttons[button].firstMatch
        // A Mac's first open panel can take longer than any after it.
        XCTAssertTrue(pick.waitForExistence(timeout: 40), "the panel shows \(button)")
        app.typeKey("g", modifierFlags: [.command, .shift])
        sleep(1)
        app.typeText(path + "\r")
        sleep(2)
        XCTAssertTrue(pick.isEnabled, "\(path) can be picked")
        pick.click()
        sleep(1)
    }

    /// Rests the pointer on `element`, coming from beside it: a pointer that
    /// lands there in one jump does not always count as entering.
    func rest(on element: XCUIElement) {
        // Measured once, from the window: what opens under the pointer may take the element's place.
        // One caught while it changes looks has no frame for an instant.
        for _ in 0..<20 where element.frame.isNull || element.frame.isInfinite || element.frame.isEmpty { usleep(100_000) }
        let frame = element.frame, window = XCUIApplication().windows.firstMatch, corner = window.frame.origin
        let middle = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX - corner.x, dy: frame.midY - corner.y))
        middle.withOffset(CGVector(dx: -frame.width / 2 - 24, dy: 0)).hover()
        for x in [-4, -2, 0] as [CGFloat] { middle.withOffset(CGVector(dx: x, dy: 0)).hover() }
    }

    /// Scrolls what is in the middle of the window until `element` is whole on
    /// screen: a short screen leaves the end of a page under its edge, and a
    /// click there lands nowhere.
    func reveal(_ app: XCUIApplication, _ element: XCUIElement) {
        let window = app.windows.firstMatch
        for _ in 0..<15 where element.frame.maxY > window.frame.maxY - 80 || !element.isHittable {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -120)
            usleep(300_000)
        }
    }

    /// The same for a row of the sidebar: folders other flows open or make
    /// push the later ones under its foot, where the click lands on the vault.
    func revealInSidebar(_ app: XCUIApplication, _ row: XCUIElement) {
        let window = app.windows.firstMatch
        for _ in 0..<40 where row.frame.maxY > window.frame.maxY - 60 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -80)
            usleep(300_000)
        }
    }

    /// The middle of `frame` (screen points), as a coordinate in the app.
    func point(_ app: XCUIApplication, _ frame: CGRect) -> XCUICoordinate {
        let origin = app.windows.firstMatch.frame.origin
        return app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - origin.x, dy: frame.midY - origin.y))
    }

    /// Presses at `start`, carries slowly to `end` and rests there before it
    /// lets go, as a hand does: on macOS 27 a quick press and drag moves nothing.
    func drag(from start: XCUICoordinate, to end: XCUICoordinate) {
        start.click(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Clicks a menu bar item (Go > Bases): shortcuts typed at the app do not
    /// reliably reach the menus on the runner, clicks do.
    func menu(_ app: XCUIApplication, _ title: String) {
        answerSystemQuestion(app)
        let item = app.menuBars.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "the menu has \(title)")
        item.click()
    }

    /// Go > Quick Open…, then types `query` into the palette's field and picks the first hit.
    func quickOpen(_ app: XCUIApplication, _ query: String) {
        menu(app, "Quick Open…")
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search notes'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Quick Open shows")
        field.click()
        field.typeText(query)
        sleep(1)
        field.typeText("\r")
    }

    /// The seeded Project type, from the sidebar.
    func openProjects(_ app: XCUIApplication) {
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.type.' AND identifier CONTAINS[c] 'project'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the sidebar lists the Project type")
        row.click()
    }

}

final class DailyFlowUITests: KoreFlowTestCase {
    /// The app's own menu says Kore: its title and every command in it. The
    /// file is still "Kore Native.app", and macOS falls back to that name.
    func testTheMenuBarSaysKore() {
        let app = launch()
        let titles = app.menuBars.menuBarItems.allElementsBoundByIndex.map(\.title)
        XCTAssertTrue(titles.contains("Kore"), "the app's menu is called Kore: \(titles)")
        let commands = app.menuBars.menuItems.allElementsBoundByIndex.map(\.title)
        XCTAssertTrue(commands.contains("Quit Kore"), "and so are its commands: \(commands)")
        XCTAssertEqual((titles + commands).filter { $0.contains("Kore Native") }, [], "nothing in the menus has the old name")
    }

    /// On this day opened on a short daily: the page scrolls until the
    /// card's last line shows; a day forward and back, it is still there and
    /// still reachable. (Before: the card hung past the page's end, and came
    /// back empty after a day step.)
    func testOnThisDayOpensScrollsToItsEndAndSurvivesADayStep() {
        let app = launch()
        let toggle = app.descendants(matching: .any)["onThisDay.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30), "On this day shows on today's daily")
        // Closed, the header line is all there is (Mario 2026-12-20).
        XCTAssertFalse(app.descendants(matching: .any)["onThisDay.content"].exists, "closed On this day hides its rows")
        toggle.click()
        assertCardEndReachable(app, "open")
        // A day's words read as text: a Markdown link by its label, no URL.
        let words = app.descendants(matching: .any).matching(identifier: "onThisDay.words").allElementsBoundByIndex.map { "\($0.label) \(($0.value as? String) ?? "")" }
        print("[e2e] on this day words: \(words)")
        XCTAssertTrue(words.contains { $0.contains("wrote the plan") }, "the seeded day's words show")
        XCTAssertFalse(words.contains { $0.contains("](") || $0.contains("https://") }, "no raw Markdown in On this day")

        app.typeKey(.rightArrow, modifierFlags: [.command, .option])
        sleep(2)
        app.typeKey(.leftArrow, modifierFlags: [.command, .option])
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), "On this day comes back with the day")
        assertCardEndReachable(app, "after-day-step")
    }

    /// Opened at the page's foot its rows come into view by themselves, and
    /// closing leaves its line under the pointer (Mario 2026-12-22).
    func testOnThisDayOpensIntoViewAndClosesInPlace() {
        let app = launch(["-KoreFullMotion", "YES"])
        let toggle = app.descendants(matching: .any)["onThisDay.toggle"], content = app.descendants(matching: .any)["onThisDay.content"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30), "On this day shows on today's daily")
        let window = app.windows.firstMatch
        toggle.click()
        XCTAssertTrue(content.waitForExistence(timeout: 15), "the rows show")
        sleep(1)
        shot(app, "on-this-day-fold-open")
        XCTAssertLessThan(content.frame.minY, window.frame.maxY - 40, "the first rows are in the window")
        let line = toggle.frame.minY
        toggle.click()
        XCTAssertTrue(content.waitForNonExistence(timeout: 5), "closed, the rows are gone")
        sleep(1)
        shot(app, "on-this-day-fold-closed")
        XCTAssertEqual(toggle.frame.minY, line, accuracy: 2, "its line stays under the pointer")
    }

    /// A day or a note in On this day opens in a new tab (Mario 2026-12-20:
    /// "se clicco qui mi cambia il tab in cui sono, ma io vorrei aprire un
    /// nuovo tab"); today's tab stays.
    func testOnThisDayOpensItsDayInANewTab() {
        let app = launch(["-kore.mac.sidebarTabs", "NO"])
        let toggle = app.descendants(matching: .any)["onThisDay.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30), "On this day shows on today's daily")
        toggle.click()
        let content = app.descendants(matching: .any)["onThisDay.content"]
        XCTAssertTrue(content.waitForExistence(timeout: 15), "the card's list shows")
        let tabs = app.descendants(matching: .any).matching(identifier: "tab.item")
        let before = tabs.count
        let day = content.buttons.firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10), "the card links its earlier day")
        day.click()
        let end = Date().addingTimeInterval(10)
        while tabs.count == before, Date() < end { usleep(300_000) }
        print("[e2e] tabs before \(before) after \(tabs.count): \(tabs.allElementsBoundByIndex.map(\.label))")
        XCTAssertEqual(tabs.count, before + 1, "the day opened in a tab of its own")
        shot(app, "on-this-day-new-tab")
    }

    /// Scrolls the page to its end and checks the card's last line is inside
    /// the window, not cut off below it.
    private func assertCardEndReachable(_ app: XCUIApplication, _ step: String) {
        let window = app.windows.firstMatch
        let content = app.descendants(matching: .any)["onThisDay.content"]
        XCTAssertTrue(content.waitForExistence(timeout: 15), "the card's list shows (\(step))")
        let scroll = app.scrollViews["page.scroll"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 10), "the page scrolls (\(step))")
        for _ in 0..<12 where content.frame.maxY > window.frame.maxY + 1 {
            scroll.scroll(byDeltaX: 0, deltaY: -1500)
        }
        if content.frame.maxY > window.frame.maxY + 1 {
            // The other wheel sign, should this macOS read it the other way.
            for _ in 0..<12 where content.frame.maxY > window.frame.maxY + 1 { scroll.scroll(byDeltaX: 0, deltaY: 1500) }
        }
        shot(app, "on-this-day-\(step)")
        print("[e2e] on this day \(step): card \(content.frame) window \(window.frame)")
        XCTAssertGreaterThan(content.frame.height, 40, "the opened card has its list (\(step))")
        XCTAssertLessThanOrEqual(content.frame.maxY, window.frame.maxY + 1, "the card's end can be scrolled to (\(step))")
    }
}

/// A meeting from the calendar into the daily (add-meeting-dialog.tsx): the
/// pill opens the add dialog, and Add to daily note writes it under Meetings.
final class EventFlowUITests: KoreFlowTestCase {
    func testAnEventPillAddsTheMeetingToTheDaily() {
        let app = launch(["-KoreDemoEvents"])
        app.descendants(matching: .any)["sidebar.nav.Pencil"].firstMatch.click()
        let pill = app.buttons.matching(NSPredicate(format: "label CONTAINS '1:1'")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 30), "the day shows its meetings")
        pill.click()
        let add = app.buttons["Add to daily note"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "a meeting with no note opens the add dialog")
        let backlink = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Make a note for the meeting too'")).firstMatch
        XCTAssertTrue(backlink.exists, "the dialog offers a note for the meeting")
        shot(app, "add-event")
        add.click()
        XCTAssertTrue(add.waitForNonExistence(timeout: 10), "the dialog closes once written")
        // On disk first (the vault the app writes), then in the open editor.
        let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "")
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let file = (try? String(contentsOf: vault.appendingPathComponent("daily/\(day).md"), encoding: .utf8)) ?? ""
        print("[e2e] daily \(day) on disk: \(file)")
        XCTAssertTrue(file.contains("## Meetings") && file.contains("1:1"), "the meeting is written under Meetings")
        XCTAssertFalse(file.contains("[[1:1]]"), "no backlinked note when the switch is off")
        let editor = app.textViews.firstMatch
        let deadline = Date().addingTimeInterval(10)
        while !((editor.value as? String) ?? "").contains("1:1"), Date() < deadline { usleep(250_000) }
        shot(app, "add-event-written")
        if !((editor.value as? String) ?? "").contains("1:1") { print("[e2e] editor: \(String(describing: editor.value))") }
        XCTAssertTrue(((editor.value as? String) ?? "").contains("1:1"), "the open daily shows the meeting")
    }
}
