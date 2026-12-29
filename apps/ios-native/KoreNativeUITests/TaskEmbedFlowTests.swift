import XCTest

/// Tasks that hold a post, a video or a picture: each row reads as words and a
/// line per embed, and an edit keeps what the note stores beside the post.
/// The test writes its own vault.
final class TaskEmbedFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: URL { URL(fileURLWithPath: (env["KORE_VAULT"] ?? "/nonexistent") + "-task-embeds") }
    private var note: URL { vault.appendingPathComponent("Launch.md") }

    private let post = #"![](https://x.com/ada/status/1868000000000000001)<!-- {"snapshot":{"kind":"x-post","data":{"id":"1868000000000000001","author":{"name":"Ada Lovelace","handle":"ada"},"body":[{"type":"text","text":"A bar that follows the note you are in, and says who is writing."}]}}} -->"#
    private let video = #"![](https://www.youtube.com/watch?v=aircAruvnKk)<!-- {"snapshot":{"kind":"youtube-video","data":{"title":"A tour of the engine","author_name":"Ada"}}} -->"#

    private func text(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/task-embeds-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    func testRowsReadAsWordsAndEditingKeepsTheSnapshot() throws {
        try? FileManager.default.removeItem(at: vault)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try "# Launch\n\n- [ ] Build a bar like \(post) ^em0001\n- [ ] Watch \(video) ^em0002\n- [ ] Drop this column ![[Pasted image 20260712181836.png]], then give the buttons room. ^em0003\n- [ ] \(post) ^em0004\n"
            .write(to: note, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Tasks"].firstMatch.waitForExistence(timeout: 15))
        app.buttons["Tasks"].firstMatch.tap()
        // The All view's chip is past the screen's edge, and Notes has an "All notes" of its own.
        // Notes, built behind, has a Projects folder too.
        let projects = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Projects'"))
        XCTAssertTrue(projects.firstMatch.waitForExistence(timeout: 10), "the views")
        try XCTUnwrap(projects.allElementsBoundByIndex.first(where: \.isHittable), "the Projects view").swipeLeft()
        let all = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'All' AND NOT label BEGINSWITH 'All notes'")).firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10), "the All view")
        all.tap()

        XCTAssertTrue(text("Build a bar like").waitForExistence(timeout: 10))
        XCTAssertTrue(text("Ada Lovelace · A bar that follows").exists, "the post on one line")
        XCTAssertTrue(text("A tour of the engine").exists, "the video by its title")
        XCTAssertTrue(text("Drop this column, then give the buttons room.").exists, "the picture is out of the words")
        for raw in ["snapshot", "Pasted image", "!["] { XCTAssertFalse(text(raw).exists, "no row shows \(raw)") }
        shot("rows")

        text("Build a bar like").tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10), "a tap opens the task")
        shot("sheet")
        let shown = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'snapshot'")).firstMatch
        XCTAssertFalse(shown.exists, "the field hides the stored data")
        save.tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).contains("- [ ] Build a bar like \(post) ^em0001\n"), "saving kept the snapshot")
    }
}
