import UIKit
import XCTest

/// The end-to-end gate (scripts/e2e-gate.sh): Kore as a person uses it, on a
/// made-up vault in the app's own Documents, where every TestFlight build has
/// it. Nothing is passed at launch: the app finds the vault by itself.
///
/// On an iPhone the share sheet cannot reach the app's Documents; in the
/// simulator it can, so each share runs with that folder closed and the app
/// has to take it from the shared inbox, as on the phone.
///
/// With a test Kore Cloud (KORE_CLOUD, KORE_CLOUD_KEY; a Debug build), a share
/// must be complete, and in Kore Cloud, with Kore left closed. Without one
/// nothing makes iOS wake Kore in time, so the share is taken as Kore opens.
///
/// The tests run in order (the numbers) and build on one another's notes.
/// X posts and example.com are read from the real web.
final class EndToEndTests: XCTestCase {
    private static let bundle = "app.kore.native.proto"
    private static let post = "https://x.com/BarackObama/status/266031293945503744"
    private static var ready = false
    /// Blocks of several lines, each first in its own note.
    private static let blocks = [
        ("Table", "| Name | Role |\n| --- | --- |\n| Anna | Design |\n| Luca | Build |"),
        ("Code", "```\nlet first = 1\nlet second = 2\n```"),
        ("Post", "- **Ada** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/2001) [[X posts]]\n\n  > Words of the post.\n  >\n  > More of them."),
    ]

    private let app = XCUIApplication()
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    /// Looked up each time: the test's first launch installs the app again,
    /// and its folder moves.
    private var vaults: URL { container.appendingPathComponent("Documents/Vaults") }
    private var vault: URL { vaults.appendingPathComponent("Kore") }

    private var today: String {
        let day = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        return String(format: "daily/%04d-%02d-%02d.md", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    // MARK: Vault

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard !Self.ready else { return }
        app.terminate()
        try? FileManager.default.removeItem(at: vaults)
        for n in 1...40 { try write("# Garden plan \(n)\n\nWords about bed \(n).\n", to: "Notes/Garden plan \(n).md") }
        try write("# Trip to Lisbon\n\nThe tram up to Graça at sunset.\n", to: "Projects/Trip to Lisbon.md")
        try write("# Saved posts\n", to: "Notes/Saved posts.md")
        try write("# Posting ideas\n\n- Should I post more?\n  - ", to: "Notes/Posting ideas.md")
        for (kind, block) in Self.blocks { try write("# \(kind) block\n\n\(block)\n\nThe words after it.\n", to: "Notes/\(kind) block.md") }
        try write("# Nested list\n\n- Parent point\n\n  - Child after a gap\n- Last point\n", to: "Notes/Nested list.md")
        try write("---\nkore: tag\nproperties:\n  - name: Site\n    key: site\n    type: text\n  - name: Owner\n    key: owner\n    type: text\n---\n# Company\n", to: "tags/company.md")
        try write("---\ntags:\n  - company\n  - client\n---\n# Dusk Bot\n\nA typed note.\n\n#voice\n", to: "Notes/Dusk Bot.md")
        try write("# Plain tags\n#recipe #summer\n\nA note with no type.\n", to: "Notes/Plain tags.md")
        try write("---\ntags: [domain/ai, domain/design]\n---\n# Agents map\n\nA note with nested tags.\n", to: "Notes/Agents map.md")
        try write("# Web/Desktop app references\n\nLinks to look at.\n", to: "Notes/Desktop UI references.md")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let last = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 300), format: format).pngData { context in
            UIColor.magenta.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 300))
        }
        try write("", to: "assets/.keep")
        try last.write(to: vault.appendingPathComponent("assets/last.png"))
        let chapters = (1...60).map { "## Chapter \($0)\n\nA paragraph long enough to wrap over a few lines on an iPhone, so the note is many screens tall.\n\n- First point\n- Second point\n" }
        try write("# Reading log\n\n" + chapters.joined(separator: "\n") + "\n![](assets/last.png)\n", to: "Notes/Reading log.md")
        Self.ready = true
    }

    override func tearDownWithError() throws {
        if (testRun?.failureCount ?? 0) > 0 { shot("failed-\(name.filter(\.isLetter).suffix(40))") }
        try reach(true)
    }

    /// The app's data folder, found beside the test runner's own.
    private var container: URL {
        let all = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent()
        return (try? FileManager.default.contentsOfDirectory(at: all, includingPropertiesForKeys: nil))?.first {
            NSDictionary(contentsOf: $0.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist"))?["MCMMetadataIdentifier"] as? String == Self.bundle
        } ?? URL(fileURLWithPath: "/nonexistent")
    }

    private func write(_ text: String, to path: String) throws {
        let file = vault.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) -> String { (try? String(contentsOf: vault.appendingPathComponent(path), encoding: .utf8)) ?? "" }

    /// Whether the vault can be read: closed while the share sheet saves.
    private func reach(_ open: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: open ? 0o755 : 0], ofItemAtPath: vaults.path)
    }

    // MARK: Steps

    private func launch(_ extra: [String] = []) {
        app.launchArguments = ["-appearance.theme", env["KORE_SCHEME"] ?? "light"] + extra
        if let cloud = env["KORE_CLOUD"], let key = env["KORE_CLOUD_KEY"] {
            app.launchArguments += ["-KoreDemoKoreCloud", "device", "-KoreDemoKoreCloudURL", cloud, "-KoreDemoKoreCloudKey", key]
        }
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25), "Kore opens on the vault")
        p(1.5)
    }

    /// Leaves Kore closed where Kore Cloud wakes it, else opens it.
    private func letKoreTakeTheShare() { if env["KORE_CLOUD"] == nil { launch() } }

    /// Whether Kore Cloud holds the note as it is on disk.
    private func inCloud(_ path: String) -> Bool {
        guard let cloud = env["KORE_CLOUD"], let key = env["KORE_CLOUD_KEY"], let url = URL(string: cloud + "/sync/changes?since=0&limit=1000") else { return true }
        var request = URLRequest(url: url), answer: Data?
        request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, _, _ in
            answer = data
            done.signal()
        }.resume()
        done.wait()
        let page = answer.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let notes = page?["changes"] as? [[String: Any]] ?? []
        return notes.last { $0["path"] as? String == path }?["source"] as? String == read(path)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    @discardableResult
    private func shot(_ tag: String) -> UIImage {
        let image = XCUIScreen.main.screenshot()
        if let dir = env["KORE_SHOTS"] { try? image.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/e2e-\(tag)-\(env["KORE_SCHEME"] ?? "light").png")) }
        return image.image
    }

    private func wait(_ what: @autoclosure () -> String, _ seconds: Double = 12, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let end = Date.now.addingTimeInterval(seconds)
        while !condition(), Date.now < end { p(0.25) }
        XCTAssertTrue(condition(), what(), file: file, line: line)
    }

    private func button(_ start: String, in host: XCUIApplication) -> XCUIElement {
        host.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private func shown(_ query: XCUIElementQuery) -> XCUIElement? {
        query.allElementsBoundByIndex.first { $0.exists && app.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
    }

    /// Safari's Share, then Kore Native, on `address`; `choose` picks where.
    /// Kore is closed, and its vault out of the sheet's reach, until it ends;
    /// `again` leaves both as the share before it did.
    private func share(_ address: String, as tag: String, again: Bool = false, choose: () throws -> Void = {}) throws {
        if !again {
            app.terminate()
            try reach(false)
        }
        safari.terminate()
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: address)))
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15), "Safari opens")
        p(6)
        let menu = safari.buttons.matching(NSPredicate(format: "identifier == 'MoreMenuButton' OR label == 'Page Menu'")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 15), "Safari's page menu")
        menu.tap()
        let share = safari.buttons["Share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 20), "Share")
        share.tap()
        let kore = safari.cells["Kore Native"].firstMatch
        _ = safari.cells["Copy"].firstMatch.waitForExistence(timeout: 20)
        // The apps are a row that scrolls sideways. The system's sheet gives its
        // cells' frames from its own corner, so the row's height is the screen's.
        let row = safari.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.76)), width = safari.frame.width
        for _ in 0..<4 where !(kore.exists && !kore.frame.isEmpty && kore.frame.maxX < width - 20) {
            row.withOffset(CGVector(dx: width * 0.85, dy: 0)).press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: width * 0.25, dy: 0)))
            p(0.8)
        }
        XCTAssertTrue(kore.exists, "Kore Native in the share sheet")
        let icon = row.withOffset(CGVector(dx: kore.frame.midX + 9, dy: 0))
        icon.tap()
        // A tap while the row still settles from the drag only stops it.
        if !button("Save to", in: safari).waitForExistence(timeout: 20), kore.exists { icon.tap() }
        XCTAssertTrue(button("Save to", in: safari).waitForExistence(timeout: 20), "Kore's share sheet")
        try choose()
        shot("share-\(tag)")
        let save = button("Save to", in: safari)
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        // Its button says so before the sheet goes: gone is the whole sheet.
        wait("the sheet closes") { !safari.staticTexts["Save to Kore"].exists && !save.exists }
        try reach(true)
    }

    private func pick(note title: String) {
        // The sheet keeps the last note picked: it may be chosen already.
        if button("Save to \(title)", in: safari).exists { return }
        button("A note", in: safari).tap()
        let search = safari.searchFields.firstMatch.exists ? safari.searchFields.firstMatch : safari.textFields["Search notes"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6), "the sheet's note list")
        search.tap()
        search.typeText(title)
        let row = button(title, in: safari)
        XCTAssertTrue(row.waitForExistence(timeout: 6), "\(title) is in the sheet's list")
        row.tap()
    }

    // MARK: The app

    func test01TodayTakesWhatIsTyped() throws {
        launch()
        let text = try XCTUnwrap(shown(app.textViews), "today's note")
        // In the empty strip under the date, where a thumb aiming at the first
        // line lands too: it belongs to the text.
        let date = app.staticTexts.matching(NSPredicate(format: "label == %@", Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day().locale(Locale(identifier: "en_US"))))).firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 5), "today's date")
        text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: date.frame.maxY + 18 - text.frame.minY)).tap()
        p(1)
        app.typeText("Bought tomato seeds")
        wait("typed in today, saved in its file") { read(today).contains("Bought tomato seeds") }
        shot("today")
        app.terminate()
        launch()
        XCTAssertTrue(app.textViews.allElementsBoundByIndex.contains { ($0.value as? String ?? "").contains("Bought tomato seeds") }, "still there after a restart")
    }

    func test02ASwipeChangesTheDay() throws {
        launch()
        let calendar = Calendar.current
        for (offset, left) in [(1, true), (0, false), (-1, false)] {
            if left { app.swipeLeft(velocity: .fast) } else { app.swipeRight(velocity: .fast) }
            let label = (calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: .now)) ?? .now).formatted(date: .complete, time: .omitted)
            let day = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
            wait("\(label) is the day shown") { day.exists && day.isSelected }
        }
        shot("day-before")
    }

    func test03SearchFindsANoteByItsWords() throws {
        launch()
        try search("tram Graça", opens: "Trip to Lisbon")
        wait("the note opens") { app.textViews.allElementsBoundByIndex.contains { ($0.value as? String ?? "").contains("The tram up to Graça") } }
        shot("search-opened")
    }

    /// The note's last thing is a magenta picture: it must come on screen,
    /// above the bar.
    func test04ALongNoteScrollsToItsEnd() throws {
        launch()
        try search("Reading log", opens: "Reading log")
        p(2)
        var end = false
        for _ in 0..<60 where !end {
            app.swipeUp(velocity: .fast)
            end = showsMagenta(XCUIScreen.main.screenshot().image)
        }
        p(1)
        XCTAssertTrue(end && showsMagenta(shot("long-note-end")), "the note's last picture shows")
    }

    private func search(_ words: String, opens title: String) throws {
        app.buttons["Notes"].firstMatch.tap()
        let field = app.textFields["Search anything…"].firstMatch
        if !field.waitForExistence(timeout: 4) {
            app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch.tap()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 8), "the search field")
        field.tap()
        field.typeText(words)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "“\(words)” finds \(title)")
        shot("search-\(title.prefix(4))")
        row.tap()
    }

    private func showsMagenta(_ image: UIImage) -> Bool {
        guard let whole = image.cgImage else { return false }
        for y in stride(from: 0.2, through: 0.85, by: 0.02) {
            guard let cut = whole.cropping(to: CGRect(x: whole.width / 2, y: Int(Double(whole.height) * y), width: 1, height: 1)) else { continue }
            var pixel = [UInt8](repeating: 0, count: 4)
            CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(cut, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            if pixel[0] > 200, pixel[1] < 80, pixel[2] > 200 { return true }
        }
        return false
    }

    /// Opened by a link while Kore is closed: the recording waits for the vault.
    func test05ARecordingStartedFromALinkIsSaved() throws {
        func memos() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: vault.path + "/assets")) ?? []).filter { $0.hasSuffix(".m4a") }.count }
        let before = memos()
        app.terminate()
        app.launchArguments = ["-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.open(try XCTUnwrap(URL(string: "korenative://record")))
        let stop = app.buttons["audio-memo-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 15), "the recording view")
        p(2)
        shot("recording")
        stop.tap()
        wait("the memo is in the vault") { memos() == before + 1 }
        let deny = springboard.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        while deny.waitForExistence(timeout: 1.5) { deny.tap() }
        // Why it waits is said after the recording, not at every launch.
        app.terminate()
        launch()
        p(3)
        XCTAssertFalse(app.descendants(matching: .any)["audio-memo-pill"].firstMatch.exists, "no notice at the next launch")
    }

    func test06AnXLinkPastedInANoteBecomesItsCard() throws {
        launch()
        try search("Trip to Lisbon", opens: "Trip to Lisbon")
        p(2)
        let editor = try XCTUnwrap(shown(app.textViews), "the note")
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        p(1)
        app.typeText("\n")
        UIPasteboard.general.string = Self.post
        // The empty line's own menu, as by hand.
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(forDuration: 0.8)
        let paste = app.menuItems["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "Paste")
        paste.tap()
        wait("the link is in the note") { read("Projects/Trip to Lisbon.md").contains("266031293945503744") }
        wait("the post's words and photo are in the note", 30) {
            let note = read("Projects/Trip to Lisbon.md")
            return note.contains("Four more years") && note.contains("![")
        }
        p(2)
        shot("pasted-post")
    }

    // MARK: The share sheet

    /// iOS wakes Kore in the background for a share: nobody opens it.
    func test07ALinkSharedFromSafariLandsInToday() throws {
        launch()
        try share("https://example.com/?e2e=link", as: "link")
        XCTAssertFalse(read(today).contains("e2e=link"), "the sheet alone cannot reach the vault here, as on the phone")
        letKoreTakeTheShare()
        wait("the link is in today", 30) { read(today).contains("https://example.com/?e2e=link") }
        wait("and in Kore Cloud", 20) { inCloud(today) }
        launch()
        shot("link-in-today")
    }

    func test08AnXPostGoesToTheNotePickedWithItsPhoto() throws {
        launch()
        try share(Self.post, as: "x-post") { pick(note: "Saved posts") }
        letKoreTakeTheShare()
        wait("the post's words and photo are in the note picked", 40) {
            let note = read("Notes/Saved posts.md")
            return note.contains("Four more years") && note.contains("![")
        }
        XCTAssertFalse(read(today).contains("266031293945503744"), "and only there")
        launch()
        try search("Saved posts", opens: "Saved posts")
        p(3)
        shot("x-post-in-note")
    }

    func test09TheSamePostSharedTwiceIsKeptOnce() throws {
        let before = read("Notes/Saved posts.md")
        XCTAssertTrue(before.contains("266031293945503744"), "the first share")
        launch()
        try share(Self.post, as: "x-post-again") { pick(note: "Saved posts") }
        launch()
        p(8)
        XCTAssertEqual(read("Notes/Saved posts.md"), before)
        XCTAssertFalse(read(today).contains("266031293945503744"))
    }

    func test10ALinkBecomesANewNoteInAFolder() throws {
        func notes() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: vault.path + "/Projects")) ?? []).filter { $0.hasSuffix(".md") } }
        let before = notes()
        launch()
        try share("https://example.com/?e2e=folder", as: "new-note") {
            button("A folder", in: safari).tap()
            let folder = button("Projects", in: safari)
            XCTAssertTrue(folder.waitForExistence(timeout: 6), "the vault's folders")
            folder.tap()
            let done = safari.buttons["Done"].firstMatch
            if done.waitForExistence(timeout: 3) { done.tap() }
        }
        launch()
        wait("a new note in Projects") { notes().count == before.count + 1 }
        let made = try XCTUnwrap(notes().first { !before.contains($0) })
        wait("with the link") { read("Projects/\(made)").contains("e2e=folder") }
        wait("linked from today") { read(today).contains("[[") }
        shot("new-note-today")
    }

    /// The second share comes while Kore is still taking the first.
    func test31TwoSharesInARowAreCompleteWithKoreClosed() throws {
        launch()
        try share("https://www.swift.org/about/", as: "first-of-two") { pick(note: "Garden plan 7") }
        try share(Self.post, as: "second-of-two", again: true) { pick(note: "Garden plan 8") }
        letKoreTakeTheShare()
        wait("the link is in the first note", 30) { read("Notes/Garden plan 7.md").contains("https://www.swift.org/about/") }
        wait("the post's link is in the second", 30) { read("Notes/Garden plan 8.md").contains("266031293945503744") }
        wait("and its words: \(read("Notes/Garden plan 8.md"))", 40) { read("Notes/Garden plan 8.md").contains("Four more years") }
    }

    /// The widget cannot read the vault on an iPhone, so the vault is closed
    /// and Kore not running while it draws, and while its task is ticked.
    func test11TheTodayWidgetShowsATaskAndTicksIt() throws {
        app.terminate()
        try write("- [ ] Buy stamps\n\n" + read(today), to: today)
        launch()
        XCUIDevice.shared.press(.home)
        p(3)
        app.terminate()
        try reach(false)
        let task = springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Buy stamps'")).firstMatch
        // The Home Screen keeps the widget of an earlier run.
        if !task.waitForExistence(timeout: 8) { try addTodayWidget() }
        XCTAssertTrue(task.waitForExistence(timeout: 20), "today's task in the widget")
        shot("widget")
        task.tap()
        wait("the task leaves the widget", 20) { !task.exists }
        shot("widget-ticked")
        try reach(true)
        launch()
        wait("ticked in its note") { read(today).contains("- [x] Buy stamps") }
    }

    /// From the Home Screen's edit mode, as a person does.
    private func addTodayWidget() throws {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2)
        let edit = springboard.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 8), "the Home Screen's edit mode")
        edit.tap()
        let add = springboard.buttons["Add Widget"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 8), "Add Widget")
        add.tap()
        let search = springboard.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the widget gallery")
        search.tap()
        search.typeText("Kore Native")
        let kore = springboard.cells.matching(NSPredicate(format: "label CONTAINS 'Kore Native'")).firstMatch
        XCTAssertTrue(kore.waitForExistence(timeout: 10), "Kore Native in the gallery")
        kore.tap()
        let confirm = springboard.buttons.matching(NSPredicate(format: "label ENDSWITH 'Add Widget'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "the Today widget's page")
        shot("widget-gallery")
        confirm.tap()
        p(1)
        XCUIDevice.shared.press(.home)
    }

    /// In a list the card goes under its parent, as deep as the empty bullet.
    func test12AnXLinkPastedInABulletIsACardUnderItsParent() throws {
        launch()
        try search("Posting ideas", opens: "Posting ideas")
        p(2)
        let editor = try XCTUnwrap(shown(app.textViews), "the note")
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        p(1)
        UIPasteboard.general.string = Self.post
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(forDuration: 0.8)
        let paste = app.menuItems["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "Paste")
        paste.tap()
        wait("the card is under its parent", 30) {
            let note = read("Notes/Posting ideas.md")
            return note.contains("- Should I post more?\n  - ![|40](") && note.contains("\n\n    > Four more years") && note.contains("\n    > ![](")
        }
        p(2)
        shot("post-in-a-list")
    }

    // MARK: Blocks

    /// The first line under a note's title, in points.
    private static let firstRow = 197.0
    /// The chevron after "Parent point", in points.
    private static let foldX = 168.0

    private func pt(_ x: Double, _ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }

    private func open(note title: String) throws {
        launch()
        try search(title, opens: title)
        p(2)
    }

    private func selectFirstBlock() {
        let y = Self.firstRow + 8
        pt(300, y).press(forDuration: 0.02, thenDragTo: pt(150, y), withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 5), "the swipe selects one block")
    }

    private func more(_ action: String) {
        app.buttons["block-more"].firstMatch.tap()
        let tile = app.buttons[action].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5), action)
        p(0.6)
        tile.tap()
    }

    /// `block` stands whole, every line of it, under the words it was above.
    private func isUnderTheWords(_ block: String, in path: String) -> Bool {
        let note = read(path)
        guard let words = note.range(of: "The words after it."), let moved = note.range(of: block) else { return false }
        return words.lowerBound < moved.lowerBound
    }

    func test13ATableCodeAndAPostMoveWhole() throws {
        for (kind, block) in Self.blocks {
            try open(note: "\(kind) block")
            selectFirstBlock()
            shot("block-\(kind)")
            more("Move down")
            wait("\(kind) goes under the words whole") { isUnderTheWords(block, in: "Notes/\(kind) block.md") }
        }
    }

    func test14AHeldTableIsDraggedWhole() throws {
        let (kind, block) = Self.blocks[0]
        try write("# \(kind) block\n\n\(block)\n\nThe words after it.\n\nThe last words.\n", to: "Notes/\(kind) block.md")
        try open(note: "\(kind) block")
        // Beside the words: a hold on a word links it.
        pt(130, Self.firstRow + 22).press(forDuration: 0.7, thenDragTo: pt(200, 470), withVelocity: .slow, thenHoldForDuration: 0.6)
        wait("the table lands lower, whole") { isUnderTheWords(block, in: "Notes/\(kind) block.md") }
        p(1)
        shot("block-dragged")
    }

    func test15ATableRowMovesInItsTable() throws {
        let (kind, block) = Self.blocks[0]
        try write("# \(kind) block\n\n\(block)\n\nThe words after it.\n", to: "Notes/\(kind) block.md")
        try open(note: "\(kind) block")
        // A word of the first body row selected: its menu has the table's.
        let cell = pt(44, Self.firstRow + 68)
        cell.tap()
        p(1.2)
        cell.doubleTap()
        let table = app.menuItems["Table"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 5), "the Table menu")
        table.tap()
        let down = app.descendants(matching: .any)["Move row down"].firstMatch
        XCTAssertTrue(down.waitForExistence(timeout: 5), "Move row down")
        shot("table-menu")
        down.tap()
        wait("Luca is above Anna, the header still first") {
            read("Notes/\(kind) block.md").contains("| Name | Role |\n| --- | --- |\n| Luca | Build |\n| Anna | Design |")
        }
    }

    func test16ABlocksLinkThenZoomAndSwipeBack() throws {
        try open(note: "Nested list")
        selectFirstBlock()
        more("Copy link")
        wait("the block has an id") { read("Notes/Nested list.md").range(of: #"- Parent point \^[a-z0-9]{6}\n"#, options: .regularExpression) != nil }
        p(1)
        if !app.buttons["Done, 1 block selected"].firstMatch.exists { selectFirstBlock() }
        more("Zoom")
        p(1.5)
        shot("block-zoomed")
        let words = { self.shown(self.app.textViews)?.value as? String ?? "" }
        XCTAssertTrue(words().contains("Child after a gap"), "the child after a blank line is in its parent: \(words())")
        pt(2, 420).press(forDuration: 0.02, thenDragTo: pt(330, 420), withVelocity: .fast, thenHoldForDuration: 0)
        p(1.5)
        shot("block-zoom-back")
        XCTAssertTrue(words().contains("Last point"), "the swipe back shows the whole note: \(words())")
        pt(2, 420).press(forDuration: 0.02, thenDragTo: pt(330, 420), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.textFields["Search anything…"].firstMatch.waitForExistence(timeout: 5), "the next one closes it")
    }

    func test17ATypedNoteShowsItsTagsAndNoEmptyCard() throws {
        try open(note: "Dusk Bot")
        let summary = app.buttons["properties-summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5), "the folded properties")
        XCTAssertEqual(summary.value as? String, "Company, client, voice", "its type, then its tags")
        // Back and the note's actions are the same round button, same inset.
        let back = app.buttons["back-history"].firstMatch.frame, more = app.buttons["Note actions"].firstMatch.frame
        XCTAssertEqual(back.width, more.width, accuracy: 1, "\(back) \(more)")
        XCTAssertEqual(back.height, more.height, accuracy: 1, "\(back) \(more)")
        XCTAssertEqual(back.minX, app.frame.maxX - more.maxX, accuracy: 1, "\(back) \(more)")
        shot("typed-tags")
        summary.tap()
        XCTAssertTrue(app.buttons["2 empty"].firstMatch.waitForExistence(timeout: 5), "its two empty fields, folded")
        for tag in ["client", "voice"] { XCTAssertTrue(app.buttons["Tag \(tag)"].firstMatch.exists, tag) }
        p(1)
        shot("typed-tags-open")
        XCTAssertLessThan(app.buttons["add-property"].firstMatch.frame.minY - app.buttons["Tag client"].firstMatch.frame.maxY, 20, "nothing between the tags and the footer")
    }

    func test18APlainNoteShowsItsTags() throws {
        try open(note: "Plain tags")
        for tag in ["recipe", "summer"] { XCTAssertTrue(app.buttons["Tag \(tag)"].firstMatch.waitForExistence(timeout: 5), tag) }
        shot("plain-tags")
    }

    func test19TheBarNamesTheSectionAndOpensTheOutline() throws {
        try open(note: "Reading log")
        let bar = app.navigationBars.firstMatch, title = app.buttons["note-bar-title"].firstMatch
        XCTAssertTrue(bar.buttons["Open folder Notes"].waitForExistence(timeout: 5), "the folder in the bar at first")
        for _ in 0..<4 { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(title.waitForExistence(timeout: 5), "scrolled, the title and its section")
        p(1.5)
        let now = title.value as? String ?? ""
        XCTAssertTrue(now.hasPrefix("Chapter"), "the section on screen: \(now)")
        shot("outline-follows")
        title.tap()
        let row = app.buttons[now].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5) && row.isSelected, "the list opens on \(now)")
        p(1)
        shot("outline-open")
        let panel = app.otherElements["outline-panel"].firstMatch.frame
        XCTAssertEqual(panel.midX, bar.frame.midX, accuracy: 2, "centred under the bar")
        XCTAssertEqual(panel.minY, bar.frame.maxY, accuracy: 12, "it drops from the bar")
        let chapter = now.split(separator: " ").last.flatMap { Int($0) } ?? 0
        app.buttons["Chapter \(chapter + 2)"].firstMatch.tap()
        wait("the page goes to the heading picked") { (title.value as? String) == "Chapter \(chapter + 2)" }
        XCTAssertTrue(row.waitForNonExistence(timeout: 3), "the list folds back")
    }

    /// The strips beside the keyboard's round corners are the page's own
    /// colour, not the system's black or white.
    func test22ThePageGoesOnBehindTheKeyboard() throws {
        launch()
        app.buttons["Notes"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch.tap()
        let field = app.textFields["Search anything…"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8), "the search field")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard")
        p(1)
        let image = shot("keyboard-corners")
        // The suggestions row sits above what the keyboard's frame says.
        let top = app.keyboards.firstMatch.frame.minY
        let column = try (Int(top) - 60...Int(top) + 10).map { try colour(image, x: 0.7, y: CGFloat($0)) }
        let page = try colour(image, x: 0.7, y: top - 120)
        for (i, dot) in column.enumerated() where dot == [0, 0, 0] || dot == [255, 255, 255] {
            XCTFail("\(dot) at \(Int(top) - 60 + i), beside a page of \(page)")
            break
        }
    }

    private func colour(_ image: UIImage, x: CGFloat, y: CGFloat) throws -> [UInt8] {
        let whole = try XCTUnwrap(image.cgImage), scale = CGFloat(whole.width) / app.frame.width
        let dot = try XCTUnwrap(whole.cropping(to: CGRect(x: (x * scale).rounded(), y: (y * scale).rounded(), width: 1, height: 1)))
        var rgba = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        rgba.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return Array(rgba.prefix(3))
    }

    func test20AFileNamesItsNoteEverywhere() throws {
        // A vault that names files after titles, only for this flow.
        launch()
        try write("{}", to: ".obsidian/app.json")
        defer { try? FileManager.default.removeItem(at: vault.appendingPathComponent(".obsidian")) }
        try open(note: "Desktop UI references")
        XCTAssertEqual(app.staticTexts["note-inline-title"].firstMatch.label, "Desktop UI references", "the title is the file's name")
        let text = shown(app.textViews)?.value as? String ?? ""
        XCTAssertTrue(text.contains("Web/Desktop app references"), "its heading stays in the text: \(text)")
        shot("file-name")
    }

    func test21NestedTagsOpenUnderTheirParent() throws {
        launch()
        app.buttons["Notes"].firstMatch.tap()
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch.tap()
        app.buttons["Types"].firstMatch.tap()
        let parent = app.buttons["Open Domain"].firstMatch
        for _ in 0..<4 where !parent.isHittable { app.swipeUp() }
        XCTAssertTrue(parent.waitForExistence(timeout: 5), "the tag above")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ai'")).firstMatch.exists, "closed at first")
        parent.tap()
        let child = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ai'")).firstMatch
        XCTAssertTrue(child.waitForExistence(timeout: 5), "the tag under it")
        p(0.6)
        shot("nested-tags")
        child.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Agents map'")).firstMatch.waitForExistence(timeout: 8), "its page lists the note")
        shot("nested-tag-page")
    }

    func test23ABlockMovedToAnotherNoteKeepsItsLinks() throws {
        try write("# Move source\n\n- Moved line, see [[#^stay01]] ^move01\n- Line that stays ^stay01\n- Points at [[#^move01]]\n", to: "Notes/Move source.md")
        try write("# Move target\n\nAlready here, see [[Move source#^move01]].\n", to: "Notes/Move target.md")
        try write("# Move witness\n\nFrom outside: [[Move source#^move01]] and [[Move source#^stay01]]\n", to: "Notes/Move witness.md")
        try open(note: "Move source")
        selectFirstBlock()
        app.buttons["Move"].firstMatch.tap()
        let search = app.searchFields["Move to note…"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "the note picker")
        search.tap()
        search.typeText("Move target")
        // The open note names the target too, under the sheet: the list's row also says its folder.
        let row = button("Move target, Notes", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 6), "the target in the list")
        XCTAssertTrue(row.isHittable, "the target's row can be tapped")
        shot("block-move-pick")
        row.tap()
        wait("the line lands, its link to the line that stayed names the note it left") {
            read("Notes/Move target.md") == "# Move target\n\nAlready here, see [[#^move01]].\n- Moved line, see [[Move source#^stay01]] ^move01\n"
        }
        wait("the note it left points at it there") {
            read("Notes/Move source.md") == "# Move source\n\n- Line that stays ^stay01\n- Points at [[Move target#^move01]]\n"
        }
        wait("a third note follows it too, and only it") {
            read("Notes/Move witness.md").contains("[[Move target#^move01]] and [[Move source#^stay01]]")
        }
        p(1)
        shot("block-moved")
    }

    /// Typed, left at once, moved from the list: the letters go along.
    func test24ANoteMovedRightAfterTypingTakesItsWords() throws {
        try write("# Swipe source\n\nFirst words\n", to: "Notes/Swipe source.md")
        try write("# Elsewhere\n", to: "Projects/Elsewhere.md")
        try open(note: "Swipe source")
        let editor = try XCTUnwrap(shown(app.textViews), "the note")
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        p(1)
        app.typeText(" and the last ones")
        app.navigationBars.buttons.firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Swipe source'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), "back in the list")
        row.swipeLeft()
        let move = app.buttons["Move"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 5), "the swipe's Move")
        shot("swipe-move")
        move.tap()
        let folder = app.buttons["Projects"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 6), "the folder picker")
        folder.tap()
        wait("the note at its new place has the words") { read("Projects/Swipe source.md").contains("and the last ones") }
        p(2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appendingPathComponent("Notes/Swipe source.md").path), "nothing is left at the old place")
        shot("swipe-moved")
    }

    /// Taps as soon as a note is open and as soon as it is left.
    func test25TappingWhileANoteOpensAndClosesKeepsKoreRunning() throws {
        launch()
        for _ in 1...5 {
            try search("Reading log", opens: "Reading log")
            for y in [0.3, 0.5, 0.7] { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).tap() }
            let back = app.navigationBars.buttons.firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 8), "the note's bar")
            back.tap()
            for y in [0.5, 0.3] { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).tap() }
            XCTAssertEqual(app.state, .runningForeground)
            app.terminate()
            launch()
        }
    }

    /// The marker is the fold: in the file, and there again after a relaunch.
    func test26AFoldedBulletStaysFoldedInTheFile() throws {
        let path = "Notes/Fold list.md"
        try write("# Fold list\n\n- Parent point\n  - Hidden child\n- [ ] Call Anna\n", to: path)
        try open(note: "Fold list")
        shot("bullet-open")
        pt(Self.foldX, Self.firstRow + 8).tap()
        wait("the fold is the + marker") { read(path).contains("+ Parent point\n  - Hidden child\n- [ ] Call Anna") }
        p(1)
        shot("bullet-folded")
        app.terminate()
        try open(note: "Fold list")
        // The child is out of the page: the second row is the to-do, and a swipe right ticks it.
        let second = Self.firstRow + 42
        pt(100, second).press(forDuration: 0.02, thenDragTo: pt(250, second), withVelocity: .slow, thenHoldForDuration: 0.1)
        wait("still folded: the to-do is on the second row") { read(path).contains("+ Parent point\n  - Hidden child\n- [x] Call Anna") }
        pt(Self.foldX, Self.firstRow + 8).tap()
        wait("opened, the marker is - again") { read(path).contains("- Parent point\n  - Hidden child\n- [x] Call Anna") }
        p(1)
        shot("bullet-opened")
    }

    func test27ASwipeBackFromAZoomGoesUpOneLevel() throws {
        try write("# Zoom levels\n\n- Outer\n  - Middle\n    - Inner leaf\n- Other\n", to: "Notes/Zoom levels.md")
        try open(note: "Zoom levels")
        let third = Self.firstRow + 74
        pt(300, third).press(forDuration: 0.02, thenDragTo: pt(150, third), withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 5), "the swipe selects the block")
        more("Zoom")
        let middle = app.buttons["Back to Middle"].firstMatch, outer = app.buttons["Back to Outer"].firstMatch, note = app.buttons["Back to Zoom levels"].firstMatch
        XCTAssertTrue(middle.waitForExistence(timeout: 5), "zoomed on the inner leaf")
        shot("zoom-inner")
        func swipeBack() {
            p(1)
            pt(2, 420).press(forDuration: 0.02, thenDragTo: pt(330, 420), withVelocity: .fast, thenHoldForDuration: 0)
        }
        swipeBack()
        wait("one swipe: Middle, with Outer above it") { !middle.exists && outer.exists }
        swipeBack()
        wait("two: Outer, with the note above it") { !outer.exists && note.exists }
        swipeBack()
        wait("three: the whole note") { !note.exists }
        XCTAssertTrue((shown(app.textViews)?.value as? String ?? "").contains("Other"))
        swipeBack()
        XCTAssertTrue(app.textFields["Search anything\u{2026}"].firstMatch.waitForExistence(timeout: 5), "the next one closes it")
    }

    func test28ReturnInABulletListKeepsItsMarkerAndItsChildren() throws {
        let plain = "Notes/Plus list.md", folded = "Notes/Folded end.md"
        try write("# Plus list\n\n+ First\n", to: plain)
        try open(note: "Plus list")
        pt(200, Self.firstRow + 8).tap()
        p(1)
        app.typeText("\nSecond")
        wait("a plain + list goes on with +") { read(plain).contains("+ First\n+ Second") }
        try write("# Folded end\n\n+ First\n  - Its child\n- Last\n", to: folded)
        app.terminate()
        try open(note: "Folded end")
        pt(250, Self.firstRow + 8).tap()
        p(1)
        app.typeText("\nSecond")
        wait("the new bullet goes under the folded one's lines") { read(folded).contains("+ First\n  - Its child\n- Second\n- Last") }
        shot("return-after-folded")
    }

    /// A type that keeps its notes in Trips: a note elsewhere is offered the
    /// move, one tap or two move it once, and a note in its own folder there stays.
    func test29MoveToATypesFolderMovesOnceAndIsOfferedOnlyOutsideIt() throws {
        try write("---\nkore: tag\nfolder: Trips\n---\n# Expedition\n", to: "tags/expedition.md")
        try write("---\ntags: [expedition]\n---\n# North ridge\n\nRopes and tents.\n", to: "Notes/North ridge.md")
        try write("---\ntags: [expedition]\n---\n# South face\n\nAt home already.\n", to: "Trips/South face/South face.md")
        try write("# Ridge log\n\nSee [[Notes/North ridge]].\n", to: "Notes/Ridge log.md")
        let move = app.buttons["Move to Trips"].firstMatch
        try open(note: "North ridge")
        XCTAssertTrue(move.waitForExistence(timeout: 6), "a note outside its type's folder is offered the move")
        shot("type-move-offered")
        move.doubleTap()
        wait("the note is in the type's folder, its link too") {
            read("Trips/North ridge.md").contains("Ropes and tents.") && read("Notes/Ridge log.md").contains("[[Trips/North ridge]]")
        }
        XCTAssertFalse(app.buttons["operation-pill"].firstMatch.waitForExistence(timeout: 2), "the second tap fails nothing")
        XCTAssertTrue(app.buttons["Open folder Trips"].firstMatch.waitForExistence(timeout: 6), "the page is back, in its new folder")
        XCTAssertTrue(app.buttons["properties-summary"].firstMatch.waitForExistence(timeout: 5), "with its type")
        XCTAssertFalse(move.exists, "nothing left to offer")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appendingPathComponent("Notes/North ridge.md").path), "nothing is left at the old place")
        shot("type-move-done")
        app.terminate()
        try open(note: "South face")
        XCTAssertTrue(app.buttons["properties-summary"].firstMatch.waitForExistence(timeout: 5), "the note, with its type")
        XCTAssertFalse(move.exists, "a note in a folder of its own under the type's is at home")
        shot("type-move-at-home")
    }

    /// The speed log of real use: the times of what a person does reach its
    /// file, and none of their words do.
    func test30UseLeavesTimesAndNeverWords() throws {
        try write("# Quokkaword plan\n\nQuokkaword in the text.\n\n#quokkatag\n", to: "Quokkafolder/Quokkaword plan.md")
        launch()
        app.terminate()
        let file = container.appendingPathComponent("Library/speed-e2e.json")
        try? FileManager.default.removeItem(at: file)
        func log() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
        launch(["-KoreSpeedFile", file.path])
        try search("Quokkaword", opens: "Quokkaword plan")
        p(2)
        try XCTUnwrap(shown(app.textViews), "the note").tap()
        p(1)
        app.typeText("Quokkatyped ")
        wait("the words are saved") { read("Quokkafolder/Quokkaword plan.md").contains("Quokkatyped") }
        // Leaving the app writes what is pending.
        XCUIDevice.shared.press(.home)
        wait("leaving Kore writes the log") { log().contains("\"action\":\"save\"") }
        app.terminate()
        launch(["-KoreSpeedFile", file.path])
        app.buttons["Notes"].firstMatch.tap()
        p(1)
        app.buttons["Daily"].firstMatch.tap()
        p(2)
        // Where the file is shared from: Settings, About Kore, Timings.
        try XCTUnwrap(shown(app.buttons.matching(identifier: "Settings")), "Settings").tap()
        let about = app.buttons["About Kore"].firstMatch, timings = app.buttons["Timings"].firstMatch
        XCTAssertTrue(about.waitForExistence(timeout: 8), "Settings opens")
        for _ in 0..<4 where !about.isHittable { app.swipeUp() }
        about.tap()
        XCTAssertTrue(timings.waitForExistence(timeout: 5), "About Kore opens")
        timings.tap()
        let share = app.buttons["Share speed data"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5) && share.isEnabled, "the speed log can be shared")
        shot("speed-timings")
        XCUIDevice.shared.press(.home)
        wait("the second time too") { log().contains("\"action\":\"tab\"") }
        print("[e2e] speed log: \(log())")
        for action in ["launch", "launchList", "search", "noteSmall", "keystroke", "save", "tab"] { XCTAssertTrue(log().contains("\"action\":\"\(action)\""), "\(action) was timed") }
        for word in ["quokka", ".md", "documents"] { XCTAssertFalse(log().lowercased().contains(word), "“\(word)” is not in the speed log") }
    }
}
