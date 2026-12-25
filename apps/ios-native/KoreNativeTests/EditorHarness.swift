import XCTest
import SwiftUI
@testable import Kore_Native

/// A real note editor, hosted in a window the way a note page hosts it,
/// on a throwaway vault: the cases and the fuzz drive it as the keyboard
/// does (insertText, deleteBackward, the delegate's own Return and
/// Backspace handling) and read back its text, caret and file.
///
/// A case's text marks the caret with `|` and a selection with `[` `]`.
@MainActor
final class EditorHarness {
    let root: URL
    let vault: Vault
    let path: String
    let window: UIWindow
    let view: NoteTextView
    let coordinator: NoteEditor.Coordinator

    convenience init(_ marked: String = "", path: String = "notes/Case.md", page: Bool = false) {
        let (text, selection) = Self.parse(marked)
        self.init(raw: text, selection: selection, path: path, page: page)
    }

    /// A text taken as it is (its `|` and brackets are text), the caret at
    /// `selection`. Opened `at` a place in it, the note is only read: no caret.
    init(raw text: String, selection: NSRange, path: String = "notes/Case.md", page: Bool = false, at spot: NoteAnchor.Spot? = nil, chrome: NoteChromeModel = NoteChromeModel(), resolve: @escaping (String) -> NoteSummary? = { _ in nil }) {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-harness-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent((path as NSString).deletingLastPathComponent), withIntermediateDirectories: true)
        try? text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        vault = Vault(root: root)
        self.path = path
        // Folds are kept by path between launches: one left by another test
        // has every key style this whole note again.
        FoldMemory.write([], for: path)
        if let spot { IntentInbox.shared.anchor = NoteAnchor(path: path, spot: spot) }
        let editor = NoteEditor(path: path, vault: vault, folder: page ? "notes" : nil, backlinks: page ? [] : nil, chrome: chrome, resolve: resolve, onSaved: { _, _ in })
        let host = UIHostingController(rootView: editor)
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        guard let found = Self.find(in: host.view) else { fatalError("no editor view") }
        view = found
        coordinator = found.delegate as! NoteEditor.Coordinator
        Self.spin(0.05)
        guard spot == nil else { return }
        _ = view.becomeFirstResponder()
        view.selectedRange = selection
        Self.spin(0.02)
    }

    /// Gives the page its backlinks as the note's screen does once it has read
    /// them: set on the chrome alone, the editor takes its own back.
    func show(backlinks: [Backlink]) {
        (window.rootViewController as? UIHostingController<NoteEditor>)?.rootView.backlinks = backlinks
    }

    func tearDown() {
        coordinator.flush()
        window.isHidden = true
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Reading

    var text: String { view.textStorage.string }

    /// The text with the caret (or selection) marked.
    var marked: String {
        let s = NSMutableString(string: text)
        let sel = view.selectedRange
        if sel.length == 0 {
            s.insert("|", at: sel.location)
        } else {
            s.insert("]", at: NSMaxRange(sel))
            s.insert("[", at: sel.location)
        }
        return s as String
    }

    var file: String { (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "" }

    /// Every file in the vault but the note: conflict copies, moved blocks.
    var otherFiles: [String] {
        let all = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []
        return all.filter { $0 != path && $0.hasSuffix(".md") }
    }

    /// Another text in the same editor: what was typed is saved first, so no
    /// late save meets it.
    func open(_ text: String) throws {
        save()
        try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        reopen()
    }

    /// Saves now and waits for the write, and for the page to hear of it.
    func save() {
        coordinator.flush()
        let deadline = Date().addingTimeInterval(2)
        while file != NoteEditor.Coordinator.unseeded(text), Date() < deadline {
            Self.spin(0.01)
            coordinator.flush()
        }
        landed(by: deadline)
    }

    /// Waits for the write under way, if any, and for the page to hear how it
    /// went (a clash's prompt), a turn after the file has it: a busy Mac takes
    /// longer than any fixed pause.
    func landed(by deadline: Date = Date().addingTimeInterval(10)) {
        var heard = false
        let file = coordinator.vault.url(for: path)
        Task { @MainActor in _ = await NoteWrites.shared.settled(file); heard = true }
        while !heard, Date() < deadline { Self.spin(0.01) }
    }

    // MARK: Acting as the keyboard does

    /// The keyboard on screen asks the delegate, lets the run loop turn, then
    /// writes; one with real keys does both in one pass.
    var isOnScreen = false

    private func asks(_ range: NSRange, _ string: String) -> Bool {
        let isLeft = coordinator.textView(view, shouldChangeTextIn: range, replacementText: string)
        if isOnScreen { Self.spin(0) }
        return isLeft
    }

    /// The keyboard asks the delegate before each key (programmatic
    /// insertText does not), and inserts only when it agrees.
    func type(_ string: String) {
        for ch in string { key(String(ch)) }
    }

    func key(_ s: String) {
        if asks(view.selectedRange, s) {
            view.insertText(s)
        }
        Self.spin(0)
    }

    func ret() { key("\n") }

    /// The keyboard corrects the word before the caret: it asks the editor, then writes.
    func correct(to word: String) {
        let caret = view.selectedRange.location
        let start = (text as NSString).rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards, range: NSRange(location: 0, length: caret))
        let from = start.location == NSNotFound ? 0 : NSMaxRange(start), range = NSRange(location: from, length: caret - from)
        if asks(range, word),
           let first = view.position(from: view.beginningOfDocument, offset: from), let last = view.position(from: first, offset: range.length),
           let place = view.textRange(from: first, to: last) {
            view.replace(place, withText: word)
        }
        Self.spin(0)
    }

    func backspace(_ n: Int = 1) {
        for _ in 0..<n {
            var range = view.selectedRange
            if range.length == 0 {
                guard range.location > 0 else { continue }
                let ns = text as NSString
                range = ns.rangeOfComposedCharacterSequence(at: range.location - 1)
            }
            if asks(range, "") {
                view.deleteBackward()
            }
            Self.spin(0)
        }
    }

    /// The hardware Delete key, which takes what is after the caret.
    func forwardDelete() {
        var range = view.selectedRange
        if range.length == 0 {
            guard range.location < (text as NSString).length else { return }
            range = (text as NSString).rangeOfComposedCharacterSequence(at: range.location)
        }
        if coordinator.textView(view, shouldChangeTextIn: range, replacementText: "") {
            view.selectedRange = range
            view.deleteBackward()
        }
        Self.spin(0)
    }

    /// A tap or arrow placing the caret: the view tells its delegate.
    func select(_ range: NSRange) {
        view.selectedRange = range
        coordinator.textViewDidChangeSelection(view)
        Self.spin(0)
    }

    func caret(_ at: Int) { select(NSRange(location: at, length: 0)) }

    /// The hardware arrows: one grapheme left or right, or extend with shift.
    func left(shift: Bool = false) { arrow(-1, shift: shift) }
    func right(shift: Bool = false) { arrow(1, shift: shift) }
    private func arrow(_ dir: Int, shift: Bool) {
        let ns = text as NSString
        let sel = view.selectedRange
        let from = dir < 0 ? sel.location : NSMaxRange(sel)
        var to = from
        if dir < 0, from > 0 { to = ns.rangeOfComposedCharacterSequence(at: from - 1).location }
        if dir > 0, from < ns.length { to = NSMaxRange(ns.rangeOfComposedCharacterSequence(at: from)) }
        if shift {
            let anchor = dir < 0 ? NSMaxRange(sel) : sel.location
            select(NSRange(location: min(anchor, to), length: abs(anchor - to)))
        } else if sel.length > 0 {
            caret(dir < 0 ? sel.location : NSMaxRange(sel))
        } else {
            caret(to)
        }
    }

    /// The hardware Tab and Shift-Tab keys, as the key commands send them.
    func tab() { pressKey("\t", shift: false) }
    func shiftTab() { pressKey("\t", shift: true) }
    private func pressKey(_ input: String, shift: Bool) {
        let flags: UIKeyModifierFlags = shift ? .shift : []
        if let command = view.keyCommands?.first(where: { $0.input == input && $0.modifierFlags == flags }), let action = command.action {
            view.perform(action, with: command)
        } else {
            key(input)
        }
        Self.spin(0)
    }

    /// A shortcut or menu command (Bold, Heading 2, Indent, Toggle Done…).
    func command(_ c: NoteTextView.Command) { view.onCommand?(c); Self.spin(0) }
    /// A button on the format bar above the keyboard.
    func bar(_ a: FormatBar.Action) { coordinator.apply(a); Self.spin(0) }
    /// Paste plain text, as the Paste menu does.
    func paste(_ string: String) {
        UIPasteboard.general.string = string
        let before = text, selection = view.selectedRange
        view.paste(nil)
        // UIKit may deliver the pasteboard on a later turn.
        let deadline = Date().addingTimeInterval(1)
        while text == before, view.selectedRange == selection, !string.isEmpty, Date() < deadline { Self.spin(0.005) }
    }
    func cut() { view.cut(nil); Self.spin(0) }
    func copy() { view.copy(nil); Self.spin(0) }
    var pasteboard: String? { UIPasteboard.general.string }

    /// Another writer changed the file (a Shortcut, sync): the editor hears of it.
    func diskChange(_ newText: String) {
        try? newText.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        Self.spin(0.02)
    }

    /// The note opened again from its file.
    func reopen() { coordinator.load(); Self.spin(0.01) }

    /// The agents' marks on the page, top to bottom.
    var inkMarks: [AgentInkMark] {
        view.subviews.compactMap { $0 as? AgentInkMark }.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// The first line of each block that wears an agent's mark, in the note's order.
    var inkedLines: [String] {
        let whole = text as NSString
        return inkMarks.compactMap(\.block).map {
            whole.substring(with: whole.lineRange(for: NSRange(location: $0.range.location, length: 0))).trimmingCharacters(in: .newlines)
        }
    }

    /// The caret's rect as drawn, in the text view.
    var caretRect: CGRect {
        guard let p = view.selectedTextRange?.end else { return .null }
        return view.caretRect(for: p)
    }
    func undo() { view.undoManager?.undo(); Self.spin(0.01) }
    func redo() { view.undoManager?.redo(); Self.spin(0.01) }

    // MARK: Helpers

    static func parse(_ marked: String) -> (String, NSRange) {
        let s = NSMutableString(string: marked)
        if let open = Optional(s.range(of: "[")), open.location != NSNotFound,
           case let close = s.range(of: "]"), close.location != NSNotFound, close.location > open.location, s.range(of: "|").location == NSNotFound {
            s.deleteCharacters(in: close)
            s.deleteCharacters(in: open)
            return (s as String, NSRange(location: open.location, length: close.location - open.location - 1))
        }
        let caret = s.range(of: "|")
        guard caret.location != NSNotFound else { return (marked, NSRange(location: s.length, length: 0)) }
        s.deleteCharacters(in: caret)
        return (s as String, NSRange(location: caret.location, length: 0))
    }

    /// Waits until every line of the note has its style and its height.
    func fill(file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(30)
        while view.fill?.isFull == false, Date() < deadline { Self.spin(0.02) }
        XCTAssertEqual(view.fill?.isFull, true, "the note filled in", file: file, line: line)
        view.layoutIfNeeded()
    }

    static func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// The host app's scene, for a window that takes the keyboard. A suite can
    /// start before the freshly launched app has connected it (the first suite
    /// after a boot): wait for it.
    static func scene() throws -> UIWindowScene {
        let deadline = Date.now + 10
        while UIApplication.shared.connectedScenes.isEmpty, Date.now < deadline { spin(0.05) }
        return try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    }

    static func find(in view: UIView) -> NoteTextView? {
        if let v = view as? NoteTextView { return v }
        for sub in view.subviews { if let v = find(in: sub) { return v } }
        return nil
    }
}

/// A matrix row run on a real hosted editor: a starting text with the
/// caret marked, what the keyboard does, and the marked text that must
/// result. The row id is in every failure message.
struct EditorCase {
    let id: String
    let start: String
    let expect: String
    let act: @MainActor (EditorHarness) -> Void
    init(_ id: String, _ start: String, _ expect: String, _ act: @escaping @MainActor (EditorHarness) -> Void) {
        self.id = id; self.start = start; self.expect = expect; self.act = act
    }
}

@MainActor
func runCases(_ cases: [EditorCase], page: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
    for c in cases {
        let h = EditorHarness(c.start, page: page)
        c.act(h)
        XCTAssertEqual(h.marked, c.expect, "\(c.id): \(c.start.debugDescription) gave \(h.marked.debugDescription), want \(c.expect.debugDescription)", file: file, line: line)
        h.save()
        XCTAssertEqual(h.file, NoteEditor.Coordinator.unseeded(h.text), "\(c.id): the file is the text", file: file, line: line)
        h.tearDown()
    }
}

/// A finger's event: a bare `UIEvent` is of no kind, and the note answers
/// only to touches.
final class TouchEvent: UIEvent {
    override var type: UIEvent.EventType { .touches }
}
