import AppKit
import XCTest
@testable import Kore_Native

/// The page's keys under Settings or a dialog: Esc and typing went on into
/// the note under the card.
@MainActor final class PaneKeysTests: XCTestCase {
    func testACoveredPageLetsGoOfTheKeysAndHasThemBack() {
        let pane = UUID(), text = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let area = PaneArea(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let window = NSWindow(contentRect: area.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = area
        let box = PaneBox(content: text, pane: pane)
        area.addSubview(box)
        area.place([pane: box], tree: nil, focus: pane)
        window.makeFirstResponder(text)

        area.holdKeys(true)
        XCTAssertFalse(window.firstResponder === text, "the note under the card has no keys")
        area.holdKeys(false)
        XCTAssertTrue(window.firstResponder === text, "they come back once it is gone")
    }

    /// The palette's field, or a dialog's, is still in the window as it fades
    /// out: the keys went with it and typing landed nowhere.
    func testAPageTakesTheKeysBackFromAFieldThatIsLeaving() {
        let pane = UUID(), text = NSTextView(), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        let area = PaneArea(frame: NSRect(x: 0, y: 0, width: 600, height: 400)), content = NSView(frame: area.frame)
        let window = NSWindow(contentRect: area.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = content
        content.addSubview(area)
        let box = PaneBox(content: text, pane: pane)
        area.addSubview(box)
        area.place([pane: box], tree: nil, focus: pane)
        window.makeFirstResponder(text)

        area.holdKeys(true)
        content.addSubview(field)
        window.makeFirstResponder(field)
        area.holdKeys(false)
        XCTAssertTrue(window.firstResponder === text, "typing goes on in the note")
        field.removeFromSuperview()
        XCTAssertTrue(window.firstResponder === text, "and the field takes nothing as it goes")
    }

    /// Keys that were elsewhere (the sidebar) stay there.
    func testAPageWithoutTheKeysTakesNone() {
        let pane = UUID(), text = NSTextView(), side = NSTextView()
        let area = PaneArea(frame: NSRect(x: 0, y: 0, width: 600, height: 400)), content = NSView(frame: area.frame)
        let window = NSWindow(contentRect: area.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = content
        content.addSubview(area)
        content.addSubview(side)
        let box = PaneBox(content: text, pane: pane)
        area.addSubview(box)
        area.place([pane: box], tree: nil, focus: pane)
        window.makeFirstResponder(side)

        area.holdKeys(true)
        area.holdKeys(false)
        XCTAssertTrue(window.firstResponder === side)
    }
}
