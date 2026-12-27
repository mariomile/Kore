import XCTest

/// Every page and every Settings page in the smallest window and in a usual
/// one: no control past the window's side, no two in one place, no short words
/// cut. Pages were fixed one at a time for years of these; this holds them all.
final class EveryPageFlowUITests: KoreFlowTestCase {
    private static let sizes = [("small", CGSize(width: 760, height: 480)), ("usual", CGSize(width: 1240, height: 780))]
    private static let pages = ["Pencil", "Note", "Checklist", "Chat", "Graph", "Layers"]
    private static let settings = ["sync", "ai", "agents", "integrations", "appearance", "writing", "vault", "about"]

    /// Faults there were when this flow was written, waiting for their fix.
    private static let known: Set<String> = []

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    @MainActor func testEveryPageFitsItsWindow() {
        let app = launch()
        for (name, size) in Self.sizes {
            resize(app, to: size)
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
        }
    }

    /// Each of a type's views, then the sheet that edits it.
    @MainActor func testEveryViewOfATypeFitsItsWindow() {
        let app = launch()
        for (name, size) in Self.sizes {
            resize(app, to: size)
            openProjects(app)
            for view in ["all", "grid", "board", "calendar", "timeline"] {
                let tab = element(app, "type.view.\(view)")
                guard tab.waitForExistence(timeout: 20) else { XCTFail("the type has \(view)"); continue }
                tab.click()
                look(app, "Type \(view), \(name)")
            }
            element(app, "type.view.all").click()
            pick(app, "Edit the type", from: named(app, "More"))
            XCTAssertTrue(element(app, "kore.dialog").waitForExistence(timeout: 10), "the type editor opens")
            look(app, "Edit type, \(name)")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(element(app, "kore.dialog").waitForNonExistence(timeout: 5), "Escape closes the type editor")
        }
    }

    /// The month over the day, and a note beside its earlier versions.
    @MainActor func testTheMonthAndTheVersionsFitTheirWindow() {
        let app = launch(["-KoreDemoVersions", "YES"])
        for (name, size) in Self.sizes {
            resize(app, to: size)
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
            named(app, "Close").click()
        }
    }

    @MainActor func testEverySettingsPageFitsASmallWindow() {
        for page in Self.settings {
            let app = launch(["-kore.mac.settingsPage", page])
            resize(app, to: Self.sizes[0].1)
            menu(app, "Settings…")
            look(app, "Settings \(page), small")
            expectTitleOverItsColumn(app, page)
            app.terminate()
        }
    }

    /// The title of a Settings page starts where its sections' names do.
    private func expectTitleOverItsColumn(_ app: XCUIApplication, _ page: String) {
        let title = element(app, "settings.title").frame
        let under = app.windows.firstMatch.staticTexts.allElementsBoundByIndex.map(\.frame)
            .filter { $0.minY >= title.maxY && $0.minX > title.minX - 60 }
        XCTAssertEqual(under.map(\.minX).min() ?? 0, title.minX, accuracy: 1, "\(page): the title stands over its column")
    }

    @MainActor private func look(_ app: XCUIApplication, _ page: String) {
        sleep(2)
        expectWholeLayout(of: app.windows.firstMatch, page: page, known: Self.known)
    }

    /// Drags the window's bottom right corner until it has `size`.
    private func resize(_ app: XCUIApplication, to size: CGSize) {
        let window = app.windows.firstMatch
        for _ in 0..<3 {
            let now = window.frame.size
            guard abs(now.width - size.width) > 8 || abs(now.height - size.height) > 8 else { return }
            let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -1, dy: -1))
            corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(CGVector(dx: size.width - now.width, dy: size.height - now.height)))
            usleep(400_000)
        }
        XCTFail("the window is \(window.frame.size), \(size) was asked")
    }
}
