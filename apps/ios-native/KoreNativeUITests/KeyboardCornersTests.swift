import XCTest

/// The page goes on behind the keyboard: beside its round corners, at the top
/// and at the foot of the screen, there is the page's own colour and never
/// the system's black or white. One flow for each kind of page a keyboard
/// opens on. Run on ci/make-vault.py's vault.
final class KeyboardCornersTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private var keyboard: XCUIElement { app.keyboards.firstMatch }

    override func setUp() { continueAfterFailure = false }

    // MARK: Covers

    func testChat() {
        launch(at: "chat")
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue IN %@", ["Ask your notes anything…", "Reply…"])).firstMatch
        tap(field)
        checkCorners("chat")
    }

    func testChatNotePicker() {
        launch(at: "chat")
        tap(app.buttons["chat-scope"].firstMatch)
        tap(app.searchFields.firstMatch)
        checkCorners("chat-notes")
    }

    func testSearch() {
        launch(at: "search?q=garden")
        tap(app.textFields["Search anything…"].firstMatch)
        checkCorners("search")
    }

    // MARK: Pages

    func testNote() {
        launch(at: "open?path=Knowledge/Writing%20well.md")
        tap(app.textViews.firstMatch)
        checkCorners("note")
    }

    func testDaily() {
        launch()
        tap(app.textViews.firstMatch)
        checkCorners("daily")
    }

    func testAllNotes() {
        launch()
        app.buttons["Notes"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch)
        tap(app.textFields["Search anything…"].firstMatch)
        checkCorners("all-notes")
    }

    func testTasks() {
        launch(at: "tasks")
        tap(app.textFields["Search tasks…"].firstMatch)
        checkCorners("tasks")
    }

    // MARK: Sheets

    func testCapture() {
        launch()
        tap(app.buttons["New"].firstMatch)
        XCTAssertTrue(element("capture-field").waitForExistence(timeout: 8), "the capture field")
        checkCorners("capture")
    }

    func testProperty() throws {
        try write("---\nkore: tag\nproperties:\n  - name: Site\n    key: site\n    type: text\n---\n# Company\n", to: "tags/company.md")
        try write("---\ntags: [company]\nsite: example.com\n---\n# Corner shop\n\nA typed note.\n", to: "Projects/Corner shop.md")
        launch(at: "open?path=Projects/Corner%20shop.md")
        tap(app.buttons["properties-summary"].firstMatch)
        tap(app.buttons["Site, example.com"].firstMatch)
        checkCorners("property")
    }

    func testAskAI() {
        launch(at: "open?path=Knowledge/Writing%20well.md")
        let text = app.textViews.firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 15), "the note")
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).doubleTap()
        let ask = app.menuItems["Ask AI"]
        if !ask.waitForExistence(timeout: 8) {
            for _ in 0..<3 where !ask.exists { app.buttons["Show more items"].firstMatch.tap() }
        }
        tap(ask)
        tap(element("ask-ai-query"))
        checkCorners("ask-ai")
    }

    func testTypeEditor() {
        launch()
        app.buttons["Notes"].firstMatch.tap()
        tap(app.buttons.matching(NSPredicate(format: "label == 'Person' OR label BEGINSWITH 'Person, '")).firstMatch)
        tap(app.buttons["Person settings"].firstMatch)
        tap(app.buttons["Edit Person type"].firstMatch)
        tap(element("type-icon"))
        tap(app.textFields["Search icons"].firstMatch)
        checkCorners("type-icons")
        app.closeSheet()
        tap(element("type-add-property"))
        checkCorners("type-property")
    }

    func testSettings() {
        launch(at: "settings")
        tap(app.buttons["settings-search"].firstMatch)
        tap(app.searchFields.firstMatch)
        checkCorners("settings-search")
    }

    /// The key's field is a secure one, whose keyboard the picture leaves out:
    /// there the check reads the sheet's colour where the keyboard stands.
    func testAISettings() {
        launch(at: "settings")
        tap(app.buttons["AI in Kore"].firstMatch)
        for (row, field) in [("ai-add-provider", "ai-api-key"), ("ai-add-prompt", "ai-prompt-label"), ("ai-system-prompt", "ai-system-prompt-field")] {
            app.reveal(app.buttons[row].firstMatch)
            tap(app.buttons[row].firstMatch)
            tap(element(field))
            checkCorners(field)
            app.closeSheet()
        }
    }

    // MARK: Steps

    private func launch(at link: String? = nil) {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-appearance.theme", scheme]
        if let link { app.launchArguments += ["-KoreStartURL", "korenative://\(link)"] }
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 25))
        if link == nil { XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25), "the tab bar") }
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func tap(_ target: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(target.waitForExistence(timeout: 15), "\(target)", line: line)
        target.tap()
        Thread.sleep(forTimeInterval: 0.8)
    }

    private func write(_ text: String, to path: String) throws {
        let file = URL(fileURLWithPath: vault).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    // MARK: Colours

    /// Reads the screen's two edges and compares them with the page further up.
    /// The page is alone at the foot of the screen. At the top corner the
    /// keyboard's own side follows it, darker in light and lighter in dark, so
    /// there only what goes past the page towards white (black in dark) is the
    /// system showing through; the bright rim of the keyboard takes a few points.
    private func checkCorners(_ screen: String, line: UInt = #line) {
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "\(screen): the keyboard", line: line)
        Thread.sleep(forTimeInterval: 1)
        let image = XCUIScreen.main.screenshot().image, top = Int(keyboard.frame.minY)
        if let folder = env["KORE_SHOTS"] {
            try? image.pngData()?.write(to: URL(fileURLWithPath: "\(folder)/corners-\(screen)-\(scheme).png"))
        }
        let tolerance = 4, rim = 8
        for (side, x) in [("left", 0.7), ("right", app.frame.width - 0.7)] {
            let edge = column(of: image, x: x), page = edge[120..<top - 70]
            let darkest = (0..<3).map { channel in page.map { $0[channel] }.min()! - tolerance }
            let lightest = (0..<3).map { channel in page.map { $0[channel] }.max()! + tolerance }
            let tooDark = { (dot: [Int]) in zip(dot, darkest).contains { $0 < $1 } }
            let tooLight = { (dot: [Int]) in zip(dot, lightest).contains { $0 > $1 } }

            // The suggestions bar sits above what the keyboard's frame says.
            let corner = edge[top - 70...top + 10].filter(scheme == "dark" ? tooDark : tooLight)
            XCTAssertLessThanOrEqual(corner.count, rim, "\(screen), \(side) top corner: \(corner.first ?? []) beside a page of \(darkest) to \(lightest)", line: line)
            let foot = edge.suffix(8).dropLast().first { tooDark($0) || tooLight($0) }
            XCTAssertNil(foot, "\(screen), \(side) foot, beside a page of \(darkest) to \(lightest)", line: line)
        }
    }

    /// The red, green and blue of each point of the screen's height at `x`.
    private func column(of image: UIImage, x: CGFloat) -> [[Int]] {
        guard let whole = image.cgImage else { return [] }
        let scale = CGFloat(whole.width) / app.frame.width
        let strip = whole.cropping(to: CGRect(x: (x * scale).rounded(.down), y: 0, width: 1, height: CGFloat(whole.height)))
        var bytes = [UInt8](repeating: 0, count: whole.height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let strip, let context = CGContext(
                data: buffer.baseAddress, width: 1, height: whole.height, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: whole.height))
        }
        return (0..<Int(app.frame.height)).map { point in
            let start = Int(CGFloat(point) * scale) * 4
            return bytes[start..<start + 3].map(Int.init)
        }
    }
}
