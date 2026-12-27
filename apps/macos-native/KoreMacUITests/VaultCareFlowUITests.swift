import XCTest

/// Vaults and folders made, changed and left from the app; a note kept in both
/// versions; words that arrive from outside: kore:// links and Quick Entry.
final class VaultCareFlowUITests: KoreFlowTestCase {
    /// The app as a person's: a vault opened here joins the recent ones,
    /// which a run on `-KoreVaultPath` never does.
    private func launchOnMissingVault(_ extra: [String] = [], environment: [String: String] = [:]) throws -> (app: XCUIApplication, shelf: URL) {
        guard ProcessInfo.processInfo.environment["KORE_UITEST_SHELF"] != nil else { throw XCTSkip("only on CI: the recent vaults are this Mac's own") }
        let app = XCUIApplication()
        app.launchArguments = ["-kore.mac.vaultPath", "/nowhere/Studio Notes", "-ApplePersistenceIgnoreState", "YES",
                               "-NSAutomaticSpellingCorrectionEnabled", "NO", "-NSAutomaticCapitalizationEnabled", "NO"] + extra
        app.launchEnvironment = environment
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the window opens")
        return (app, flowRoot("KORE_UITEST_SHELF"))
    }

    private func isOpen(_ app: XCUIApplication, note: String) -> Bool {
        quickOpen(app, note)
        return holding(app, "Only in \(note).").waitForExistence(timeout: 10)
    }

    func testVaultsAreSwitchedAndAGoneOneIsForgotten() throws {
        let (app, _) = try launchOnMissingVault()
        let quay = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Quay vault'")).firstMatch
        XCTAssertTrue(quay.waitForExistence(timeout: 15), "the page lists the vaults this Mac knows")
        XCTAssertFalse(holding(app, "Sunk vault").exists, "one whose folder is gone is not offered")
        shot(app, "vaults-known")
        quay.click()
        XCTAssertTrue(isOpen(app, note: "Quay ledger"), "a click opens that vault")

        // The vault's name in the sidebar's foot opens the switch menu.
        let foot = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Quay vault' OR title == 'Quay vault'"))
            .allElementsBoundByIndex.max { $0.frame.minY < $1.frame.minY }
        pick(app, "Harbor vault", from: try XCTUnwrap(foot, "the sidebar's foot names the vault"))
        XCTAssertTrue(isOpen(app, note: "Harbor ledger"), "the menu switches to the other one")
        shot(app, "vault-switched")
    }

    func testANewVaultIsMadeFromAnEmptyFolder() throws {
        let (app, shelf) = try launchOnMissingVault()
        let open = element(app, "vault.open")
        XCTAssertTrue(open.waitForExistence(timeout: 15), "the first page opens a folder")
        open.click()
        let make = app.buttons["New Folder"].firstMatch
        XCTAssertTrue(make.waitForExistence(timeout: 10), "the panel makes folders too")
        app.typeKey("g", modifierFlags: [.command, .shift])
        sleep(1)
        app.typeText(shelf.path + "\r")
        sleep(2)
        make.click()
        let create = app.buttons["Create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10), "it asks for the folder's name")
        app.typeText("Fresh vault")
        create.click()
        XCTAssertTrue(create.waitForNonExistence(timeout: 5), "the folder is made")
        app.buttons["Open vault"].firstMatch.click()

        let day = app.textViews.firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 30), "the new vault opens on today")
        day.click()
        app.typeText("First words here")
        let fresh = shelf.appending(path: "Fresh vault")
        XCTAssertTrue(comesTrue { noteText(todayPath, in: fresh).contains("First words here") }, "and keeps what is written")
        shot(app, "vault-new")
    }

    /// GitHub is ci/flow-web.py, and git finds the repository on this disk.
    func testAVaultOpensFromGitHub() throws {
        let env = ProcessInfo.processInfo.environment
        guard let web = env["KORE_UITEST_WEB"], let config = env["KORE_UITEST_GITCONFIG"], let shelf = env["KORE_UITEST_SHELF"] else { throw XCTSkip("no ci/seed-flows.py") }
        let (app, _) = try launchOnMissingVault(["-KoreGitHubAPI", web, "-kore.mac.vaultsFolder", shelf], environment: ["GIT_CONFIG_GLOBAL": config])
        let from = element(app, "vault.fromGitHub")
        XCTAssertTrue(from.waitForExistence(timeout: 15), "the first page opens a vault from GitHub too")
        from.click()
        let repo = element(app, "github.openRepo"), token = element(app, "github.openToken"), open = element(app, "github.open")
        XCTAssertTrue(repo.waitForExistence(timeout: 10), "it asks for the repository")
        // The keyboard is in the field as the form opens, with no click.
        sleep(1)
        app.typeText("octoflow/harbour-notes")
        if !token.exists { named(app, "Use another").click() }
        token.click()
        app.typeText("wrong")
        open.click()
        XCTAssertTrue(holding(app, "GitHub didn’t accept this token").waitForExistence(timeout: 15), "a wrong token gets a plain answer")
        token.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("github_pat_flow")
        open.click()
        let anyway = named(app, "Open anyway")
        XCTAssertTrue(anyway.waitForExistence(timeout: 15), "a public repository asks first")
        shot(app, "vault-github-public")
        let vault = URL(fileURLWithPath: shelf).appending(path: "harbour-notes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.path), "and nothing is downloaded before the yes")
        anyway.click()
        XCTAssertTrue(isOpen(app, note: "Beacon ledger"), "its notes are here")
        XCTAssertTrue(noteText(".git/config", in: vault).contains("https://github.com/octoflow/harbour-notes.git"), "and it syncs with the repository")
        shot(app, "vault-github")
    }

    func testAFolderIsMadeRenamedAndMovedToTheTrash() {
        let app = launch()
        folderMenu(app, "Shelfflow", "New subfolder…")
        answerDialog(app, "Drawer")
        XCTAssertTrue(comesTrue { FileManager.default.fileExists(atPath: self.flowRoot().appending(path: "Shelfflow/Drawer").path) }, "the subfolder is on disk")

        folderMenu(app, "Shelfflow", "Rename…")
        answerDialog(app, "Shelfflow renamed")
        XCTAssertTrue(comesTrue { noteText("Shelfflow renamed/Shelf note.md").contains("On the shelf.") && noteText("Shelfflow/Shelf note.md").isEmpty },
                      "the folder moves with its note")
        shot(app, "folder-renamed")

        folderMenu(app, "Shelfflow renamed", "Move to Trash")
        let yes = element(app, "kore.dialog").buttons["Move to Trash"].firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 5), "it asks first")
        XCTAssertFalse(noteText("Shelfflow renamed/Shelf note.md").isEmpty, "and takes nothing before the answer")
        shot(app, "folder-trash")
        yes.click()
        XCTAssertTrue(comesTrue { !FileManager.default.fileExists(atPath: self.flowRoot().appending(path: "Shelfflow renamed").path) }, "the folder leaves the vault")
        XCTAssertTrue(element(app, "sidebar.folder.Shelfflow renamed").waitForNonExistence(timeout: 10), "and the sidebar")
    }

    func testKeepBothLeavesTheTwoVersionsInTheNote() {
        let before = noteText("Conflict flow.md")
        XCTAssertTrue(before.contains("<<<<<<<"), "the note was edited on two devices")
        let app = launch()
        quickOpen(app, "Conflict flow")
        let both = element(app, "conflict-keep-both")
        XCTAssertTrue(both.waitForExistence(timeout: 15), "the note offers to keep both")
        both.click()
        XCTAssertTrue(comesTrue {
            let now = noteText("Conflict flow.md")
            return !now.contains("<<<<<<<") && now.contains("January 12") && now.contains("January 14") && now.contains("twelve copies")
        }, "both versions stay, without markers")
        shot(app, "conflict-both")
        element(app, "notice.undo").click()
        XCTAssertTrue(comesTrue { noteText("Conflict flow.md") == before }, "Undo leaves the note as the other flows need it")
    }

    // MARK: Words from outside

    /// Opens a `kore://` link the way another app does, with Kore closed.
    private func follow(_ app: XCUIApplication, _ link: String) throws {
        app.terminate()
        app.open(try XCTUnwrap(URL(string: "kore://" + link)))
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "\(link) opens the app")
    }

    func testLinksOpenTheirPages() throws {
        let app = launch()
        try follow(app, "daily/2025-03-04")
        XCTAssertTrue(holding(app, "Walked the quay").waitForExistence(timeout: 20), "a day's link opens the day")
        try follow(app, "note/Keysflow%20harbor")
        XCTAssertTrue(holding(app, "A short note.").waitForExistence(timeout: 20), "a note's link opens the note")
        try follow(app, "search?q=keysflow")
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search notes'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "a search link opens Quick Open")
        XCTAssertEqual(field.value as? String, "keysflow", "with its words")
        try follow(app, "tasks")
        XCTAssertTrue(element(app, "tasks.new").waitForExistence(timeout: 20), "tasks opens Tasks")
        try follow(app, "graph")
        XCTAssertTrue(app.textFields.matching(NSPredicate(format: "placeholderValue == 'Find in graph'")).firstMatch.waitForExistence(timeout: 20), "graph opens the Graph")
        shot(app, "link-graph")
    }

    func testLinksWriteOnToday() throws {
        let app = launch()
        for (link, line) in [("append?text=Linkflow%20line", "- Linkflow line"), ("checkbox?text=Linkflow%20box", "- [ ] Linkflow box"),
                             ("task?text=Linkflow%20task", "+ [ ] Linkflow task")] {
            try follow(app, link)
            XCTAssertTrue(comesTrue(within: 20) { noteText(todayPath).components(separatedBy: "\n").contains(line) }, "\(link) writes “\(line)” on today")
        }
    }

    func testQuickEntryAnswersInAnotherApp() {
        // The stored chord may be the one QuickEntryShortcutFlowUITests recorded.
        let app = launch(["-kore.mac.quickEntry", "YES", "-kore.mac.quickEntry.shortcut", ""])
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "Finder is in front")
        finder.typeKey("/", modifierFlags: [.command, .shift])
        let field = app.textFields["Quick Entry"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "⇧⌘/ opens Quick Entry over Finder")
        field.typeText("Quickflow thought\r")
        XCTAssertTrue(comesTrue { noteText(todayPath).contains("- Quickflow thought") }, "Return adds the line to today")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "and the panel goes")
    }
}
