import XCTest

/// System surfaces on a simulator: the quick actions on the icon, recording
/// started from a link (what the widget and Siri open) with the Live Activity
/// and its Stop, and the share sheet from Photos (bench/screenshots/v21-system-*).
///
///     TEST_RUNNER_KORE_VAULT=<synthetic vault> TEST_RUNNER_KORE_SHOTS=<dir> TEST_RUNNER_KORE_SCHEME=light \
///       xcodebuild test -only-testing:KoreNativeUITests/SystemTests …
///
/// Grant the microphone first: `xcrun simctl privacy <udid> grant microphone app.kore.native.proto`.
/// Never point KORE_VAULT at a real vault.
final class SystemTests: XCTestCase {
    let app = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vaultPath: String { env["KORE_VAULT"] ?? "/nonexistent" }

    override func setUp() { continueAfterFailure = false }

    private func launch() {
        app.launchArguments = ["-KoreVaultPath", vaultPath, "-list.openOnFolders", "NO", "-editor.textSize", "17"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25))
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 0.8)
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v21-system-\(tag)-\(scheme).png"))
    }

    private func memos() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "\(vaultPath)/audio-memos")) ?? []).filter { $0.hasSuffix(".m4a") }
    }

    // MARK: Quick actions

    /// The icon's long-press menu, then its Record item.
    func test1_QuickActions() {
        launch()
        XCUIDevice.shared.press(.home)
        // The Today widget carries the same name: the app icon is the last match.
        XCTAssertTrue(springboard.icons["Kore Native"].firstMatch.waitForExistence(timeout: 10))
        let icon = springboard.icons.matching(identifier: "Kore Native").allElementsBoundByIndex.last!
        icon.press(forDuration: 1.5)
        let record = springboard.buttons["Record audio memo"].firstMatch
        print("SPRINGBOARD", springboard.debugDescription)
        XCTAssertTrue(record.waitForExistence(timeout: 8), "the Record audio memo quick action")
        XCTAssertTrue(springboard.buttons["New note"].firstMatch.exists, "the New note quick action")
        shot("quick-actions")
        record.tap()
        XCTAssertTrue(app.buttons["audio-memo-stop"].waitForExistence(timeout: 10), "the recording view")
        shot("quick-record")
        app.buttons["audio-memo-stop"].tap()
    }

    // MARK: Recording and its Live Activity

    /// `korenative://record` is what the widget opens; Siri sets the same flag.
    func test2_RecordLinkAndLiveActivity() {
        let before = memos().count
        launch()
        app.open(URL(string: "korenative://record")!)
        let stop = app.buttons["audio-memo-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "the recording view")
        Thread.sleep(forTimeInterval: 2.5)
        shot("recording")
        // The Live Activity on the Lock Screen and in the island.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        shot("island")
        app.activate()
        stop.tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(memos().count, before + 1, "the memo is filed under audio-memos")
    }

    // MARK: Share sheet

    /// Shares a photo from Photos (add one first: `xcrun simctl addmedia <udid> <image>`).
    func test3_SharePhoto() {
        launch()
        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch()
        let first = photos.images.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        first.tap()
        let share = photos.buttons["Share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 8))
        share.tap()
        shot("share-photos-sheet")
        let kore = photos.cells["Kore Native"].firstMatch
        if !kore.waitForExistence(timeout: 5) {
            photos.swipeLeft()
            shot("share-photos-more")
        }
        XCTAssertTrue(kore.waitForExistence(timeout: 5) || photos.buttons["Kore Native"].exists, "Kore Native in the share sheet")
        (kore.exists ? kore : photos.buttons["Kore Native"].firstMatch).tap()
        XCTAssertTrue(photos.buttons["share-save"].waitForExistence(timeout: 10), "the Kore share card")
        shot("share-card")
        photos.buttons["share-where-note"].tap()
        shot("share-pick-note")
        photos.buttons["share-where-new"].tap()
        shot("share-new-note")
        photos.buttons["share-save"].tap()
        Thread.sleep(forTimeInterval: 2)
    }
}
