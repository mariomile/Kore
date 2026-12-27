import XCTest

/// A live page as a person meets it on the iPhone: found by name, let in
/// once, read and swept with a finger, and a note opened from it on its line.
/// It runs on a copy of the vault, with someone met every week until three
/// months ago.
final class LivePageFlowTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { (env["KORE_VAULT"] ?? "/nonexistent") + "-pages" }

    override func setUpWithError() throws {
        continueAfterFailure = false
        let files = FileManager.default, root = URL(fileURLWithPath: vault)
        try? files.removeItem(at: root)
        try files.copyItem(atPath: env["KORE_VAULT"] ?? "/nonexistent", toPath: vault)
        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        for back in 0..<4 {
            let met = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 7 * back - 120, to: Date()))
            let day = met.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
            let filler = String(repeating: "We looked at the numbers.\n\n", count: 30)
            try write("Calls/Flow call \(back + 1).md", "---\ndate: \(day)\ntags: [type/meeting]\n---\n# Flow call \(back + 1)\n\n\(filler)Nadia Flow asked for plan \(back + 1).\n")
        }
        try write("People/Nadia Flow.md", "---\ntags: [type/person]\nrole: Designer\n---\n# Nadia Flow\n\nRuns the studio.\n")
        // Projects that meetings stopped naming, for the page the chat makes.
        // By link: a name of one word is a word like any other (NameFinder).
        for name in ["Harbour", "Orbit"] { try write("Projects/\(name).md", "---\ntags: [type/project]\n---\n# \(name)\n\n- [ ] Call the printer about \(name)\n") }
        for (weeks, names) in [(24, "[[Harbour]] and [[Orbit]]"), (21, "[[Orbit]]"), (17, "[[Harbour]]"), (14, "[[Orbit]]"), (12, "[[Harbour]] and [[Orbit]]"), (9, "[[Orbit]]"), (7, "[[Harbour]]"), (5, "[[Harbour]]")] {
            let met = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -7 * weeks - 1, to: Date()))
            let day = met.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
            try write("Calls/Weekly sync \(weeks).md", "---\ndate: \(day)\ntags: [type/meeting]\n---\n# Weekly sync \(weeks)\n\nWe talked about \(names).\n")
        }
        try write("Pages/Failing.html", #"<!doctype html><meta name="kore:page" content='{"name":"Failing page","reads":{"daily":true}}'><h1>Half a page</h1><script>drawTheRest()</script>"#)
        // A page that ticks a task and changes a status. Its own file in each
        // colour scheme: it asks once per page on a device.
        for (name, status) in [("Booking flow", "Active"), ("New website", "Paused"), ("Roadmap review", "Done")] {
            try write("Projects/\(name).md", "---\ntags: [type/project]\nstatus: \(status)\n---\n# \(name)\n\n- [ ] Tell Leo about \(name)\n")
        }
        let acting = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../ci/live-page-acting.html").standardized
        try files.copyItem(at: acting, to: root.appendingPathComponent("Pages/Desk \(env["KORE_SCHEME"] ?? "light").html"))
        let people = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../skills/kore-pages/people.html").standardized
        try files.copyItem(at: people, to: root.appendingPathComponent("Pages/People.html"))
    }

    /// What was on screen when a flow failed.
    override func tearDown() {
        if (testRun?.failureCount ?? 0) > 0 { shot("failed-" + name.filter(\.isLetter).suffix(24)) }
        super.tearDown()
    }

    private func launch(_ more: [String] = []) {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"] + more
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15)
        app.buttons["Notes"].firstMatch.tap()
        p(1)
    }

    /// A page's own web process may take a slow simulator more than
    /// 20 seconds to start. Longer than Kore waits before it says so, so that
    /// a red's picture tells one that never came. Speed is the bench's to judge.
    private static let opening: TimeInterval = 60

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/live-page-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func words(_ text: String) -> XCUIElement {
        app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, label + ", ")).firstMatch
    }

    /// Finds the page by name from the Notes tab. It asks once on a device,
    /// and an earlier test may have answered.
    private func open(_ name: String) {
        app.buttons["Search notes"].firstMatch.tap()
        p(1)
        app.typeText(name)
        let row = button(name)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "a page is found by its name")
        shot("search")
        row.tap()
        let yes = app.buttons["Allow"].firstMatch
        if yes.waitForExistence(timeout: 8) { shot("consent"); yes.tap() }
    }

    func testAPageReadsAndOpensANoteOnItsLine() throws {
        launch()
        open("People to get back to")
        let said = words("Nadia Flow asked for plan 4")
        XCTAssertTrue(said.waitForExistence(timeout: Self.opening), "the page shows who went quiet, and their last words")
        XCTAssertTrue(words("usually every week").waitForExistence(timeout: 5), "and their rhythm")
        p(1)
        shot("page")

        // A finger along the line goes back through the days, and the page stays.
        let line = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == 'Nadia Flow in your notes'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        line.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.05, thenDragTo: line.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
        p(1)
        line.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).press(forDuration: 0.05, thenDragTo: line.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)))
        XCTAssertTrue(words("Nadia Flow asked for plan 1").waitForExistence(timeout: 5), "the line's first day shows what was said then")
        shot("swept")

        // The button, not the line: it says the same words for VoiceOver.
        app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS 'Nadia Flow asked for plan 1'")).firstMatch.tap()
        let note = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Nadia Flow asked for plan 1'")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "the note the words are in opens")
        p(0.8)
        shot("note")

        app.buttons["back-history"].firstMatch.tap()
        XCTAssertTrue(words("Nadia Flow asked for plan 1").waitForExistence(timeout: 10), "back finds the page as it was left")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.6)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)))
        p(1.5)
        XCTAssertFalse(app.webViews.firstMatch.isHittable, "a swipe from the edge goes back")
    }

    func testAPageIsSentAsAFile() {
        launch()
        open("People to get back to")
        XCTAssertTrue(words("Nadia Flow").waitForExistence(timeout: Self.opening))
        continueAfterFailure = true
        var all: [String] = []
        for (round, format) in ["Image", "PDF", "Image", "Web page"].enumerated() {
            let tag = "\(round)-\(format.lowercased())", before = Set(sentFiles())
            app.buttons["Page actions"].firstMatch.tap()
            let share = app.buttons["Share"].firstMatch
            XCTAssertTrue(share.waitForExistence(timeout: 10), "a page that stands can be sent")
            share.tap()
            let item = app.buttons[format].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            p(0.8)
            shot("share-menu-\(tag)")
            let same = app.buttons.matching(identifier: format).allElementsBoundByIndex.map { "\($0.frame) \($0.isHittable)" }
            item.tap()
            let began = Date(), sheet = app.otherElements["ActivityListView"].firstMatch, failure = app.staticTexts["Couldn’t share the page"].firstMatch
            var seen: [String] = []
            func note(_ what: String, _ isSo: Bool) {
                guard isSo, !seen.contains(where: { $0.hasPrefix(what) }) else { return }
                seen.append("\(what) at \(String(format: "%.1f", Date().timeIntervalSince(began)))")
            }
            p(0.5)
            shot("share-after-\(tag)")
            while !sheet.exists, Date().timeIntervalSince(began) < 30 {
                note("failure notice", failure.exists)
                note("file made", !Set(sentFiles()).subtracting(before).isEmpty)
                p(0.1)
            }
            note("sheet", sheet.exists)
            note("file made", !Set(sentFiles()).subtracting(before).isEmpty)
            let told = "[DEBUG-share] \(tag): \(seen); buttons so named \(same); files \(Set(sentFiles()).subtracting(before)); windows \(app.windows.count)"
            all.append(told)
            guard sheet.exists else { shot("share-lost-\(tag)"); continue }
            let copy = app.descendants(matching: .any)["Copy"].firstMatch
            XCTAssertTrue(copy.waitForExistence(timeout: 60), "with what the file can be sent to: a simulator's first sheet stands empty for a while")
            p(1)
            shot("share-sheet-\(tag)")
            // On the page above it, clear of the clock: a tap there is the system's.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "a tap on the page closes it")
        }
        XCTFail(all.joined(separator: " // "))
    }

    /// Whatever any app on this simulator holds ready to be sent.
    private func sentFiles() -> [String] {
        let files = FileManager.default, apps = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent()
        return ((try? files.contentsOfDirectory(atPath: apps.path)) ?? []).flatMap { app in
            let folder = apps.appendingPathComponent("\(app)/tmp/export")
            return ((try? files.subpathsOfDirectory(atPath: folder.path)) ?? []).filter { $0.contains(".") }
        }
    }

    func testAPageIsPinnedAndDeleted() {
        launch()
        open("People to get back to")
        XCTAssertTrue(words("Nadia Flow").waitForExistence(timeout: Self.opening))
        app.buttons["Page actions"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Pin"].firstMatch.waitForExistence(timeout: 5))
        p(0.6)
        shot("menu")
        app.buttons["Pin"].firstMatch.tap()
        p(0.6)
        app.terminate()

        launch()
        let pin = button("People to get back to")
        XCTAssertTrue(pin.waitForExistence(timeout: 10), "it is on the Notes home")
        shot("pinned")
        pin.tap()
        XCTAssertTrue(words("Nadia Flow").waitForExistence(timeout: Self.opening), "let in once, it does not ask again")
        app.buttons["Page actions"].firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        p(1)
        app.buttons.matching(identifier: "Delete").allElementsBoundByIndex.last?.tap()
        wait("a deleted page leaves the home") { !pin.exists }
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault + "/.trash/People.html"), "and waits in the vault's trash")
    }

    /// A tap on a page ticks a task and gives a status another value, in the
    /// note itself, also when that was just written in; each has its Undo.
    func testAPageChangesANoteFromATap() {
        let note = "Projects/Booking flow.md", task = "Tell Leo about Booking flow"
        launch()
        open("Project desk")
        XCTAssertTrue(words("Booking flow").waitForExistence(timeout: Self.opening))
        let no = app.buttons["Keep it read-only"].firstMatch
        XCTAssertTrue(no.waitForExistence(timeout: 10), "it asks before it changes anything")
        p(1)
        shot("question")
        no.tap()
        XCTAssertTrue(app.staticTexts["It still only reads"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(words("It only reads your notes").waitForExistence(timeout: 10), "a page told no goes on reading")
        p(0.6)
        shot("read-only")
        app.buttons["Page actions"].firstMatch.tap()
        let yes = app.buttons["Let it change notes"].firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 5), "and its menu holds the way back")
        p(0.6)
        yes.tap()

        // The tick, not the words beside it.
        func tapTick(_ what: String) {
            var tick: CGRect?
            wait(what) {
                let last = tick
                tick = (try? app.webViews.firstMatch.snapshot()).flatMap { small(task, in: $0.children) }
                return tick != nil && tick == last
            }
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: tick?.midX ?? 0, dy: tick?.midY ?? 0)).tap()
        }
        func small(_ label: String, in parts: [any XCUIElementSnapshot]) -> CGRect? {
            for part in parts {
                if part.label == label, part.elementType != .staticText, part.frame.width < 60 { return part.frame }
                if let inside = small(label, in: part.children) { return inside }
            }
            return nil
        }
        tapTick("let in, it draws what can be tapped")
        wait("the task is done in its note") { read(note).contains("- [x] \(task)") }
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        // At once: it is offered for a few seconds, and a picture takes as long
        // on a slow machine.
        undo.tap()
        wait("Undo opens it again") { read(note).contains("- [ ] \(task)") }

        let status = app.webViews.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Status of Booking flow'")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        status.tap()
        let paused = app.buttons["Paused"].firstMatch
        XCTAssertTrue(paused.waitForExistence(timeout: 5), "Kore's own menu opens with the values")
        p(0.8)
        shot("values")
        paused.tap()
        wait("the value picked is in the note") { read(note).contains("status: Paused") }
        XCTAssertTrue(words("Status of Booking flow: Paused").waitForExistence(timeout: 10), "its row stays, with the new value")
        p(0.6)
        shot("status")
        // Put away with nothing picked, it changes nothing and opens again.
        status.tap()
        XCTAssertTrue(app.buttons["Active"].firstMatch.waitForExistence(timeout: 5))
        p(0.8)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.9)).tap()
        p(1)
        XCTAssertTrue(read(note).contains("status: Paused"))
        status.tap()
        XCTAssertTrue(app.buttons["Active"].firstMatch.waitForExistence(timeout: 5))
        p(0.8)
        app.buttons["Active"].firstMatch.tap()
        wait("the menu answers a second time") { read(note).contains("status: Active") }

        // Written in, then acted on from the page at once.
        XCTAssertTrue(app.webViews.buttons["Booking flow"].firstMatch.waitForExistence(timeout: 10))
        app.webViews.buttons["Booking flow"].firstMatch.tap()
        let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", task)).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "its title opens the note")
        p(1)
        editor.tap()
        app.typeText("Quietly")
        app.buttons["back-history"].firstMatch.tap()
        let menu = app.buttons["Page actions"].firstMatch
        wait("back on the page") { menu.exists && menu.isHittable }
        tapTick("with its tick")
        wait("the words are not lost") { read(note).contains("Quietly") }
        wait("nor the tick") { read(note).contains("- [x] ") }
        shot("ticked")
    }

    private func read(_ path: String) -> String { (try? String(contentsOfFile: vault + "/" + path, encoding: .utf8)) ?? "" }

    /// Asked for in the chat, corrected in words, undone, and found again from
    /// the page (`DemoEngine.pagesOn` answers with the guide's own example).
    func testAPageIsMadeAndCorrectedInTheChat() {
        // A provider's model: Apple's, the default without one, makes no pages.
        let provider = #"[{"id":"p-anthropic","provider":"anthropic","model":"claude-opus-5-6","keyHint":"abcde"}]"#
        let hex = provider.utf8.map { String(format: "%02x", $0) }.joined()
        launch(["-KoreDemoPages", "YES", "-ai.providers", "<\(hex)>", "-ai.defaultProvider", "p-anthropic", "-chat.model", "<>"])
        app.buttons["Chat"].firstMatch.tap()
        ask("Show me the projects that have gone quiet")
        // Its card on the way moves, so the runner may wait it out before it looks.
        if app.descendants(matching: .any)["chat-page-coming"].firstMatch.waitForExistence(timeout: 3) { shot("chat-coming") }
        let card = app.buttons["chat-page"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 90), "the page is made, after its trial")
        let says = app.buttons.matching(NSPredicate(format: "identifier == 'chat-page' AND label CONTAINS 'projects' AND label CONTAINS 'up to date'")).firstMatch
        XCTAssertTrue(says.waitForExistence(timeout: 20), "its card says what it shows now")
        shot("chat-made")

        ask("Put the longest silence first")
        let undo = app.buttons["chat-page-undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 90), "the correction has its Undo")
        XCTAssertEqual(app.buttons.matching(identifier: "chat-page").count, 1, "one page, one card")
        shot("chat-corrected")
        card.tap()
        XCTAssertTrue(words("Harbour").waitForExistence(timeout: Self.opening), "the card opens the page, with no question first")
        wait("as it was corrected") { isSaid("Orbit", over: "Harbour") }
        p(0.8)
        shot("chat-page")

        // From the page: back in the conversation it came from.
        app.buttons["Page actions"].firstMatch.tap()
        let change = app.buttons["Ask to change it"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        p(0.6)
        shot("chat-menu")
        change.tap()
        XCTAssertTrue(app.descendants(matching: .any)["chat-page-chip"].firstMatch.waitForExistence(timeout: 10), "what is asked is about the page")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        shot("chat-ask")
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        undo.tap()
        XCTAssertTrue(app.staticTexts["Undone"].firstMatch.waitForExistence(timeout: 10))
        shot("chat-undone")
        app.buttons["Close"].firstMatch.tap()
        wait("Undo puts the page back") { isSaid("Harbour", over: "Orbit") }
    }

    private func ask(_ text: String) {
        let field = app.descendants(matching: .any)["chat-composer"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        app.typeText(text)
        app.buttons["Send"].firstMatch.tap()
    }

    /// Where the page says each of `texts`, read in one look: between two it
    /// may be drawing itself again, with none of them there. Nil until all are.
    private func places(of texts: [String]) -> [CGRect]? {
        guard let page = try? app.webViews.firstMatch.snapshot() else { return nil }
        func place(_ text: String, in parts: [any XCUIElementSnapshot]) -> CGRect? {
            for part in parts {
                if part.label.contains(text) || part.title.contains(text) || (part.value as? String)?.contains(text) == true { return part.frame }
                if let inside = place(text, in: part.children) { return inside }
            }
            return nil
        }
        let found = texts.compactMap { place($0, in: page.children) }
        return found.count == texts.count ? found : nil
    }

    private func isSaid(_ first: String, over second: String) -> Bool {
        places(of: [first, second]).map { $0[0].minY < $0[1].minY } ?? false
    }

    private func wait(_ what: @autoclosure () -> String, _ isTrue: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 20)
        while Date() < end { if isTrue() { return }; p(0.3) }
        XCTFail(what())
    }

    func testAPageThatFailsKeepsWhatItDrewAndSaysSo() {
        launch()
        open("Failing page")
        let problem = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'This page has a problem'")).firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: Self.opening), "its error is on screen")
        let drawn = words("Half a page")
        XCTAssertTrue(drawn.waitForExistence(timeout: 10), "over what it managed to draw")
        XCTAssertTrue(app.buttons["Ask to fix it"].firstMatch.waitForExistence(timeout: 5), "with the way out")
        shot("problem")
        XCTAssertGreaterThan(drawn.frame.minY, app.buttons["Page actions"].firstMatch.frame.maxY, "a page with no style of its own starts under the bar")
        XCTAssertGreaterThan(drawn.frame.height, 24, "in letters the size of the phone's")
    }

    /// The largest text size: nothing cut, one thing under the other.
    func testTheLargestText() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        open("People to get back to")
        XCTAssertTrue(words("Nadia Flow").waitForExistence(timeout: Self.opening))
        p(1)
        shot("largest")
    }
}
