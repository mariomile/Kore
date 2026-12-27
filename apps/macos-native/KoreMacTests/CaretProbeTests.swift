import AppKit
import XCTest
@testable import Kore_Native

/// A probe, removed once read: where the caret is said to stand on a note's
/// empty last line and after its first letter, at once and later, at the text
/// size before and after. It fails on purpose, so that its numbers are kept.
@MainActor
final class CaretProbeTests: XCTestCase {
    func testWhereTheCaretStands() throws {
        let kept = MacAppearance.textScale
        defer { MacAppearance.textScale = kept }
        for step in [NoteTextSize.small, .medium] {
            MacAppearance.textScale = step.scale
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("caret-probe-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            let vault = Vault(root: root)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try "One\n".write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
            let editors = NoteEditors([EditorSession(path: "Note.md", vault: vault)])
            defer { editors.close() }
            let view = editors.views[0]
            XCTAssertTrue(try XCTUnwrap(view.window).makeFirstResponder(view))
            for round in 0..<5 {
                for kind in EditorStillness.kinds { try probe(view, kind.name, kind.text + "\n\n\n", "\(step) round \(round)") }
            }
        }
        XCTFail("the probe's numbers are in the log: Executed probe")
    }

    private func probe(_ view: MacNoteTextView, _ name: String, _ text: String, _ step: String) throws {
        let storage = try XCTUnwrap(view.textStorage)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        wait(0.001)
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        wait(0.001)
        view.layoutColumn()
        wait(0.001)
        let empty = look(view)
        view.insertText("x", replacementRange: view.selectedRange())
        wait(0.001)
        let soon = look(view)
        wait(0.3)
        print("Executed probe \(step), \(name): EMPTY \(empty) SOON \(soon) LATER \(look(view))")
    }

    private func look(_ view: MacNoteTextView) -> String {
        let system = MacSession.descendants(of: view).compactMap { $0 as? NSTextInsertionIndicator }.map { view.convert($0.frame, from: $0.superview) }
        let screen = view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil)
        let input = view.window.map { view.convert($0.convertFromScreen(screen), from: nil) } ?? .zero
        var last = "none"
        if let layout = view.textLayoutManager {
            layout.ensureLayout(for: layout.documentRange)
            layout.enumerateTextLayoutFragments(from: layout.documentRange.endLocation, options: [.reverse, .ensuresLayout]) { fragment in
                last = "\(fragment.layoutFragmentFrame.minY) \(fragment.textLineFragments.map { "\($0.typographicBounds.minY)+\($0.typographicBounds.height)" })"
                return false
            }
        }
        func brief(_ rect: NSRect) -> String { "\(rect.minY)+\(rect.height)" }
        return "caret \(view.caretRect().map(brief) ?? "none"), system \(system.map(brief)), input \(brief(input)), origin \(view.textContainerOrigin.y), last \(last), words \(view.styler?.wordHeight ?? 0)"
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
}
