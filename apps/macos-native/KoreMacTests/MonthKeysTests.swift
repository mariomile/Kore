import AppKit
import XCTest
@testable import Kore_Native

/// The month over a day: Esc did nothing once the note under it had the keys.
@MainActor final class MonthKeysTests: XCTestCase {
    private var window: NSWindow!
    private var box: PaneBox!
    private let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    private let month = MonthKeys.Watch(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    private var closed = 0

    override func setUp() async throws {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        content.addSubview(text)
        content.addSubview(month)
        box = PaneBox(content: content, pane: UUID())
        // Not deferred: a window without its number yet gets no keys.
        window = NSWindow(contentRect: content.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = box
        month.active = { true }
        month.close = { [unowned self] in closed += 1 }
        window.makeFirstResponder(text)
    }

    private func key(_ code: UInt16, _ words: String) throws -> NSEvent {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: window.windowNumber, context: nil, characters: words,
                                                   charactersIgnoringModifiers: words, isARepeat: false, keyCode: code))
        XCTAssertTrue(event.window === window, "the key belongs to the month's window")
        return event
    }

    func testEscClosesTheMonthAndTheNoteHasTheKeysAgain() throws {
        XCTAssertTrue(month.take(try key(53, "\u{1b}")))
        XCTAssertEqual(closed, 1)
        XCTAssertTrue(window.firstResponder === text)
    }

    func testNothingIsTypedInTheNoteUnderTheMonth() throws {
        XCTAssertFalse(month.take(try key(0, "a")))
        XCTAssertTrue(window.firstResponder === month, "the letter goes to the month, which drops it")
        XCTAssertTrue(month.take(try key(53, "\u{1b}")))
        XCTAssertTrue(window.firstResponder === text)
    }

    func testAMonthThatIsClosedOrInAnotherPaneTakesNoKey() throws {
        box.dimmed = true
        XCTAssertFalse(month.take(try key(53, "\u{1b}")))
        box.dimmed = false
        month.active = { false }
        XCTAssertFalse(month.take(try key(53, "\u{1b}")))
        XCTAssertEqual(closed, 0)
        XCTAssertTrue(window.firstResponder === text)
    }
}
