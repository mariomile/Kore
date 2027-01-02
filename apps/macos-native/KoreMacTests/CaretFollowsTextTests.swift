import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// The caret stands on its own row also when the lines around it move by
/// themselves, with no key and no click: TextKit guesses how tall the lines it
/// has not laid out are, and corrects it as they come near the window.
@MainActor final class CaretFollowsTextTests: XCTestCase {
    private final class Room: ObservableObject { @Published var height: CGFloat = 24 }
    private struct Header: View {
        @ObservedObject var room: Room
        var body: some View { Color.clear.frame(height: room.height) }
    }

    private var root: URL!
    private let room = Room()

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-follow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: MacSmoothCaret.key)
        try? FileManager.default.removeItem(at: root)
    }

    /// A long made-up note, of paragraphs of two to six sentences.
    private var note: String {
        (1...120).map { index in
            "**Question \(index): how do the tides of the harbour turn?**\n\nAnswer \(index)."
                + String(repeating: " The *old* sea wall holds the [tide](https://example.com/tide) back, and `boats` wait for the water.", count: 2 + index % 5)
        }.joined(separator: "\n\n")
    }

    /// The note's editor, its caret at `caret`, or at the end.
    private func editor(caret words: String?, glides: Bool = true) async throws -> MacNoteTextView {
        UserDefaults.standard.set(glides, forKey: MacSmoothCaret.key)
        let vault = Vault(root: root), path = "\(UUID().uuidString).md"
        try note.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let window = LiveWindow.make(MacEditor(path: path, vault: vault, header: Header(room: room)), size: NSSize(width: 860, height: 620), isAlwaysKey: true, in: self)
        try await LiveWindow.live(0.5)
        let view = try XCTUnwrap(MacSession.descendants(of: XCTUnwrap(window.contentView)).compactMap { $0 as? MacNoteTextView }.first)
        window.makeFirstResponder(view)
        let text = view.string as NSString, place = words.map { NSMaxRange(text.range(of: $0)) + 140 } ?? text.length
        view.scrollRangeToVisible(NSRange(location: place, length: 0))
        try await LiveWindow.live(0.2)
        view.setSelectedRange(NSRange(location: place, length: 0))
        try await LiveWindow.live(0.4)
        // The first scroll goes by guessed heights, and can stop short of the line.
        for _ in 0..<10 where !isOnScreen(view) {
            view.scrollRangeToVisible(NSRange(location: place, length: 0))
            try await LiveWindow.live(0.1)
        }
        XCTAssertTrue(isOnScreen(view), "the caret's line is on screen to begin with")
        return view
    }

    /// The row of the caret, as the words are drawn now.
    private func row(in view: MacNoteTextView) throws -> CGRect {
        let layout = try XCTUnwrap(view.textLayoutManager), caret = min(view.selectedRange().location, (view.string as NSString).length - 1)
        let at = try XCTUnwrap(layout.location(layout.documentRange.location, offsetBy: caret))
        let fragment = try XCTUnwrap(layout.textLayoutFragment(for: at)), start = layout.offset(from: fragment.rangeInElement.location, to: at)
        let row = try XCTUnwrap(fragment.textLineFragments.last { $0.characterRange.location <= start })
        return row.typographicBounds.offsetBy(dx: view.textContainerOrigin.x + fragment.layoutFragmentFrame.minX, dy: view.textContainerOrigin.y + fragment.layoutFragmentFrame.minY)
    }

    /// Whether the caret's line is among those on screen. TextKit is asked where
    /// a line is only then: asked of one far away, it moves the others.
    private func isOnScreen(_ view: MacNoteTextView) -> Bool {
        view.embedRange.map { $0.location <= view.selectedRange().location && view.selectedRange().location <= NSMaxRange($0) } ?? false
    }

    /// How far the caret a person sees stands from its row: the bar, or AppKit's
    /// own with the bar off, unless the bar stands in for it. Nil when none is seen.
    private func away(_ view: MacNoteTextView) throws -> CGFloat? {
        let bar = try XCTUnwrap(view.smoothCaret)
        if !bar.isHidden { return try abs(bar.frame.midY - row(in: view).midY) }
        guard !bar.glides, view.insertionPointColor != .clear, let system = bar.system else { return nil }
        return try abs(view.convert(system.frame, from: system.superview).midY - row(in: view).midY)
    }

    /// What `away` read, for a caret that is not seen.
    private func state(_ view: MacNoteTextView) -> String {
        "caret \(view.selectedRange()), on screen \(view.embedRange.map { "\($0)" } ?? "none"), AppKit's \(view.smoothCaret?.system == nil ? "not found" : "found"), \(view.insertionPointColor == .clear ? "clear" : "drawn"), key window \(view.window?.isKeyWindow == true)"
    }

    /// Scrolls a frame at a time, and in each one asks for the caret on its row
    /// when that is on screen, and for none anywhere else.
    private func scroll(_ view: MacNoteTextView, by step: CGFloat, frames: Int, _ name: String, until isDone: () throws -> Bool = { false }) async throws {
        let scroll = try XCTUnwrap(view.enclosingScrollView), clip = scroll.contentView
        var faults: [String] = []
        for frame in 0..<frames {
            guard try !isDone() else { break }
            clip.setBoundsOrigin(NSPoint(x: 0, y: max(0, min(clip.bounds.minY + step, view.frame.height - clip.bounds.height))))
            scroll.reflectScrolledClipView(clip)
            try await LiveWindow.live(0.03)
            if isOnScreen(view) {
                let away = try away(view) ?? .infinity
                if away > 2 { faults.append("frame \(frame): \(away) away") }
            } else if let bar = view.smoothCaret, bar.glides, !bar.isHidden {
                faults.append("frame \(frame): seen with its line off the screen")
            }
        }
        XCTAssertEqual(faults, [], name)
    }

    func testTheCaretGoesWithItsLineWhileThePageScrolls() async throws {
        for glides in [true, false] {
            for words in ["Answer 80.", nil] {
                let view = try await editor(caret: words, glides: glides), name = "\(words ?? "the end"), \(glides ? "the bar" : "AppKit's")"
                XCTAssertLessThan(try XCTUnwrap(away(view), "\(name): \(state(view))"), 2, "\(name): placed")
                try await scroll(view, by: -120, frames: 50, "\(name): on the way up")
                XCTAssertFalse(isOnScreen(view), "\(name): scrolled away from it")
                XCTAssertNil(try away(view), "\(name): no caret among other lines")
                try await scroll(view, by: 120, frames: 200, "\(name): on the way down") { try self.isOnScreen(view) && view.visibleRect.contains(self.row(in: view)) }
                try await LiveWindow.live(0.3)
                XCTAssertTrue(isOnScreen(view), "\(name): back at it")
                XCTAssertLessThan(try XCTUnwrap(away(view), "\(name): it shows again"), 2, "\(name): on its row")
                // Its next step starts from there: AppKit's caret came along.
                let system = try XCTUnwrap(view.smoothCaret?.system.map { view.convert($0.frame, from: $0.superview) })
                XCTAssertEqual(system.midY, try row(in: view).midY, accuracy: 2, "\(name): AppKit's caret")
            }
        }
    }

    /// Its line off the screen, then the whole note deleted: the caret is back,
    /// also once the keys went elsewhere and returned.
    func testTheCaretShowsInANoteDeletedWhole() async throws {
        for glides in [true, false] {
            let view = try await editor(caret: "Answer 1.", glides: glides), window = try XCTUnwrap(view.window)
            view.setSelectedRange(NSRange(location: 0, length: 0))
            try await scroll(view, by: 120, frames: 50, "scrolled away")
            XCTAssertFalse(isOnScreen(view), "its line is off the screen")
            // The first ⌘A takes the block, the second the note.
            view.selectAll(nil)
            view.selectAll(nil)
            view.deleteBackward(nil)
            for step in ["deleted", "back from elsewhere"] {
                try await LiveWindow.live(0.4)
                XCTAssertEqual(view.string, "", step)
                XCTAssertTrue(view.smoothCaret?.isHidden == false || view.insertionPointColor != .clear, "\(step), the bar \(glides): a caret shows")
                window.makeFirstResponder(nil)
                try await LiveWindow.live(0.1)
                window.makeFirstResponder(view)
            }
        }
    }

    func testTheCaretGoesWithItsLineUnderAHeaderThatGrows() async throws {
        let view = try await editor(caret: "Answer 1."), before = try row(in: view).midY
        for height in [180.0, 60] {
            room.height = height
            try await LiveWindow.live(0.5)
            XCTAssertNotEqual(try row(in: view).midY, before, accuracy: 20, "\(height): the text did move")
            XCTAssertLessThan(try XCTUnwrap(away(view)), 2, "\(height): the caret")
        }
    }
}
