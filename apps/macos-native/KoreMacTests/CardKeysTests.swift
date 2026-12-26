import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// The cards a property opens, in a real key window: who holds the keyboard
/// before, while and after a card is up.
@MainActor final class CardKeysTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tags"), withIntermediateDirectories: true)
        let fields = [("holder", "Holder", "text"), ("until", "Until", "date"), ("stage", "Stage", "select"), ("papers", "Papers", "relations")]
            .map { "  - key: \($0.0)\n    name: \($0.1)\n    type: \($0.2)\n    options: [Booked, Moored]\n" }.joined()
        try "---\nkore: tag\nproperties:\n\(fields)---\n# berth\n".write(to: root.appendingPathComponent("tags/berth.md"), atomically: true, encoding: .utf8)
        try "---\ntags: [berth]\nholder: Quay\n---\n# Log\n".write(to: root.appendingPathComponent("Log.md"), atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    // MARK: The window

    private func panel() async throws -> NSWindow {
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadOrganization()
        let session = MacSession.current ?? MacSession()
        let text = try String(contentsOf: root.appendingPathComponent("Log.md"), encoding: .utf8)
        let window = LiveWindow.make(NoteProperties(path: "Log.md", text: text, unfolded: true)
            .frame(width: 600, alignment: .topLeading).frame(maxHeight: .infinity, alignment: .topLeading).padding(20)
            .environment(store).environment(session), size: NSSize(width: 672, height: 460), in: self)
        try await LiveWindow.live(0.6)
        try XCTSkipUnless(window.isKeyWindow, "this Mac gives a test no key window")
        return window
    }

    private func value(_ name: String, in window: NSWindow) throws -> PropertyValueKeys.Catcher {
        try XCTUnwrap(MacSession.descendants(of: XCTUnwrap(window.contentView)).compactMap { $0 as? PropertyValueKeys.Catcher }
            .first { $0.accessibilityLabel() == name }, name)
    }

    private func field(in window: NSWindow) -> NSTextField? {
        window.contentView.flatMap { MacSession.descendants(of: $0).compactMap { $0 as? KeyField.Field }.first }
    }

    // MARK: Dialogs

    /// The page behind had the keys: the dialog's first field takes them and
    /// the second leaves them there. Esc goes on to the dialog's Cancel.
    func testADialogsFieldTakesTheKeyboardAndLeavesEscapeToTheDialog() async throws {
        let dialog = DialogProbe()
        let window = LiveWindow.make(DialogProbe.Page(probe: dialog), size: NSSize(width: 480, height: 320), in: self)
        try await LiveWindow.live(0.4)
        try XCTSkipUnless(window.isKeyWindow, "this Mac gives a test no key window")
        let page = try XCTUnwrap(field(in: window))
        XCTAssertNotNil(page.currentEditor(), "the page has the keys")
        dialog.isShown = true
        try await LiveWindow.live(0.4)
        let fields = MacSession.descendants(of: try XCTUnwrap(window.contentView)).compactMap { $0 as? KeyField.Field }
        let name = try XCTUnwrap(fields.first { $0.accessibilityLabel() == "Name" }), other = try XCTUnwrap(fields.first { $0.accessibilityLabel() == "Other" })
        XCTAssertNotNil(name.currentEditor(), "the dialog's field has the caret")
        XCTAssertNil(other.currentEditor())
        try LiveWindow.type("moor")
        try await LiveWindow.live(0.2)
        XCTAssertEqual(dialog.name, "moor", "what is typed goes over the old name")
        try LiveWindow.type("\r")
        try await LiveWindow.live(0.2)
        XCTAssertEqual(dialog.sent, 1, "Return sends it once")
        try LiveWindow.type(LiveWindow.escape)
        try await LiveWindow.live(0.2)
        XCTAssertEqual(dialog.cancelled, 1, "Esc is the dialog's")
    }

    // MARK: Cards

    func testAPickersFieldHoldsTheKeyboardAndGivesItBack() async throws {
        let window = try await panel()
        for name in ["Stage", "Papers", "Tags"] {
            let row = try value(name, in: window)
            window.makeFirstResponder(row)
            try LiveWindow.type("\r")
            let story = try await LiveWindow.live(1.2)
            print("Executed rows card \(name): \(story.joined(separator: " | "))")
            let card = try XCTUnwrap(window.childWindows?.first, "\(name): Return opens its card")
            let field = try XCTUnwrap(field(in: card), "\(name): with a field")
            XCTAssertTrue(card.isKeyWindow, "\(name): the card is the key window")
            XCTAssertNotNil(field.currentEditor(), "\(name): its field has the caret")
            try LiveWindow.type("moor")
            try await LiveWindow.live(0.3)
            XCTAssertEqual(field.stringValue, "moor", "\(name): what is typed is in the field")
            try LiveWindow.type(LiveWindow.escape)
            let after = try await LiveWindow.live(1)
            print("Executed rows card \(name) closed: \(after.joined(separator: " | "))")
            XCTAssertFalse(card.isVisible, "\(name): Esc closes it")
            XCTAssertTrue(window.isKeyWindow, "\(name): the note's window has the keys again")
            XCTAssertTrue(window.firstResponder === row, "\(name): on the value it left")
        }
    }

    /// A click leaves the keyboard where it was; the value takes it, then its card.
    func testACardTheMouseOpensHoldsTheKeyboardAndLeavesItOnItsValue() async throws {
        let window = try await panel()
        for name in ["Stage", "Until", "Papers"] {
            let row = try value(name, in: window)
            window.makeFirstResponder(nil)
            try LiveWindow.click(row, at: NSPoint(x: 12, y: row.bounds.midY))
            let story = try await LiveWindow.live(1.2)
            print("Executed rows click \(name): \(story.joined(separator: " | "))")
            let card = try XCTUnwrap(window.childWindows?.first, "\(name): a click opens its card")
            if name != "Until" {
                XCTAssertNotNil(try XCTUnwrap(field(in: card), name).currentEditor(), "\(name): its field has the caret")
            }
            try LiveWindow.type(LiveWindow.escape)
            try await LiveWindow.live(1)
            XCTAssertFalse(card.isVisible, "\(name): Esc closes it")
            XCTAssertTrue(window.firstResponder === row, "\(name): the keyboard is on the value, not on \(LiveWindow.name(window.firstResponder))")
        }
    }

    func testTheCalendarCardHoldsTheKeyboard() async throws {
        let window = try await panel(), row = try value("Until", in: window)
        window.makeFirstResponder(row)
        try LiveWindow.type("\r")
        let story = try await LiveWindow.live(1.2)
        print("Executed rows card Until: \(story.joined(separator: " | "))")
        let card = try XCTUnwrap(window.childWindows?.first, "Return opens the calendar")
        XCTAssertTrue(card.isKeyWindow, "the calendar is the key window")
        try LiveWindow.type(LiveWindow.escape)
        try await LiveWindow.live(1)
        XCTAssertFalse(card.isVisible, "Esc closes it")
        XCTAssertTrue(window.firstResponder === row, "the keyboard is on the value it left")
    }

    // MARK: Carets

    func testAValueTheKeyboardLeftShowsNoCaret() async throws {
        let window = try await panel()
        let words = try XCTUnwrap(MacSession.propertyFields(in: XCTUnwrap(window.contentView)).first)
        func carets() -> [NSTextInsertionIndicator] {
            MacSession.descendants(of: words).compactMap { $0 as? NSTextInsertionIndicator }.filter { !$0.isHiddenOrHasHiddenAncestor && $0.displayMode != .hidden }
        }
        func say(_ step: String) {
            let all = MacSession.descendants(of: words).filter { LiveWindow.name($0).contains("Insertion") }
            print("Executed rows caret \(step): shown \(carets().count) of \(all.map { "\(LiveWindow.name($0)) hidden \($0.isHidden) alpha \($0.alphaValue) mode \(($0 as? NSTextInsertionIndicator)?.displayMode.rawValue ?? -1)" })")
        }
        say("before")
        words.takeKeyboard()
        words.setSelectedRange(NSRange(location: 4, length: 0))
        try await LiveWindow.live(0.4)
        say("typing")
        XCTAssertEqual(carets().count, 1, "the caret is in the words")
        window.makeFirstResponder(try value("Until", in: window))
        try await LiveWindow.live(0.4)
        say("left")
        XCTAssertEqual(carets().count, 0, "and gone with the keyboard")
    }
}

/// A page with the keys, and a dialog that comes over it.
@Observable @MainActor private final class DialogProbe {
    var isShown = false
    var page = ""
    var name = "ferry"
    var other = ""
    var sent = 0
    var cancelled = 0

    struct Page: View {
        @Bindable var probe: DialogProbe

        var body: some View {
            VStack {
                KeyField(text: $probe.page, placeholder: "Page")
                if probe.isShown {
                    DialogField(text: $probe.name, opens: true) { probe.sent += 1 }
                    DialogField(text: $probe.other, name: "Other")
                    Button("Cancel") { probe.cancelled += 1 }.keyboardShortcut(.cancelAction)
                }
            }
            .padding()
        }
    }
}
