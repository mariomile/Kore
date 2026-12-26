import UIKit
import XCTest

/// Open with Kore on the real app: files that are not in the vault open where
/// they are, a note is written in place, and "Add to vault" puts a copy in
/// the folder used last. Vault: ci/make-vault.py; the files go beside it.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/OutsideFlowTests
final class OutsideFlowTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var folder: URL { URL(fileURLWithPath: vault).deletingLastPathComponent().appendingPathComponent("Downloads") }

    override func setUpWithError() throws {
        continueAfterFailure = false
        let disk = FileManager.default
        try? disk.setAttributes([.posixPermissions: 0o644], ofItemAtPath: folder.appendingPathComponent("locked.md").path)
        try? disk.removeItem(at: folder)
        try disk.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = [
            "route-notes.md": "# Route notes\n\nStart early, the north car park is full by nine.\n\n![Map](map.png)\n\n- [x] Print the map\n- [ ] Check the weather\n\nThe way back is on the east side. See [[Missing place]].\n",
            "locked.md": "# Rules of the park\n\nDogs on a lead, no fires.\n",
            "trail.html": "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><style>body{margin:32px;font:17px/1.5 system-ui;color:#17181c}</style><h1>The lake loop</h1><p>Keep the water on your left.</p>",
            "board.canvas": #"{"nodes":[{"id":"a","type":"text","text":"North car park","x":0,"y":0,"width":240,"height":120,"color":"4"},{"id":"b","type":"file","file":"route-notes.md","x":0,"y":200,"width":260,"height":200}],"edges":[{"id":"e","fromNode":"a","toNode":"b"}]}"#,
        ]
        for (name, text) in files { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        try disk.setAttributes([.posixPermissions: 0o444], ofItemAtPath: folder.appendingPathComponent("locked.md").path)
        let map = UIGraphicsImageRenderer(size: CGSize(width: 480, height: 300)).pngData { context in
            UIColor(red: 0.84, green: 0.89, blue: 0.78, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 480, height: 300))
            UIColor(red: 0.47, green: 0.7, blue: 0.78, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 120, y: 70, width: 240, height: 150))
        }
        try map.write(to: folder.appendingPathComponent("map.png"))
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: folder.appendingPathComponent("lake-loop.pdf")) { context in
            context.beginPage()
            ("Lake loop" as NSString).draw(at: CGPoint(x: 60, y: 60), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 34)])
        }
    }

    private func open(_ name: String) {
        app.terminate()
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light",
                               "-KoreStartURL", folder.appendingPathComponent(name).absoluteString]
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func bar(says words: String, line: UInt = #line) {
        let title = element("outside-bar-title")
        XCTAssertTrue(title.waitForExistence(timeout: 15), "the file's page is open", line: line)
        XCTAssertTrue(title.label.contains(words), "“\(title.label)” says \(words)", line: line)
    }

    private func waitFor(_ what: String, line: UInt = #line, _ holds: @escaping () -> Bool) {
        let seen = expectation(for: NSPredicate { _, _ in holds() }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [seen], timeout: 10), .completed, what, line: line)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/outside-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    /// How far the page's own colour strays along its left margin, from the
    /// screen's middle to its end, where nothing is written.
    private func groundSteps() -> Int {
        let image = XCUIScreen.main.screenshot().image
        guard let whole = image.cgImage else { return .max }
        let left = Int(6 * image.scale), middle = whole.height / 2, height = whole.height - middle
        var bytes = [UInt8](repeating: 0, count: height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let strip = whole.cropping(to: CGRect(x: left, y: middle, width: 1, height: height)),
                  let context = CGContext(data: buffer.baseAddress, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 1,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: height))
            return true
        }
        guard drawn, let darkest = bytes.min(), let lightest = bytes.max() else { return .max }
        return Int(lightest) - Int(darkest)
    }

    private func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    func testANoteIsWrittenInPlaceThenItsCopyGoesInTheVault() {
        let file = folder.appendingPathComponent("route-notes.md"), root = URL(fileURLWithPath: vault)
        for name in ["route-notes.md", "map.png"] { try? FileManager.default.removeItem(at: root.appendingPathComponent("Knowledge/" + name)) }
        open("route-notes.md")
        bar(says: "Downloads · Not in your vault")
        waitFor("the tab bar leaves its place to the button") { !self.app.buttons["Daily"].firstMatch.isHittable }
        shot("note")

        XCTAssertLessThanOrEqual(groundSteps(), 3, "the page's ground is one colour down to the screen's end, with no band behind the button")

        app.textViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).tap()
        app.typeText("Torch. ")
        waitFor("the button is away while you type") { !self.element("outside-add").isHittable }
        shot("note-typing")
        waitFor("the original has the words") { self.text(file).contains("Torch. ") }

        app.terminate()
        open("route-notes.md")
        bar(says: "Not in your vault")
        element("outside-add").tap()
        let knowledge = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Knowledge'")).firstMatch
        XCTAssertTrue(knowledge.waitForExistence(timeout: 10))
        knowledge.tap()
        XCTAssertTrue(element("outside-bar-title").waitForNonExistence(timeout: 10), "the page is the copy's")
        shot("added")
        XCTAssertTrue(text(root.appendingPathComponent("Knowledge/route-notes.md")).contains("Torch. "))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the original stays")

        // The folder used last is ready.
        open("map.png")
        bar(says: "Not in your vault")
        element("outside-add").tap()
        let last = element("folder-last-used")
        XCTAssertTrue(last.waitForExistence(timeout: 10))
        sleep(1)
        shot("picker")
        XCTAssertTrue(last.label.contains("Knowledge"), last.label)
        last.tap()
        XCTAssertTrue(element("outside-add").waitForNonExistence(timeout: 10))
        bar(says: "Knowledge")
        waitFor("the tab bar is back") { self.app.buttons["Daily"].firstMatch.isHittable }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Knowledge/map.png").path))
    }

    func testEveryKindOfFileOpensWhereItIs() {
        for name in ["lake-loop.pdf", "trail.html", "map.png", "board.canvas"] {
            open(name)
            bar(says: name)
            if name == "trail.html" {
                XCTAssertTrue(app.webViews.staticTexts["The lake loop"].waitForExistence(timeout: 30), "the web page is drawn")
            }
            sleep(2)
            if name == "trail.html" { XCTAssertLessThanOrEqual(groundSteps(), 1, "no line or band crosses the web page") }
            shot(name.replacingOccurrences(of: ".", with: "-"))
        }
        open("locked.md")
        bar(says: "Read only")
        app.buttons["File actions"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Share or open in…"].waitForExistence(timeout: 5))
        shot("menu")
    }

    func testAFileThatGoesAwayStaysOnThePage() {
        open("lake-loop.pdf")
        bar(says: "Not in your vault")
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("lake-loop.pdf"))
        let title = element("outside-bar-title")
        waitFor("the page says the file is gone") { title.label.contains("File moved or deleted") }
        XCTAssertTrue(element("outside-add").isHittable, "its copy can still be kept")
        shot("gone")
    }

    /// A file of the vault, opened from Files, is its own page.
    func testAFileOfTheVaultOpensAsItself() {
        app.launchArguments = ["-KoreVaultPath", vault, "-appearance.theme", env["KORE_SCHEME"] ?? "light",
                               "-KoreStartURL", URL(fileURLWithPath: vault + "/Knowledge/Writing well.md").absoluteString]
        app.launch()
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(element("outside-add").exists)
    }
}
