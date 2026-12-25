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
/// Build signed ad hoc (`CODE_SIGN_IDENTITY=-`), not with CODE_SIGNING_ALLOWED=NO:
/// an unsigned build has no entitlements, so KoreWidgets' controls crash
/// ("Can't create CHSIntentReference") and keychain keys do not survive a relaunch.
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

    /// Taps "Don't Allow" on any permission prompt Springboard shows over the app.
    private func dismissSystemAlerts() {
        let deny = springboard.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        while deny.waitForExistence(timeout: 1) { deny.tap(); Thread.sleep(forTimeInterval: 0.5) }
    }

    private func memos() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "\(vaultPath)/assets")) ?? []).filter { $0.hasSuffix(".m4a") }
    }


    // MARK: Quick actions

    /// The icon's long-press menu, then its Record item.
    func test1_QuickActions() {
        launch()
        XCUIDevice.shared.press(.home)
        // The Today widget carries the same name: the app icon is the last match.
        XCTAssertTrue(springboard.icons["Kore"].firstMatch.waitForExistence(timeout: 10))
        let icon = springboard.icons.matching(identifier: "Kore").allElementsBoundByIndex.last!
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
        // The Live Activity: held, the island opens on it, with its Stop.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        shot("island")
        springboard.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: springboard.frame.midX, dy: 34)).press(forDuration: 1)
        XCTAssertTrue(springboard.buttons["Stop recording"].firstMatch.waitForExistence(timeout: 5), "the Live Activity")
        shot("island-open")
        app.activate()
        dismissSystemAlerts()
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "the recording view after coming back")
        stop.tap()
        // Filing is immediate, but a system prompt (speech recognition) may land on top.
        let deadline = Date().addingTimeInterval(6)
        while memos().count == before, Date() < deadline { Thread.sleep(forTimeInterval: 0.3) }
        dismissSystemAlerts()
        XCTAssertEqual(memos().count, before + 1, "the memo is filed with the other attachments")
    }

    // MARK: Share sheet

    /// Shares a photo from Photos (add one first: `xcrun simctl addmedia <udid> <image>`).
    func test3_SharePhoto() {
        launch()
        let before = pictures()
        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch()
        XCTAssertTrue(photos.buttons["Select"].firstMatch.waitForExistence(timeout: 15), "the Photos library")
        // The first thumbnail of the grid; `images.firstMatch` can be a decoration.
        photos.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 66, dy: 200)).tap()
        let share = photos.buttons["Share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 8))
        share.tap()
        shot("share-photos-sheet")
        let kore = photos.cells["Kore"].firstMatch
        if !kore.waitForExistence(timeout: 5) {
            photos.swipeLeft()
            shot("share-photos-more")
        }
        XCTAssertTrue(kore.waitForExistence(timeout: 5) || photos.buttons["Kore"].exists, "Kore in the share sheet")
        (kore.exists ? kore : photos.buttons["Kore"].firstMatch).tap()
        // The sheet is Tauri's own (ShareView), told apart by its labels.
        let save = photos.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save to'")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10), "the Kore share sheet")
        shot("share-card")
        photos.buttons.matching(NSPredicate(format: "label BEGINSWITH 'A note'")).firstMatch.tap()
        XCTAssertTrue(photos.navigationBars["A note"].waitForExistence(timeout: 5), "the note page")
        shot("share-pick-note")
        // Named: Photos keeps a bar of its own behind the sheet.
        photos.navigationBars["A note"].buttons.firstMatch.tap()
        photos.buttons.matching(NSPredicate(format: "label BEGINSWITH 'A folder'")).firstMatch.tap()
        XCTAssertTrue(photos.buttons["Done"].waitForExistence(timeout: 5), "the folder page")
        shot("share-folder")
        photos.buttons["Done"].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        // A share the sheet could not write itself lands as Kore comes back.
        XCTAssertTrue(save.waitForNonExistence(timeout: 10), "the sheet closes")
        app.activate()
        let deadline = Date().addingTimeInterval(20)
        while pictures().subtracting(before).isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
        let photo = pictures().subtracting(before).first
        XCTAssertNotNil(photo, "the photo is in the vault")
        XCTAssertGreaterThan((try? FileManager.default.attributesOfItem(atPath: "\(vaultPath)/\(photo ?? "")")[.size] as? Int) ?? 0, 0, "and is not empty")
        shot("share-landed")
    }

    /// The vault's pictures, by path.
    private func pictures() -> Set<String> {
        Set((FileManager.default.enumerator(atPath: vaultPath)?.compactMap { $0 as? String } ?? [])
            .filter { ["jpg", "jpeg", "png", "heic"].contains(($0 as NSString).pathExtension.lowercased()) })
    }
}
