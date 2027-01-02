import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// The iPhone's random edits (`EditorFuzz`, one script for both apps) on the
/// Mac's editor. Every unit run plays the first 200 sequences; a release plays
/// them all: `TEST_RUNNER_KORE_FUZZ_SEQUENCES=2000 xcodebuild test …`.
@MainActor final class EditorFuzzTests: XCTestCase {
    /// Throwaway: the seed that went red, many times with each cure.
    func testASeedWithEachCure() throws {
        for round in 0..<30 { for cure in 0...3 { try play([1_520_465], cure: cure, name: "seed round \(round)") } }
        tell("seed")
    }
    func testBAllAsItShips() throws { try all(cure: 0) }
    func testCAllFromTheScreenOn() throws { try all(cure: 2) }
    func testDAllTheWholeNote() throws { try all(cure: 3) }
    func testEAllAsItShipsAgain() throws { try all(cure: 0) }
    func testFAllFromTheScreenOnAgain() throws { try all(cure: 2) }

    private var faults: [Int: Int] = [:], plays: [Int: Int] = [:], cures: [Int: Int] = [:]

    private func all(cure: Int) throws {
        try play((0..<200).map { UInt64($0) &* 7919 &+ 17 }, cure: cure, name: "all")
        tell("all")
    }

    private func tell(_ name: String) {
        for cure in plays.keys.sorted() {
            print("Executed probe \(name) cure \(cure): \(faults[cure] ?? 0) red of \(plays[cure] ?? 0), cured \(cures[cure] ?? 0) times, crooked at once \(MacFuzzEditor.crookedAtOnce)")
        }
    }

    private func play(_ seeds: [UInt64], cure: Int, name: String) throws {
        let page = MacFuzzPage()
        defer { page.close(); MacNoteTextView.probeCure = 0 }
        MacNoteTextView.probeCure = cure
        let fuzz = EditorFuzz { try MacFuzzEditor($0, on: page) }
        for seed in seeds {
            MacNoteTextView.probeCures = 0
            let fault = try autoreleasepool { try fuzz.play(seed) }
            plays[cure, default: 0] += 1
            cures[cure, default: 0] += MacNoteTextView.probeCures
            if MacNoteTextView.probeCures > 0 { print("Executed probe \(name) cure \(cure) seed \(seed): cured \(MacNoteTextView.probeCures)") }
            guard let fault else { continue }
            faults[cure, default: 0] += 1
            print("Executed probe \(name) cure \(cure) seed \(seed) RED: \(fault.replacingOccurrences(of: "\n", with: " "))")
        }
    }

    /// Hidden marks move the caret a key or a click moves, never the one typing
    /// leaves: a word goes on inside its marks until their key is pressed again.
    func testTypingKeepsItsPlaceBetweenMarks() throws {
        defer { UserDefaults.standard.removeObject(forKey: MacAppearance.marksKey) }
        UserDefaults.standard.set(MarkdownMarks.hide.rawValue, forKey: MacAppearance.marksKey)
        let page = MacFuzzPage()
        addTeardownBlock { @MainActor in page.close() }
        for kind in [InlineFormat.bold, .italic, .code] {
            let mark = kind.rawValue
            let editor = try MacFuzzEditor("- By\n- Reef\n", on: page)
            defer { editor.close() }
            func expect(_ marked: String, line: UInt = #line) { XCTAssertEqual(editor.marked, marked + "\n- Reef\n", mark, line: line) }
            editor.select(NSRange(location: 4, length: 0))
            editor.type(" ")
            editor.mark(kind)
            editor.type("Dawn watch")
            expect("- By \(mark)Dawn watch|\(mark)")
            editor.mark(kind)
            editor.type(" on")
            expect("- By \(mark)Dawn watch\(mark) on|")
            // A letter taken back at the end and typed again.
            editor.select(NSRange(location: ("- By \(mark)Dawn watch\(mark)" as NSString).length, length: 0))
            editor.backspace(1)
            expect("- By \(mark)Dawn watc|\(mark) on")
            editor.type("h")
            expect("- By \(mark)Dawn watch|\(mark) on")
            editor.undo()
            expect("- By \(mark)Dawn watc|\(mark) on")
            editor.redo()
            expect("- By \(mark)Dawn watch|\(mark) on")
            // The space typed before the key is pressed again goes out too.
            editor.type(" ")
            editor.mark(kind)
            expect("- By \(mark)Dawn watch\(mark) | on")
        }
    }
}

/// The window the sequences' editors stand in, one after the other, and their
/// clipboard, never the Mac's own. Taller than any of their notes: a caret the
/// window's bottom edge cuts would read as a short one.
@MainActor private final class MacFuzzPage {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 2000), styleMask: [.titled], backing: .buffered, defer: false)
    let board = NSPasteboard(name: NSPasteboard.Name("kore.tests.fuzz.\(UUID().uuidString)"))

    init() {
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
    }

    func close() {
        window.close()
        board.releaseGlobally()
    }
}

/// A note in the Mac's editor, hosted as a page hosts it, on a throwaway vault.
@MainActor private final class MacFuzzEditor: FuzzedEditor {
    private static let path = "Case.md"
    private let page: MacFuzzPage
    private let root: URL
    private let vault: Vault
    private let view: MacNoteTextView
    private let session: EditorSession

    init(_ text: String, on page: MacFuzzPage) throws {
        self.page = page
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-fuzz-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
        try text.write(to: vault.url(for: Self.path), atomically: true, encoding: .utf8)
        let host = NSHostingView(rootView: MacEditor(path: Self.path, vault: vault, header: Color.clear.frame(height: 24),
                                                      footer: AnyView(Color.clear.frame(height: 40))))
        page.window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> MacNoteTextView? { (view as? MacNoteTextView) ?? view.subviews.lazy.compactMap(find).first }
        Self.wait(until: { find(host) != nil })
        view = try XCTUnwrap(find(host))
        session = try XCTUnwrap(view.session)
        page.window.makeFirstResponder(view)
        view.clipboard = page.board
        // The system's spelling corrections are its own, and come when it likes.
        view.isAutomaticSpellingCorrectionEnabled = false
        // A whole test runs inside one event, and a manager keeps one group for
        // an event: `press` stands for the event here.
        session.history.manager.groupsByEvent = false
        Self.wait()
    }

    var text: String { view.string }
    var written: String { Self.unseeded(text) }

    var marked: String {
        let marked = NSMutableString(string: text), selection = view.selectedRange()
        guard selection.length > 0 else { marked.insert("|", at: selection.location); return marked as String }
        marked.insert("]", at: NSMaxRange(selection))
        marked.insert("[", at: selection.location)
        return marked as String
    }

    /// The bullet an empty note opens on is not in its file.
    private static func unseeded(_ text: String) -> String { text == EditorSession.startBullet ? "" : text }

    // MARK: Keys

    /// One event with an edit in it: one group of Undo.
    private func press(_ edit: () -> Void) {
        session.history.manager.beginUndoGrouping()
        edit()
        session.history.manager.endUndoGrouping()
        Self.wait()
    }

    private func press(_ command: Selector) { press { view.doCommand(by: command) } }

    func type(_ string: String) {
        for character in string {
            if character == "\t" { tab(); continue }
            press { view.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        }
    }

    func ret() { press(#selector(NSResponder.insertNewline(_:))) }
    func backspace(_ times: Int) { for _ in 0..<times { press(#selector(NSResponder.deleteBackward(_:))) } }
    func tab() { press(#selector(NSResponder.insertTab(_:))) }
    func shiftTab() { press(#selector(NSResponder.insertBacktab(_:))) }
    func select(_ range: NSRange) { view.setSelectedRange(range); Self.wait() }
    func toggleTask() { press { view.toggleTaskAtCaret() } }
    func checklist() { press { _ = view.onBlockKey?(.checklist) } }
    func bullets() { press { _ = view.onBlockKey?(.bullets) } }
    func numbers() { press { _ = view.onBlockKey?(.numbers) } }
    func heading(_ level: Int) { press { _ = view.onBlockKey?(.heading(level)) } }
    func bold() { mark(.bold) }
    func mark(_ kind: InlineFormat) { press { view.mark(kind) } }
    func moveBlock(up: Bool) { press { _ = view.onMoveBlock?(up) } }

    func paste(_ string: String) {
        page.board.clearContents()
        page.board.setString(string, forType: .string)
        press { _ = view.pasteAsKore(page.board) }
    }

    func cut() { press { view.cut(nil) } }
    func slash(_ query: String) { type("/" + query); ret() }

    var canUndo: Bool { session.history.manager.canUndo }
    func undo() { session.history.manager.undo(); Self.wait() }
    func redo() { session.history.manager.redo(); Self.wait() }

    // MARK: Checks

    /// AppKit places its caret, and the page its footer, a turn or more after
    /// the key: what looks wrong at once is looked at again before it counts.
    func caretFault() -> String? { settled(misplacedCaret) }
    func footerFault() -> String? {
        if crooked() != nil { Self.crookedAtOnce += 1 }
        if let fault = settled(crooked) { picture(); return fault }
        return settled(misplacedFooter)
    }

    static var crookedAtOnce = 0, pictures = 0

    /// Lines that do not stand right under the one before them.
    private func crooked() -> String? {
        guard !view.linesFollow, let layout = view.textLayoutManager else { return nil }
        var lines: [String] = []
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame
            lines.append(String(format: "%.2f+%.2f", frame.minY, frame.height))
            return true
        }
        return "CROOKED \(lines.joined(separator: " ")) in \(text.debugDescription)"
    }

    private func picture() {
        guard Self.pictures < 4, let picture = view.bitmapImageRepForCachingDisplay(in: NSRect(x: 0, y: 0, width: 760, height: 760)) else { return }
        Self.pictures += 1
        view.cacheDisplay(in: NSRect(x: 0, y: 0, width: 760, height: 760), to: picture)
        guard let data = picture.representation(using: .jpeg, properties: [.compressionFactor: 0.5]) else { return }
        print("Executed probe PICTURE \(Self.pictures) \(data.base64EncodedString())")
    }

    private func settled(_ fault: () -> String?) -> String? {
        guard fault() != nil else { return nil }
        Self.wait(until: { fault() == nil }, for: 0.5)
        return fault()
    }

    private func misplacedFooter() -> String? {
        guard let footer = view.footer, let lines = try? view.drawnLines() else { return "no footer under the text" }
        guard let last = lines.max(by: { $0.rect.maxY < $1.rect.maxY }) else { return nil }
        let gap = footer.frame.minY - last.rect.maxY
        // A callout or a code block has its own room under its last line, and
        // a title with no text yet the room its text will have.
        let own = last.isTitle ? titleRoom : 24
        return gap < MacTokens.space6 - 1 || gap > MacTokens.space6 + own + 1 ? "footer \(gap)pt under the last line, \(last), lines at \(lines.map(\.rect.maxY)), in \(text.debugDescription)" : nil
    }

    private var titleRoom: CGFloat {
        guard let title = MacMarkdownStyler.titleLine(text as NSString), title.length > 0 else { return 0 }
        return (view.textStorage?.attribute(.paragraphStyle, at: title.location, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
    }

    private func misplacedCaret() -> String? {
        let selection = view.selectedRange(), length = (text as NSString).length
        guard NSMaxRange(selection) <= length else { return "selection \(selection) past the end \(length)" }
        guard selection.length == 0 else { return nil }
        guard let rect = view.caretRect() else { return "no caret at \(selection.location)" }
        guard rect.minX.isFinite, rect.minY.isFinite else { return "caret rect not finite \(rect)" }
        // As tall as the text it stands in, or the body's on an empty line; a
        // code line's or a marker's face may be a little shorter.
        let body = session.styler.wordHeight
        let words = (wordHeight(at: selection.location) ?? wordHeight(at: selection.location - 1)).map { min(body, $0) } ?? body
        if rect.height < words * 0.85 - 1 { return "caret \(rect.height)pt high, its text is \(words)" }
        let left = view.textContainerOrigin.x, right = left + (view.textContainer?.size.width ?? view.bounds.width)
        if rect.minX < left - 1 || rect.maxX > right + 4 { return "caret x \(rect.minX) outside the text \(left)...\(right)" }
        return nil
    }

    /// How tall the letter at `index` stands; nil for a newline and for hidden Markdown.
    private func wordHeight(at index: Int) -> CGFloat? {
        guard let storage = view.textStorage, index >= 0, index < storage.length, (storage.string as NSString).character(at: index) != 10,
              let font = storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont, font.pointSize > 1 else { return nil }
        return font.ascender - font.descender + font.leading
    }

    func save() -> String {
        Self.wait(until: {
            session.flush()
            return session.saving == 0 && file == written
        }, for: 5)
        return file
    }

    private var file: String { Self.unseeded((try? vault.read(Self.path)) ?? "") }

    func reopen() { session.load(); Self.wait() }

    func close() {
        session.flush()
        Self.wait(until: { session.saving == 0 }, for: 5)
        page.window.contentView = NSView()
        session.stopWatching()
        try? FileManager.default.removeItem(at: root)
    }

    /// Lets the app run one turn, or until `isDone`.
    private static func wait(until isDone: () -> Bool = { true }, for seconds: TimeInterval = 2) {
        let deadline = Date().addingTimeInterval(seconds)
        repeat { RunLoop.main.run(until: Date()) } while !isDone() && Date() < deadline
    }
}
