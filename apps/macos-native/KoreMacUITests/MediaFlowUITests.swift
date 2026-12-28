import CoreAudio
import XCTest

/// Video, audio and PDF files and YouTube videos inside the note
/// (Tauri's vault-media-plugin.ts, youtube-preview.ts). CI seeds "Media
/// flow", "PDF flow" and "Video flow" (macos-native-proto.yml).
final class MediaFlowUITests: KoreFlowTestCase {
    private let videoID = "aircAruvnKk"

    /// The note's window: a docked player is a window of its own.
    private func noteShot(_ app: XCUIApplication, _ name: String) {
        let window = app.windows.containing(.textView, identifier: nil).firstMatch
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func open(_ note: String, _ extra: [String] = []) -> XCUIApplication {
        let app = launch(extra)
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, note)
        return app
    }

    private func body(_ app: XCUIApplication) -> String { app.textViews.firstMatch.value as? String ?? "" }

    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement { app.buttons[label].firstMatch }

    /// Moves the page until `done`, whichever way this macOS reads the wheel.
    private func scroll(_ app: XCUIApplication, _ delta: CGFloat, until done: () -> Bool) {
        let page = app.textViews.firstMatch
        for sign in [CGFloat(1), -1] {
            for _ in 0..<8 where !done() {
                page.scroll(byDeltaX: 0, deltaY: sign * delta)
                usleep(300_000)
            }
        }
    }

    /// The output the Mac plays through, and how many channels it has each way.
    private func soundDevice() -> String {
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var asked = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &asked, 0, nil, &size, &device) == noErr else { return "none" }
        func streams(_ scope: AudioObjectPropertyScope) -> Int {
            var asked = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: scope, mElement: kAudioObjectPropertyElementMain), size = UInt32(0)
            AudioObjectGetPropertyDataSize(device, &asked, 0, nil, &size)
            return Int(size) / MemoryLayout<AudioStreamID>.size
        }
        return "\(device), \(streams(kAudioObjectPropertyScopeOutput)) streams out, \(streams(kAudioObjectPropertyScopeInput)) in"
    }

    func testFilesPlayInTheNote() {
        let app = open("Media flow")
        let audio = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'embed.audio' AND label == 'Studio call'")).firstMatch
        let video = element(app, "embed.video")
        XCTAssertTrue(audio.waitForExistence(timeout: 20), "the audio file is a player")
        XCTAssertTrue(video.waitForExistence(timeout: 20), "the video file is a player")
        let shaped = expectation(for: NSPredicate { _, _ in abs(video.frame.height - video.frame.width * 9 / 16) < 3 }, evaluatedWith: video)
        wait(for: [shaped], timeout: 20)
        let task = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'embed.audio' AND label == 'Call to transcribe'")).firstMatch
        XCTAssertTrue(task.exists, "a task's file plays too, under its given name")
        XCTAssertGreaterThan(task.frame.minX, audio.frame.minX, "beside the task's box")
        XCTAssertFalse(audio.frame.intersects(video.frame), "each has its own room")
        XCTAssertEqual(audio.staticTexts["audio.time"].value as? String, "1:05", "the file's length, before it plays")
        sleep(1)
        noteShot(app, "media-files")

        audio.buttons["Play"].click()
        XCTAssertTrue(audio.buttons["Pause"].waitForExistence(timeout: 15), "the file plays")
        // A Mac whose speaker is also a microphone (a virtual sound device)
        // asks for the microphone before it plays anything.
        print("[e2e] sound device: \(soundDevice())")
        sleep(2)
        answerSystemQuestion(app)
        let moved = expectation(for: NSPredicate { _, _ in !["1:05", "0:00", "0:01"].contains(audio.staticTexts["audio.time"].value as? String ?? "1:05") }, evaluatedWith: audio)
        wait(for: [moved], timeout: 20)
        audio.buttons["Mute"].click()
        XCTAssertTrue(audio.buttons["Unmute"].waitForExistence(timeout: 5), "and goes quiet")
        noteShot(app, "media-audio-playing")
        audio.buttons["Pause"].click()
        XCTAssertTrue(audio.buttons["Play"].waitForExistence(timeout: 10), "and pauses")
        XCTAssertTrue(body(app).contains("![Studio call](attachments/flow-memo.m4a)"), "the line is the note's own text")
    }

    func testAVideoPlaysDocksAndSavesAMoment() {
        let app = open("Video flow")
        let chip = button(app, "Play from 1:30")
        XCTAssertTrue(chip.waitForExistence(timeout: 20), "a saved moment is a chip under the video")
        XCTAssertTrue(button(app, "Play Flow video").exists, "the poster plays")
        sleep(2)
        noteShot(app, "video-poster")

        chip.click()
        let clock = app.staticTexts["video.clock"].firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: 15), "the video plays in the note")
        XCTAssertTrue((clock.value as? String ?? "").hasPrefix("1:3"), "from the moment: \(clock.value ?? "")")
        sleep(3)
        noteShot(app, "video-playing")

        let close = button(app, "Close player")
        XCTAssertFalse(close.exists, "the bar in the note has no close")
        scroll(app, -600) { close.exists }
        XCTAssertTrue(close.exists, "out of view, it plays on in the corner")
        sleep(1)
        noteShot(app, "video-docked")

        let moments = { self.body(app).components(separatedBy: "](https://youtu.be/\(self.videoID)?t=").count - 1 }
        XCTAssertEqual(moments(), 2)
        let save = app.buttons.matching(NSPredicate(format: "label == 'Save this moment to the note'")).allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertEqual(close.frame.midY, save?.frame.midY ?? 0, accuracy: 2, "Close sits in the bar, never over YouTube's own controls")
        save?.click()
        let saved = expectation(for: NSPredicate { _, _ in moments() == 3 }, evaluatedWith: app)
        wait(for: [saved], timeout: 10)
        app.typeText("Typed after")
        let words = expectation(for: NSPredicate { _, _ in
            self.body(app).range(of: #"\n- \[\d:\d\d\]\(https://youtu\.be/aircAruvnKk\?t=\d+\) Typed after\n"#, options: .regularExpression) != nil
        }, evaluatedWith: app)
        wait(for: [words], timeout: 10)
        sleep(1)
        noteShot(app, "video-moment-saved")

        scroll(app, -600) { close.exists }
        close.click()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "closed")
        scroll(app, 600) { self.button(app, "Play Flow video").exists }
        XCTAssertTrue(button(app, "Play Flow video").exists, "back to its poster")
        // The chips sit under the video, out of the window while the player is docked.
        XCTAssertTrue(comesTrue { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play from'")).count >= 3 }, "the moment saved is a chip too")
    }

    func testAPDFShowsItsFirstPageAndOpens() {
        let app = open("PDF flow")
        let report = button(app, "Open Spring works")
        XCTAssertTrue(report.waitForExistence(timeout: 20), "a PDF is a card, under the name its line gives it")
        let slides = button(app, "Open Launch slides"), locked = button(app, "Open Locked contract")
        XCTAssertTrue(slides.waitForExistence(timeout: 10), "a task's PDF is a card too")
        XCTAssertGreaterThan(slides.frame.minX, report.frame.minX, "beside the task's box")
        let folded = expectation(for: NSPredicate { _, _ in locked.exists && locked.frame.height < 80 }, evaluatedWith: app)
        wait(for: [folded], timeout: 15)
        XCTAssertGreaterThan(report.frame.height, 200, "a page that draws keeps its room")
        XCTAssertLessThan(locked.frame.maxY, report.frame.minY, "the folded card gave its room back")
        sleep(1)
        noteShot(app, "media-pdf")

        report.click()
        XCTAssertTrue(named(app, "Harbor report.pdf").waitForExistence(timeout: 10), "the card opens the file")
    }

    func testMediaInTheDarkTheme() {
        let app = open("Media flow", ["-kore.mac.theme", "dark"])
        XCTAssertTrue(element(app, "embed.audio").waitForExistence(timeout: 20))
        sleep(2)
        noteShot(app, "media-files-dark")
        quickOpen(app, "PDF flow")
        XCTAssertTrue(button(app, "Open Spring works").waitForExistence(timeout: 20))
        sleep(2)
        noteShot(app, "media-pdf-dark")
        quickOpen(app, "Video flow")
        let chip = button(app, "Play from 1:30")
        XCTAssertTrue(chip.waitForExistence(timeout: 20))
        sleep(2)
        noteShot(app, "video-poster-dark")
        chip.click()
        XCTAssertTrue(app.staticTexts["video.clock"].firstMatch.waitForExistence(timeout: 15))
        sleep(3)
        noteShot(app, "video-playing-dark")
        scroll(app, -600) { self.button(app, "Close player").exists }
        sleep(1)
        noteShot(app, "video-docked-dark")
    }
}
