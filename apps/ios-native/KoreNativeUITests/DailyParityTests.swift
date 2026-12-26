import Vision
import XCTest

/// Daily as Tauri draws it (bench/feedback/2026-12-11): the shared X post
/// as a card with its avatar and image, no raw Markdown in a card, and "On
/// this day" whose header stays put while it folds. Run on
/// bench/make-daily-vault.py's vault (KORE_VAULT, KORE_SHOTS).
final class DailyParityTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2)
    }

    /// The words on screen, as Vision reads them.
    private func screenText() -> String {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// How many pixels on screen are near `rgb` (the test pictures' own colours).
    private func pixels(near rgb: (Int, Int, Int)) -> Int {
        guard let image = XCUIScreen.main.screenshot().image.cgImage,
              let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let bpp = image.bitsPerPixel / 8, row = image.bytesPerRow
        let bgr = image.bitmapInfo.contains(.byteOrder32Little)
        var count = 0
        for y in stride(from: 0, to: image.height, by: 3) {
            for x in stride(from: 0, to: image.width, by: 3) {
                let o = y * row + x * bpp
                let (r, g, b) = bgr ? (Int(bytes[o + 2]), Int(bytes[o + 1]), Int(bytes[o])) : (Int(bytes[o]), Int(bytes[o + 1]), Int(bytes[o + 2]))
                if abs(r - rgb.0) < 10, abs(g - rgb.1) < 10, abs(b - rgb.2) < 10 { count += 1 }
            }
        }
        return count
    }

    /// The phone's state on 11 Dec: the post's pictures still in iCloud. No
    /// raw Markdown shows while they come, and they draw the moment they land.
    func testPicturesStillInICloudDrawWhenTheyLand() {
        let vault = env["KORE_VAULT"] ?? "/nonexistent"
        app.terminate()
        // Each picture as iCloud leaves an evicted file: a hidden placeholder.
        let fm = FileManager.default, dir = vault + "/assets"
        let names = (try? fm.contentsOfDirectory(atPath: dir))?.filter { !$0.hasPrefix(".") } ?? []
        XCTAssertFalse(names.isEmpty, "the vault has pictures")
        for name in names { try? fm.moveItem(atPath: "\(dir)/\(name)", toPath: "\(dir)/.\(name).icloud") }
        var landed = false
        defer { if !landed { for name in names { try? fm.moveItem(atPath: "\(dir)/.\(name).icloud", toPath: "\(dir)/\(name)") } } }
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2)
        shot("daily-coming")
        let text = screenText()
        XCTAssertFalse(text.contains("![") || text.contains("assets/"), "no raw Markdown while the pictures come: \(text)")
        XCTAssertLessThan(pixels(near: (22, 27, 45)), 100, "the post's picture is not there yet (dark text aside)")

        // iCloud delivers them.
        for name in names { try? fm.moveItem(atPath: "\(dir)/.\(name).icloud", toPath: "\(dir)/\(name)") }
        landed = true
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, pixels(near: (22, 27, 45)) < 200 { Thread.sleep(forTimeInterval: 0.5) }
        shot("daily-landed")
        XCTAssertGreaterThan(pixels(near: (22, 27, 45)), 200, "the post's picture drew once it landed")
        XCTAssertGreaterThan(pixels(near: (214, 160, 120)), 50, "and the author's face")
    }

    /// Empty rows (all one colour across the text column) right above `y`, in points.
    private func emptyRun(above y: CGFloat) -> CGFloat {
        let shot = XCUIScreen.main.screenshot().image
        guard let image = shot.cgImage, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let scale = CGFloat(image.width) / shot.size.width
        let bpp = image.bitsPerPixel / 8, row = image.bytesPerRow
        func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let o = y * row + x * bpp
            return (Int(bytes[o]), Int(bytes[o + 1]), Int(bytes[o + 2]))
        }
        let background = pixel(Int(4 * scale), Int(y * scale) - 2)
        var run = 0
        var py = Int(y * scale) - 2
        while py > Int(200 * scale) {
            let plain = stride(from: Int(16 * scale), to: image.width - Int(16 * scale), by: 4).allSatisfy { x in
                let p = pixel(x, py)
                return abs(p.0 - background.0) < 6 && abs(p.1 - background.1) < 6 && abs(p.2 - background.2) < 6
            }
            if !plain { break }
            run += 1
            py -= 1
        }
        return CGFloat(run) / scale
    }

    /// "On this day" starts closed and folds like Tauri's: opened at the
    /// page's end the page comes up until its rows clear the tab bar, and from
    /// there the header stays where it is (also mid-animation) and the rows
    /// never cross it. It sits a normal gap under the note, not in the middle
    /// of empty room.
    func testOnThisDayFoldsUnderAStillHeader() {
        let header = app.buttons.matching(NSPredicate(format: "label == 'On this day'")).firstMatch
        for _ in 0..<4 where !(header.exists && header.isHittable) { app.swipeUp(); Thread.sleep(forTimeInterval: 0.8) }
        if !header.isHittable {
            shot("onthisday-missing")
            try? app.debugDescription.write(toFile: (env["KORE_SHOTS"] ?? "/tmp") + "/dump.txt", atomically: true, encoding: .utf8)
        }
        XCTAssertTrue(header.isHittable, "On this day is on screen")
        Thread.sleep(forTimeInterval: 1)
        let closed = header.frame.minY
        let gap = emptyRun(above: closed)
        shot("onthisday-closed-at-launch")
        XCTAssertLessThan(gap, 80, "On this day sits a normal gap under the note, not \(gap) pt below it")

        let row = app.buttons["Atlas pricing call"].firstMatch
        XCTAssertFalse(row.exists && row.isHittable, "On this day starts closed")
        header.tap()
        Thread.sleep(forTimeInterval: 0.8)
        let y = header.frame.minY
        XCTAssertLessThanOrEqual(y, closed + 1, "opened, the page only comes up")
        XCTAssertTrue(row.isHittable, "its rows are shown")
        XCTAssertLessThanOrEqual(row.frame.maxY, app.buttons["New"].firstMatch.frame.minY - 40, "clear of the tab bar and its fade")
        shot("onthisday-open")
        header.tap()
        // Sample the fold as it runs.
        for _ in 0..<6 {
            XCTAssertEqual(header.frame.minY, y, accuracy: 1, "the header holds still while the section folds")
            if row.exists, row.frame.height > 0 { XCTAssertGreaterThanOrEqual(row.frame.minY, header.frame.maxY - 1, "rows never cross the header") }
            Thread.sleep(forTimeInterval: 0.05)
        }
        Thread.sleep(forTimeInterval: 0.6)
        shot("onthisday-closed")
        XCTAssertEqual(header.frame.minY, y, accuracy: 1, "folded, the header is where it was")
        XCTAssertFalse(row.isHittable, "its rows are folded away")
        header.tap()
        for _ in 0..<6 {
            XCTAssertEqual(header.frame.minY, y, accuracy: 1, "the header holds still while the section opens")
            Thread.sleep(forTimeInterval: 0.05)
        }
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(header.frame.minY, y, accuracy: 1, "open again, the header is still where it was")
        XCTAssertTrue(row.isHittable, "its rows are back")
    }

    func testLook() {
        shot("daily-top")
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        shot("daily-mid")
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        shot("daily-bottom")
    }
}
