import AppKit
import XCTest
@testable import Kore_Native

/// The window steps back after a few letters, and comes back for whoever
/// reaches for it.
@MainActor final class ChromeRestTests: XCTestCase {
    private var rest: ChromeRest!

    override func setUp() async throws {
        rest = ChromeRest()
        rest.allowed = { true }
    }

    override func tearDown() async throws {
        rest.wake()
        UserDefaults.standard.removeObject(forKey: MacAppearance.focusModeKey)
        UserDefaults.standard.removeObject(forKey: ChromeRest.key)
    }

    private func write(_ times: TimeInterval...) { times.forEach { rest.typed(at: $0, in: nil) } }

    func testAFewLettersInARowHideTheWindow() {
        write(10, 10.2)
        XCTAssertFalse(rest.resting, "two letters are a correction")
        write(10.4)
        XCTAssertTrue(rest.resting)
    }

    func testLettersFarApartDoNot() {
        write(10, 12, 14, 16)
        XCTAssertFalse(rest.resting)
        write(16.3, 16.6)
        XCTAssertTrue(rest.resting, "the last three came together")
    }

    func testThePointerBringsItBackOnceItMeansTo() {
        write(1, 1.1, 1.2)
        rest.pointerMoved(by: 10, onEdge: false)
        XCTAssertTrue(rest.resting, "a nudge of the desk")
        write(1.3)
        rest.pointerMoved(by: 20, onEdge: false)
        XCTAssertTrue(rest.resting, "a letter starts the count again")
        rest.pointerMoved(by: 6, onEdge: false)
        XCTAssertFalse(rest.resting)
        write(1.4)
        XCTAssertFalse(rest.resting, "one more letter does not hide it again")
    }

    func testInFocusModeOnlyTheEdgesBringItBack() {
        UserDefaults.standard.set(true, forKey: MacAppearance.focusModeKey)
        write(1, 1.1, 1.2)
        rest.pointerMoved(by: 400, onEdge: false)
        XCTAssertTrue(rest.resting)
        rest.pointerMoved(by: 5, onEdge: true)
        XCTAssertFalse(rest.resting)
    }

    func testTheSettingTurnsItOffAndFocusModeStillHides() {
        let shared = ChromeRest()
        UserDefaults.standard.set(false, forKey: ChromeRest.key)
        XCTAssertFalse(shared.allowed())
        UserDefaults.standard.set(true, forKey: MacAppearance.focusModeKey)
        XCTAssertEqual(shared.allowed(), !NSWorkspace.shared.isVoiceOverEnabled)
    }

    /// The sidebar's piece fades where it stands, and still takes the pointer that comes for it.
    func testThePiecesFadeInPlace() {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("main-test")
        defer { window.close() }
        let piece = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
        piece.wantsLayer = true
        window.contentView?.addSubview(piece)
        rest.add(piece)
        for time in [1, 1.1, 1.2] { rest.typed(at: time, in: window) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(piece.alphaValue, ChromeRest.faded, accuracy: 0.0005)
        XCTAssertEqual(window.standardWindowButton(.closeButton)?.alphaValue ?? 1, ChromeRest.faded, accuracy: 0.0005)
        XCTAssertEqual(piece.frame, NSRect(x: 0, y: 0, width: 200, height: 400))
        rest.wake()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(piece.alphaValue, 1, accuracy: 0.0005)
        XCTAssertEqual(window.standardWindowButton(.closeButton)?.alphaValue ?? 0, 1, accuracy: 0.0005)
    }

    func testAnotherNotesWindowKeepsItsButtons() {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("note-test")
        defer { window.close() }
        for time in [1, 1.1, 1.2] { rest.typed(at: time, in: window) }
        XCTAssertFalse(rest.resting)
    }
}
