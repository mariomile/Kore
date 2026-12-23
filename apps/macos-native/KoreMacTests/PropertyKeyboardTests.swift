import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// A value changed from the keyboard, on a note's real page: the page shows
/// the change at once and the keyboard stays on the value.
@MainActor final class PropertyKeyboardTests: XCTestCase {
    private var root: URL!
    private var session: MacSession!
    private var file: URL { root.appendingPathComponent("Log.md") }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tags"), withIntermediateDirectories: true)
        let fields = [("holder", "Holder", "text"), ("until", "Until", "date"), ("stage", "Stage", "select"), ("insured", "Insured", "checkbox")]
            .map { "  - key: \($0.0)\n    name: \($0.1)\n    type: \($0.2)\n    options: [Booked, Moored]\n" }.joined()
        try "---\nkore: tag\nproperties:\n\(fields)---\n# berth\n".write(to: root.appendingPathComponent("tags/berth.md"), atomically: true, encoding: .utf8)
        try "---\ntags: [berth]\nholder: Quay\nuntil: 2031-03-04\nstage: Moored\ninsured: false\n---\n# Log\n\nThe berth is ready.\n".write(to: file, atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    // MARK: The page

    private func page() async throws -> NSWindow {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadOrganization()
        session = MacSession.current ?? MacSession()
        let window = LiveWindow.make(NotePage(path: "Log.md").environment(store).environment(session), size: NSSize(width: 900, height: 600), in: self)
        try await LiveWindow.live(1)
        return window
    }

    private func value(_ name: String, in window: NSWindow) throws -> PropertyValueKeys.Catcher {
        try XCTUnwrap(MacSession.descendants(of: XCTUnwrap(window.contentView)).compactMap { $0 as? PropertyValueKeys.Catcher }
            .first { $0.accessibilityLabel() == name }, name)
    }

    /// Straight to the window, so it works where a test gets no key window.
    private func press(_ keys: String, in window: NSWindow) throws {
        for event in try LiveWindow.events(keys, in: window) { window.sendEvent(event) }
    }

    /// The names of the values VoiceOver and the flows can find.
    private func spoken(in window: NSWindow) -> [String] {
        var found: [String] = []
        func walk(_ thing: Any, _ depth: Int) {
            guard depth < 60, let one = thing as? NSAccessibilityProtocol else { return }
            if one.accessibilityIdentifier() == "property.focused" { found.append(one.accessibilityLabel() ?? "") }
            for child in one.accessibilityChildren() ?? [] { walk(child, depth + 1) }
        }
        if let content = window.contentView { walk(content, 0) }
        return found
    }

    private func expectHeld(_ row: PropertyValueKeys.Catcher, _ name: String, in window: NSWindow, _ step: String) {
        XCTAssertTrue(window.firstResponder === row, "\(step): the keyboard is on \(name), not on \(LiveWindow.name(window.firstResponder))")
        XCTAssertEqual(row.hold, .keys, "\(step): \(name) wears its ring")
        XCTAssertEqual(spoken(in: window), [name], "\(step): the one value that is spoken")
    }

    // MARK: Changes

    func testAChangedValueKeepsTheKeyboardAndShowsAtOnce() async throws {
        let window = try await page()
        for (name, key) in [("Until", "\u{7f}"), ("Stage", "\u{7f}"), ("Insured", " ")] {
            let row = try value(name, in: window)
            window.makeFirstResponder(row)
            try press(LiveWindow.right, in: window)
            try await LiveWindow.live(0.3)
            expectHeld(row, name, in: window, "before")
            let head = session.liveHead
            try press(key, in: window)
            XCTAssertNotEqual(session.liveHead, head, "\(name): the panel has the change in the turn of the key")
            let story = try await LiveWindow.live(1)
            print("Executed rows change \(name): \(story.joined(separator: " | "))")
            expectHeld(row, name, in: window, "changed")
            // Nothing typed on a value reaches the note.
            try press("x", in: window)
            expectHeld(row, name, in: window, "typed on")
        }
        XCTAssertTrue(session.liveText.hasSuffix("---\n# Log\n\nThe berth is ready.\n"), session.liveText.debugDescription)
        XCTAssertTrue(session.liveHead.contains("holder: Quay\ninsured: true\n---"), "until and stage are gone: \(session.liveHead.debugDescription)")
    }

    func testAPickedValueKeepsTheKeyboard() async throws {
        let window = try await page()
        try XCTSkipUnless(window.isKeyWindow, "this Mac gives a test no key window")
        for (name, keys, now) in [("Until", LiveWindow.right + "\r", "until: 2031-03-05"), ("Stage", "book\r", "stage: Booked")] {
            let row = try value(name, in: window)
            window.makeFirstResponder(row)
            try LiveWindow.type("\r")
            try await LiveWindow.live(1.2)
            let card = try XCTUnwrap(window.childWindows?.first, "\(name): Return opens its card")
            let head = session.liveHead
            try LiveWindow.type("\r", held: true)
            try await LiveWindow.live(0.3)
            XCTAssertEqual(session.liveHead, head, "\(name): the same Return, held, picks nothing")
            XCTAssertTrue(card.isVisible, "\(name): nor closes the card")
            for key in keys {
                try LiveWindow.type(String(key))
                try await LiveWindow.live(0.1)
            }
            XCTAssertTrue(session.liveHead.contains(now), "\(name): picked, and in the panel: \(session.liveHead.debugDescription)")
            let story = try await LiveWindow.live(1.2)
            print("Executed rows pick \(name): \(story.joined(separator: " | "))")
            XCTAssertFalse(card.isVisible, "\(name): the pick closes the card")
            expectHeld(row, name, in: window, "picked")
        }
    }
}
