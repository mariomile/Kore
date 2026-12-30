import XCTest

/// Drives the AI slice on a simulator: Settings, AI (a provider with the App
/// Review demo key, a saved prompt, the system prompt, audio memo options),
/// Ask AI on a selection in a note, and an audio memo recorded, transcribed
/// and linked from the daily note. The demo key answers locally, so no
/// request leaves the simulator and no real key is involved.
///
///     TEST_RUNNER_KORE_VAULT=<synthetic vault> TEST_RUNNER_KORE_SHOTS=<dir> TEST_RUNNER_KORE_SCHEME=light \
///       xcodebuild test -only-testing:KoreNativeUITests/AIFlowTests …
///
/// The tests share one install and run in order (the provider added in the
/// first is used by the next two, removed in the last). Never point
/// KORE_VAULT at a real vault.
/// Build signed ad hoc (`CODE_SIGN_IDENTITY=-`), not with CODE_SIGNING_ALLOWED=NO:
/// an unsigned build has no entitlements, so KoreWidgets' controls crash
/// ("Can't create CHSIntentReference") and keychain keys do not survive a relaunch.
final class AIFlowTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vaultPath: String { env["KORE_VAULT"] ?? "/nonexistent" }

    override func setUp() { continueAfterFailure = false }

    override func tearDown() {
        if (testRun?.failureCount ?? 0) > 0 { shot("failed-\(name.filter(\.isLetter).suffix(20))") }
    }

    private func launch() {
        app.launchArguments = ["-KoreVaultPath", vaultPath, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25))
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 0.6)
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v20-ai-\(tag)-\(scheme).png"))
    }

    private func openAIPage() {
        app.buttons["Settings"].firstMatch.tap()
        let ai = app.buttons["AI in Kore"].firstMatch
        XCTAssertTrue(ai.waitForExistence(timeout: 25))
        ai.tap()
        XCTAssertTrue(app.navigationBars["AI in Kore"].waitForExistence(timeout: 25))
    }

    private func read(_ path: String) -> String? { try? String(contentsOfFile: "\(vaultPath)/\(path)", encoding: .utf8) }

    // MARK: 1. The AI page

    func test1_AIPage() {
        launch()
        openAIPage()
        shot("page-empty")

        // Add a provider with the demo key.
        reveal(app.buttons["ai-add-provider"]).tap()
        let key = app.secureTextFields["ai-api-key"]
        XCTAssertTrue(key.waitForExistence(timeout: 25))
        key.tap()
        key.typeText("sk-demo")
        let consent = app.switches["ai-consent"]
        XCTAssertTrue(consent.waitForExistence(timeout: 25))
        let submit = app.buttons["ai-submit-provider"]
        XCTAssertFalse(submit.isEnabled, "the consent gates the button")
        app.swipeUp()
        consent.flipSwitch()
        XCTAssertTrue(submit.isEnabled)
        shot("add-provider")
        submit.tap()
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard"), deadline = Date().addingTimeInterval(12)
        var asks = false
        while !asks, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            asks = app.buttons["Not Now"].exists || phone.buttons["Not Now"].exists
        }
        shot("after-provider")
        XCTAssertFalse(asks, "iOS asks to save the API key as a password")
        XCTAssertTrue(reveal(app.buttons["ai-provider-openai"]).exists, "the provider row appears")
        shot("page-provider")

        // The provider's own sheet: remove.
        openProviderActions()
        XCTAssertTrue(app.buttons["ai-remove-provider"].waitForExistence(timeout: 25))
        shot("provider-actions")
        app.buttons["Close"].firstMatch.tap()

        // A saved prompt.
        reveal(app.buttons["ai-add-prompt"]).tap()
        let label = app.textFields["ai-prompt-label"]
        XCTAssertTrue(label.waitForExistence(timeout: 25))
        label.tap()
        label.typeText("Translate to French")
        let body = app.textViews["ai-prompt-body"].firstMatch.exists ? app.textViews["ai-prompt-body"].firstMatch : app.textFields["ai-prompt-body"]
        body.tap()
        body.typeText("Translate to French.\n\n{{selectedText}}")
        shot("add-prompt")
        app.buttons["ai-prompt-save"].tap()
        XCTAssertTrue(app.buttons["Translate to French"].waitForExistence(timeout: 25))

        // The system prompt.
        reveal(app.buttons["ai-system-prompt"]).tap()
        let field = app.textFields["ai-system-prompt-field"].exists ? app.textFields["ai-system-prompt-field"] : app.textViews["ai-system-prompt-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 25))
        field.tap()
        field.typeText("Be concise.")
        shot("system-prompt")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Save closes the sheet")
        reveal(app.buttons["ai-system-prompt"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'ai-system-prompt' AND label CONTAINS 'Custom'")).firstMatch.waitForExistence(timeout: 25), "the Instructions row reads Custom")

        // Audio memos options.
        app.swipeUp()
        XCTAssertTrue(app.switches["ai-auto-format"].waitForExistence(timeout: 25))
        shot("page-audio")
    }

    // MARK: 2. Ask AI

    func test2_AskAI() {
        launch()
        app.open(URL(string: "korenative://open?path=Knowledge/Writing%20well.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let ask = app.askAIInMenu()
        shot("selection-menu")
        ask.tap()
        let fix = app.buttons["ask-ai-prompt-built-in:fix-grammar"]
        XCTAssertTrue(fix.waitForExistence(timeout: 25))
        shot("ask-ai-menu")
        fix.tap()
        let result = app.staticTexts["ask-ai-result"]
        let answered = result.waitForExistence(timeout: 25)
        if !answered { shot("ask-ai-no-answer") }
        XCTAssertTrue(answered)
        Thread.sleep(forTimeInterval: 1)
        shot("ask-ai-preview")
        XCTAssertTrue(result.label.contains("App Review demo mode"))
        app.buttons["ask-ai-accept"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        shot("ask-ai-applied")
        XCTAssertTrue((read("Knowledge/Writing well.md") ?? "").contains("App Review demo mode"), "the answer replaced the selection and was saved")
    }

    // MARK: 3. Audio memo, with a provider

    func test3_AudioMemoWithProvider() {
        launch()
        recordMemo(tag: "provider")
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        let daily = "daily/\(day.string(from: Date())).md"
        let deadline = Date().addingTimeInterval(20)
        var text = ""
        while Date() < deadline {
            text = read(daily) ?? ""
            if text.contains("[[audio-memo-") { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(text.contains("## [[Audio memos]]"), "the daily note links the memo under Audio memos")
        let memos = (try? FileManager.default.contentsOfDirectory(atPath: "\(vaultPath)/assets")) ?? []
        XCTAssertTrue(memos.contains { $0.hasSuffix(".m4a") }, "the recording is in the vault")
        // It is filed where the vault keeps its new notes.
        func filed() -> String? {
            FileManager.default.enumerator(atPath: vaultPath)?.compactMap { $0 as? String }
                .first { ($0 as NSString).lastPathComponent.hasPrefix("audio-memo-") && $0.hasSuffix(".md") }
        }
        var transcript = filed()
        while transcript == nil, Date() < deadline { Thread.sleep(forTimeInterval: 0.5); transcript = filed() }
        XCTAssertNotNil(transcript, "a transcript note carries the memo's name")
        if let transcript {
            let note = read(transcript) ?? ""
            XCTAssertTrue(note.contains("aliases: [audio-memo-"))
            XCTAssertTrue(note.contains("demo transcription"))
        }
        shot("memo-done")
    }

    // MARK: 4. Audio memo without one: on the iPhone

    private func recordings() -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: "\(vaultPath)/assets")) ?? []).filter { $0.hasSuffix(".m4a") })
    }

    /// A simulator has no speech model, so its words are not checked here: the
    /// recording must be kept all the same.
    func test4_AudioMemoOnDevice() {
        launch()
        openAIPage()
        openProviderActions()
        let remove = app.buttons["ai-remove-provider"]
        XCTAssertTrue(remove.waitForExistence(timeout: 25))
        remove.tap()
        reveal(app.buttons["ai-add-provider"])
        XCTAssertFalse(app.buttons["ai-provider-openai"].waitForExistence(timeout: 25), "the provider is gone")
        shot("page-after-remove")
        // Settings is a pushed page: back until the Daily gear shows.
        for _ in 0..<4 where !app.buttons["Settings"].firstMatch.isHittable { app.navigationBars.buttons.firstMatch.tap(); Thread.sleep(forTimeInterval: 0.8) }
        let before = recordings()
        recordMemo(tag: "on-device")
        let deadline = Date().addingTimeInterval(10)
        while recordings().subtracting(before).isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
        let memo = recordings().subtracting(before).first
        XCTAssertNotNil(memo, "the recording is in the vault")
        XCTAssertGreaterThan((try? FileManager.default.attributesOfItem(atPath: "\(vaultPath)/assets/\(memo ?? "")")[.size] as? Int) ?? 0, 1000, "and holds sound")
        shot("memo-on-device-status")
    }

    /// Scrolls the page until the element is on screen: rows of a list exist only near it.
    @discardableResult
    private func reveal(_ element: XCUIElement) -> XCUIElement {
        for _ in 0..<5 where !(element.exists && element.isHittable) { app.swipeDown(); Thread.sleep(forTimeInterval: 0.4) }
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(); Thread.sleep(forTimeInterval: 0.4) }
        return element
    }

    private func openProviderActions() {
        reveal(app.buttons["ai-provider-openai"]).tap()
        Thread.sleep(forTimeInterval: 1)
    }

    /// Opens the capture sheet, records for a moment and stops.
    private func recordMemo(tag: String) {
        app.buttons["New"].firstMatch.tap()
        let record = app.buttons["Record"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 25))
        record.tap()
        XCTAssertTrue(app.otherElements["audio-memo-waveform"].waitForExistence(timeout: 25) || app.otherElements["audio-memo-clock"].exists || app.staticTexts["audio-memo-clock"].waitForExistence(timeout: 25))
        Thread.sleep(forTimeInterval: 2.5)
        shot("recording-\(tag)")
        app.buttons["audio-memo-stop"].tap()
        Thread.sleep(forTimeInterval: 1.2)
        shot("transcribing-\(tag)")
    }
}
