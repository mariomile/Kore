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
    /// The open note's frontmatter, as typed.
    private var head: String { MacSession.head(of: session.liveText) }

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
        watch(window)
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

    /// Who took the keyboard, and from where in the code: for a failure's words.
    private var moves: [String] = []
    private weak var held: PropertyValueKeys.Catcher?

    private func watch(_ window: NSWindow) {
        let watch = window.observe(\.firstResponder) { [weak self] window, _ in
            let place = Thread.callStackSymbols.dropFirst(3).prefix(14).map { $0.split(separator: " ", maxSplits: 3).last.map(String.init) ?? "" }
            MainActor.assumeIsolated { self?.moves.append("to \(LiveWindow.name(window.firstResponder)) by \(place.joined(separator: " < "))") }
        }
        addTeardownBlock { watch.invalidate() }
    }

    /// The view is looked up each time: SwiftUI may have made it again.
    private func expectHeld(_ name: String, in window: NSWindow, _ step: String) throws {
        let row = try value(name, in: window)
        XCTAssertTrue(window.firstResponder === row, "\(step): the keyboard is on \(name), not on \(LiveWindow.name(window.firstResponder)): \(moves)")
        XCTAssertEqual(row.hold, .keys, "\(step): \(name) wears its ring")
        XCTAssertTrue(row.isAccessibilityElement(), "\(step): \(name) is what VoiceOver reads")
        print("Executed rows \(step) \(name), \(held === row ? "same view" : "new view"): \(moves.joined(separator: " | "))")
        moves = []
        held = row
    }

    // MARK: Two notes

    /// The note that was loaded last took the properties away from every
    /// other page: after Back, a tab, and in the other half of a split.
    func testEveryPageShowsItsOwnProperties() async throws {
        try "---\ntags: [berth]\nholder: Crane\ninsured: false\n---\nNo title line here.\n".write(to: root.appendingPathComponent("Crane.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadOrganization()
        session = MacSession.current ?? MacSession()
        let (log, crane) = (PageVisibility(front: true), PageVisibility(front: true))
        log.inUse = false
        let pages = HStack(spacing: 0) {
            NotePage(path: "Log.md").environment(\.pageVisibility, log)
            NotePage(path: "Crane.md").environment(\.pageVisibility, crane)
        }
        let window = LiveWindow.make(pages.environment(store).environment(session), size: NSSize(width: 1500, height: 600), in: self)
        try await LiveWindow.live(1)
        func insured() throws -> [PropertyValueKeys.Catcher] {
            try MacSession.descendants(of: XCTUnwrap(window.contentView)).compactMap { $0 as? PropertyValueKeys.Catcher }
                .filter { $0.accessibilityLabel() == "Insured" }
                .sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }
        }
        XCTAssertEqual(try insured().count, 2, "both notes show their properties, under a title line and under a drawn name")
        XCTAssertEqual(session.livePath, "Crane.md", "the note in use is the open one")

        (log.inUse, crane.inUse) = (true, false)
        try await LiveWindow.live(0.5)
        XCTAssertEqual(session.livePath, "Log.md", "the page that comes back is the open note, with no key typed in it")
        XCTAssertTrue(head.contains("holder: Quay"), head.debugDescription)
        XCTAssertEqual(try insured().count, 2, "and neither lost its properties")

        // A property changed there lands in the note on that side.
        window.makeFirstResponder(try insured().first)
        try press(" ", in: window)
        try await LiveWindow.live(1)
        XCTAssertTrue(head.contains("insured: true"), head.debugDescription)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("insured: true"))
        XCTAssertTrue(try String(contentsOf: root.appendingPathComponent("Crane.md"), encoding: .utf8).contains("insured: false"))
    }

    // MARK: Changes

    func testAChangedValueKeepsTheKeyboardAndShowsAtOnce() async throws {
        let window = try await page()
        for (name, key) in [("Until", "\u{7f}"), ("Stage", "\u{7f}"), ("Insured", " ")] {
            window.makeFirstResponder(try value(name, in: window))
            try press(LiveWindow.right, in: window)
            try await LiveWindow.live(0.3)
            try expectHeld(name, in: window, "before")
            let before = head
            try press(key, in: window)
            XCTAssertNotEqual(head, before, "\(name): the panel has the change in the turn of the key")
            try await LiveWindow.live(1)
            try expectHeld(name, in: window, "changed")
            // Nothing typed on a value reaches the note.
            try press("x", in: window)
            try expectHeld(name, in: window, "typed on")
        }
        XCTAssertTrue(session.liveText.hasSuffix("---\n# Log\n\nThe berth is ready.\n"), session.liveText.debugDescription)
        XCTAssertTrue(head.contains("holder: Quay\ninsured: true\n---"), "until and stage are gone: \(head.debugDescription)")
    }

    func testAPickedValueKeepsTheKeyboard() async throws {
        let window = try await page()
        try XCTSkipUnless(window.isKeyWindow, "this Mac gives a test no key window")
        let today = NoteProperties.isoDay.string(from: .now)
        let tomorrow = NoteProperties.isoDay.string(from: .now.addingTimeInterval(86_400))
        // From nothing, from another option, then from the day just picked.
        for (name, first, keys, now) in [("Until", "\u{7f}", "\r", "until: \(today)"), ("Stage", "", "book\r", "stage: Booked"),
                                         ("Until", "", LiveWindow.right + "\r", "until: \(tomorrow)")] {
            window.makeFirstResponder(try value(name, in: window))
            try LiveWindow.type(first)
            try await LiveWindow.live(0.5)
            try LiveWindow.type("\r")
            try await LiveWindow.live(1.2)
            let card = try XCTUnwrap(window.childWindows?.first, "\(name): Return opens its card")
            let before = head
            try LiveWindow.type("\r", held: true)
            try await LiveWindow.live(0.3)
            XCTAssertEqual(head, before, "\(name): the same Return, held, picks nothing")
            XCTAssertTrue(card.isVisible, "\(name): nor closes the card")
            for key in keys {
                try LiveWindow.type(String(key))
                try await LiveWindow.live(0.1)
            }
            XCTAssertTrue(head.contains(now), "\(name): picked, and in the panel: \(head.debugDescription)")
            try await LiveWindow.live(1.2)
            XCTAssertFalse(card.isVisible, "\(name): the pick closes the card")
            try expectHeld(name, in: window, "picked")
        }
    }
}
