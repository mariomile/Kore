import XCTest

/// Every page and every Settings page in the smallest window and in a usual
/// one: no control past the window's side, no two in one place, no short words
/// cut. Pages were fixed one at a time for years of these; this holds them all.
final class EveryPageFlowUITests: KoreFlowTestCase {
    /// Both fit the free part of the smallest screen CI has, 1280 by 695.
    private static let sizes = [("small", CGSize(width: 760, height: 520)), ("usual", CGSize(width: 1240, height: 680))]
    private static let pages = ["Pencil", "Note", "Checklist", "Chat", "Graph", "Layers"]
    private static let settings = ["sync", "ai", "agents", "integrations", "appearance", "writing", "vault", "about"]

    /// Faults there were when this flow was written, waiting for their fix:
    /// a note and its versions side by side need more than a small page has.
    private static let known: Set<String> = [
        "Versions, small | cut at the side | Agents",
        "Versions, small | cut at the side | Now, The note as it is now",
        "Versions, small | cut at the side | #, Claude, “Added the follow-up from today’s call”",
        "Versions, small | cut at the side | #, Kore, Kore sync, from the backup",
        "Versions, small | cut at the side | #, iPhone, Created",
    ]

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    @MainActor func testEveryPageFitsItsWindow() {
        for (name, size) in Self.sizes {
            let app = launch(size)
            for page in Self.pages {
                let button = element(app, "sidebar.nav.\(page)")
                guard button.waitForExistence(timeout: 10) else { XCTFail("the sidebar has \(page)"); continue }
                button.click()
                look(app, "\(page), \(name)")
            }
            for note in ["Audit post", "Page key flow"] {
                quickOpen(app, note)
                look(app, "\(note), \(name)")
            }
            app.terminate()
        }
    }

    /// Each of a type's views, then the sheet that edits it.
    @MainActor func testEveryViewOfATypeFitsItsWindow() {
        for (name, size) in Self.sizes {
            let app = launch(size)
            openProjects(app)
            for view in ["all", "grid", "board", "calendar", "timeline"] {
                let tab = element(app, "type.view.\(view)")
                guard tab.waitForExistence(timeout: 20) else { XCTFail("the type has \(view)"); continue }
                tab.click()
                look(app, "Type \(view), \(name)", board: true)
            }
            element(app, "type.view.all").click()
            pick(app, "Edit the type", from: named(app, "More"))
            XCTAssertTrue(element(app, "kore.dialog").waitForExistence(timeout: 10), "the type editor opens")
            look(app, "Edit type, \(name)")
            app.terminate()
        }
    }

    /// The month over the day, and a note beside its earlier versions.
    @MainActor func testTheMonthAndTheVersionsFitTheirWindow() {
        for (name, size) in Self.sizes {
            let app = launch(size, ["-KoreDemoVersions", "YES"])
            element(app, "sidebar.nav.Pencil").click()
            let month = named(app, "Month view · pinch in")
            guard month.waitForExistence(timeout: 10) else { XCTFail("the day has its month button"); continue }
            month.click()
            look(app, "Month, \(name)")
            app.typeKey(.escape, modifierFlags: [])
            quickOpen(app, "Page key flow")
            menu(app, "Version History")
            XCTAssertTrue(named(app, "Versions").waitForExistence(timeout: 15), "the versions are beside the note")
            look(app, "Versions, \(name)")
            app.terminate()
        }
    }

    /// The pages that stop at a width of their own, and that width: each stands
    /// in the middle of the pane, its title at the column's edge.
    @MainActor func testAPageWithAColumnStandsInTheMiddle() {
        let app = launch(Self.sizes[1].1, ["-kore.mac.sidebarWidth", "260"])
        for (page, width) in [("Activity", 720), ("Insights", 720), ("Bases", 704), ("Tasks", 816)] as [(String, CGFloat)] {
            menu(app, page)
            sleep(2)
            shot(app, "column-\(page)")
            guard let tree = try? app.windows.firstMatch.snapshot() else { XCTFail("\(page): the page could not be read"); continue }
            let parts = all(LayoutNode(tree))
            // The page's own scroller is wider than the sidebar's; the tabs' is
            // a low strip, and a tab's title stands in the title bar.
            let bar: CGFloat = 44
            guard let pane = parts.filter({ $0.kind == .scroller && $0.frame.height > bar * 2 }).map(\.frame).max(by: { $0.width < $1.width }),
                  let title = parts.first(where: { $0.kind == .words && $0.name == page && $0.frame.minX >= pane.minX && $0.frame.minY >= tree.frame.minY + bar })?.frame
            else { XCTFail("\(page): no title"); continue }
            XCTAssertGreaterThan(pane.width, width + 100, "\(page): the pane is wide enough to tell")
            // A scroll bar that always shows moves a column by half its own width.
            XCTAssertEqual(title.minX - pane.minX, (pane.width - width) / 2, accuracy: 9, "\(page) stands in the middle")
        }
    }

    @MainActor func testEverySettingsPageFitsASmallWindow() {
        for page in Self.settings {
            let app = launch(Self.sizes[0].1, ["-kore.mac.settingsPage", page])
            menu(app, "Settings…")
            look(app, "Settings \(page), small")
            shot(app, "settings-\(page)-small")
            expectTitleOverItsColumn(app, page)
            app.terminate()
        }
    }

    /// The title of a Settings page starts where its column does: something
    /// under it begins there, a word or a card, and no word begins before.
    @MainActor private func expectTitleOverItsColumn(_ app: XCUIApplication, _ page: String) {
        let title = element(app, "settings.title").frame
        guard let card = try? element(app, "settings.card").snapshot() else { return XCTFail("\(page): Settings could not be read") }
        let under = all(LayoutNode(card)).filter { $0.kind != .other && $0.frame.minY >= title.maxY && $0.frame.minX > title.minX - 60 }
        XCTAssertTrue(under.contains { abs($0.frame.minX - title.minX) <= 1 }, "\(page): nothing starts under the title, at \(title.minX)")
        let before = under.filter { $0.kind == .words && $0.frame.minX < title.minX - 1 }.map(\.name)
        XCTAssertEqual(before, [], "\(page): words start before the title")
    }

    private func all(_ node: LayoutNode) -> [LayoutNode] { [node] + node.children.flatMap(all) }

    @MainActor private func look(_ app: XCUIApplication, _ page: String, board: Bool = false) {
        sleep(2)
        expectWholeLayout(of: app.windows.firstMatch, page: page, board: board, known: Self.known)
    }

    /// The app in a window of `size`.
    private func launch(_ size: CGSize, _ extra: [String] = []) -> XCUIApplication {
        let app = launch(["-KoreWindowSize", "\(Int(size.width))x\(Int(size.height))"] + extra)
        let window = app.windows.firstMatch
        for _ in 0..<20 {
            let now = window.frame.size
            if abs(now.width - size.width) <= 8, abs(now.height - size.height) <= 8 { return app }
            usleep(500_000)
        }
        XCTFail("the window is \(window.frame.size), \(size) was asked")
        return app
    }
}
