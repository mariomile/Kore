import XCTest

/// Tauri #976: Back and the trailing round button sit in one place on every
/// pushed screen: All notes, a folder, a type page, a note and Settings.
/// The vault pins the `project` type and the `Active/Projects` folder.
///
///     KORE_VAULT=<vault> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/BackPlacementTests
final class BackPlacementTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
    }

    private func p(_ seconds: Double = 1) { Thread.sleep(forTimeInterval: seconds) }

    /// The first visible button among `names`, by label.
    private func visible(_ names: [String]) -> CGRect? {
        for name in names {
            for button in app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
            where button.frame.minY < 130 && button.frame.width > 0 && button.isHittable {
                return button.frame
            }
        }
        return nil
    }

    /// Back, and the trailing round button when the screen has one.
    private func bar(_ screen: String, trailing names: [String] = []) -> (back: CGRect, trailing: CGRect?) {
        let back = visible(["Back"]) ?? .zero
        let trailing = visible(names)
        print("[back-placement] \(screen) back=\(back) trailing=\(trailing.map { "\($0)" } ?? "none")")
        return (back, trailing)
    }

    /// Same line, same gutter. A system bar item reports its frame inside
    /// its glass (4 pt in from what is drawn), so edges may differ by that.
    private func assertSame(_ a: CGRect, _ b: CGRect, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.midY, b.midY, accuracy: 1, "\(what): centre line", file: file, line: line)
        XCTAssertEqual(a.minX, b.minX, accuracy: 4.5, "\(what): left edge", file: file, line: line)
    }

    private func pushHome(_ prefix: String) {
        app.buttons["Notes"].firstMatch.tap()
        p()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 4), "the Notes home has \(prefix)")
        row.tap()
        p(1.2)
    }

    private func pop() {
        app.buttons.matching(NSPredicate(format: "label == %@", "Back")).allElementsBoundByIndex.first { $0.frame.minY < 130 && $0.isHittable }?.tap()
        p()
    }

    func testBackAndTrailingStayPut() {
        pushHome("All notes")
        let all = bar("all-notes")
        pop()

        pushHome("Projects")
        let folder = bar("folder", trailing: ["More"])
        pop()

        pushHome("Project")
        let type = bar("type", trailing: ["Project settings"])
        // A note from the type page.
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Atlas")).firstMatch.tap()
        p(1.5)
        let note = bar("note", trailing: ["Note actions"])
        pop(); pop()

        app.buttons["Daily"].firstMatch.tap()
        p()
        app.buttons["Settings"].firstMatch.tap()
        p(1.2)
        let settings = bar("settings")

        for (name, screen) in [("folder", folder), ("type", type), ("note", note), ("settings", settings)] {
            assertSame(screen.back, all.back, "Back on \(name)")
        }
        for (name, screen) in [("type", type), ("note", note)] {
            guard let trailing = screen.trailing, let reference = folder.trailing else { XCTFail("no trailing button on \(name)"); continue }
            XCTAssertEqual(trailing.midY, reference.midY, accuracy: 1, "the trailing button's centre line on \(name)")
            XCTAssertEqual(trailing.midX, reference.midX, accuracy: 1, "the trailing button's centre on \(name)")
        }
    }
}
