import AppKit
import XCTest
@testable import Kore_Native

/// Words can reach an empty line without a key: pasted, dictated, dropped,
/// corrected. The editor writes there what keeps the lines around still
/// (BlockGaps), and AppKit may never keep an Undo step of its own beside that:
/// it would point past the end of the text. So Undo, all the way back, gives
/// the note as it was, and Redo what it became.
@MainActor final class EmptyLineUndoTests: XCTestCase {
    private var root: URL!
    private var editors: NoteEditors!
    private var session: EditorSession!
    private var view: MacNoteTextView!
    private var board: NSPasteboard!
    private var corrections = 0
    /// False puts a whole word in one step, as keys that arrive together are.
    private var eachKeyIsAStep = true

    /// Each has an empty line under a list, a quote or words: the note's last, or one in between.
    private static let notes = ["- one\n- two\n", "- one\n- two\n\n", "- one\n\n\n\nwords\n", "> quote\n\n\n- item\n", "words\n\n", "words\n\n\n---\n", "# Title\n\n"]

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("empty-line-undo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let vault = Vault(root: root)
        try "- one\n".write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        session = EditorSession(path: "Note.md", vault: vault)
        editors = NoteEditors([session])
        view = try XCTUnwrap(session.textView)
        view.isAutomaticSpellingCorrectionEnabled = true
        // A whole test runs inside one event, and a manager keeps one group for
        // an event: `step` stands for the event here.
        session.history.manager.groupsByEvent = false
        XCTAssertTrue(editors.window.makeFirstResponder(view))
        board = NSPasteboard(name: NSPasteboard.Name("kore.tests.\(UUID().uuidString)"))
    }

    override func tearDown() async throws {
        session.flush()
        editors.close()
        board.releaseGlobally()
        (session, view, editors) = (nil, nil, nil)
        try? FileManager.default.removeItem(at: root)
    }

    private enum Way: String, CaseIterable {
        case paste, pasteLines, dictate, compose, drop, correct, correctInPlace, checker, accent, oneLetter, letter, backspace, deleteWord, enter, bullets
    }

    private var length: Int { (view.string as NSString).length }

    private func take(_ way: Way) {
        let nowhere = NSRange(location: NSNotFound, length: 0)
        switch way {
        case .paste: put("pasted"); XCTAssertTrue(view.pasteAsKore(board))
        case .pasteLines: put("two\nlines"); XCTAssertTrue(view.pasteAsKore(board))
        case .dictate: view.insertText("Dictated words", replacementRange: nowhere)
        case .compose:
            view.setMarkedText("nih", selectedRange: NSRange(location: 3, length: 0), replacementRange: nowhere)
            view.insertText("composed", replacementRange: nowhere)
        // What a drop does once AppKit knows where.
        case .drop: put("dropped"); _ = view.readSelection(from: board, type: .string)
        // The three ways a correction can come: the input system's, over the
        // word; an edit of the text view's own; the spelling checker's result.
        case .correct: mistype { view.insertText("the", replacementRange: $0) }
        case .correctInPlace:
            mistype { word in
                guard view.shouldChangeText(in: word, replacementString: "the") else { return }
                view.textStorage?.replaceCharacters(in: word, with: "the")
                view.didChangeText()
            }
        case .checker: mistype(then: " ") { handOver(word: $0) }
        // The letter before the caret, held down; a word of one letter, corrected after the space.
        case .accent: mistype("te", as: "\u{e8}", over: 1) { view.insertText("\u{e8}", replacementRange: $0) }
        case .oneLetter: mistype("i", then: " ", as: "I", over: 1) { view.insertText("I", replacementRange: $0) }
        case .letter: view.insertText("x", replacementRange: nowhere)
        case .backspace: view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        case .deleteWord: view.doCommand(by: #selector(NSResponder.deleteWordBackward(_:)))
        case .enter: view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        case .bullets: XCTAssertTrue(session.run(.bullets))
        }
    }

    private func put(_ words: String) {
        board.clearContents()
        board.setString(words, forType: .string)
    }

    /// Types `word`, then `end` (a checker leaves the word at the caret
    /// alone), and corrects its last `count` letters to `right`.
    private func mistype(_ word: String = "teh", then end: String = "", as right: String = "the", over count: Int = 3, _ correct: (NSRange) -> Void) {
        for letter in word + end {
            view.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0))
            if eachKeyIsAStep { nextStep() }
        }
        let place = NSRange(location: view.selectedRange().location - count - (end as NSString).length, length: count)
        guard place.location >= 0, (view.string as NSString).substring(with: place) == String(word.suffix(count)) else { return XCTFail("no word typed: \(view.string.debugDescription)") }
        correct(place)
        if (view.string as NSString).substring(with: place) == right { corrections += 1 }
    }

    /// Each key reaches the app as an event of its own.
    private func nextStep() {
        session.history.manager.endUndoGrouping()
        session.history.manager.beginUndoGrouping()
    }

    private func handOver(word: NSRange) {
        view.handleTextCheckingResults(
            [NSTextCheckingResult.correctionCheckingResult(range: word, replacementString: "the")],
            forRange: word, types: NSTextCheckingResult.CheckingType.correction.rawValue,
            options: [:], orthography: NSOrthography(dominantScript: "Latn", languageMap: ["Latn": ["en"]]), wordCount: 1)
    }

    /// The note `text` with the caret at `caret`, its Undo empty.
    private func open(_ text: String, caret: Int) {
        view.string = text
        view.setSelectedRange(NSRange(location: min(caret, length), length: 0))
        session.history.clear()
    }

    /// Takes `ways` one after the other, each a step, then goes back and forth.
    private func check(_ ways: [Way], on note: String, caret: Int) {
        open(note, caret: caret)
        let manager = session.history.manager, original = view.string
        let story = "\(ways.map(\.rawValue)) at \(caret) of \(note.debugDescription)"
        // An exception ends the run with no message of ours: this line says where.
        print("[empty line undo] \(story)")
        for way in ways {
            manager.beginUndoGrouping()
            take(way)
            manager.endUndoGrouping()
        }
        let written = view.string
        for pass in 1...2 {
            while manager.canUndo { manager.undo() }
            XCTAssertEqual(view.string, original, "undone, pass \(pass): \(story)")
            while manager.canRedo { manager.redo() }
            XCTAssertEqual(view.string, written, "redone, pass \(pass): \(story)")
        }
    }

    /// The empty lines of `note`, by their caret, the last one included.
    private func emptyLines(_ note: String) -> [Int] {
        let text = note as NSString
        return (0...text.length).filter { ($0 == 0 || text.character(at: $0 - 1) == 10) && ($0 == text.length || text.character(at: $0) == 10) }
    }

    func testEachWayInIsUndoneAlone() {
        for note in Self.notes {
            for caret in emptyLines(note) {
                for way in Way.allCases { check([way], on: note, caret: caret) }
            }
        }
    }

    /// The list shortcut on an empty line keeps the words under it apart, and
    /// pressed again gives the line back.
    func testAListShortcutOnAnEmptyLineLeavesTheWordsUnderIt() {
        for (note, made) in [("a\n\n\nwords\n", "a\n\n- \n\nwords\n"), ("a\n\n\n\nwords\n", "a\n\n- \n\n\nwords\n"), ("a\n\n\n- b\n", "a\n\n- \n- b\n")] {
            for (wanted, caret) in [(made, 5), (note, 3)] {
                if caret == 5 { open(note, caret: 3) }
                XCTAssertTrue(session.run(.bullets))
                XCTAssertEqual(view.string, wanted)
                XCTAssertEqual(view.selectedRange(), NSRange(location: caret, length: 0))
            }
        }
    }

    /// The input system's correction and the text view's own always take; the
    /// checker's is the system's to refuse, so its count is only printed.
    func testACorrectionIsUndoneAndRedone() {
        for isApart in [true, false] {
            eachKeyIsAStep = isApart
            for way in [Way.correct, .correctInPlace, .accent, .oneLetter, .checker] {
                corrections = 0
                var tried = 0
                for note in Self.notes {
                    for caret in emptyLines(note) {
                        check([way], on: note, caret: caret)
                        check([way, .letter, .backspace, way], on: note, caret: caret)
                        tried += 3
                    }
                }
                print("[empty line undo] \(way.rawValue), \(isApart ? "a step for each key" : "one step"): \(corrections) corrections of \(tried)")
                if way != .checker { XCTAssertEqual(corrections, tried, way.rawValue) }
            }
        }
    }

    /// A typing rule writes over the letters just typed (`1. ` makes a number
    /// of a bullet, `1/2 ` a ½): Undo goes on back past them. Real key events:
    /// AppKit lost those letters only when they came as keys, after a Tab.
    func testWhatATypingRuleWritesOverIsUndoneToo() async throws {
        let manager = session.history.manager, note = "- Tide\n\nEnd"
        // A window never shown has no number for a key event to name.
        editors.window.makeKeyAndOrderFront(nil)
        for isApart in [true, false] {
            // In the app a group opens with the first change and ends with its key.
            manager.groupsByEvent = isApart
            for (typed, line) in [("1. 1", "1. 1"), ("[] 1", "- [ ] 1"), ("1/2 1", "- ½ 1")] {
                for (keys, indent) in [("\r", ""), ("\r\t", "  ")] {
                    open(note, caret: 6)
                    if !isApart { manager.beginUndoGrouping() }
                    for key in keys + typed {
                        try LiveWindow.type(String(key), in: editors.window)
                        try await LiveWindow.live(0.05)
                        if isApart, manager.groupingLevel > 0 { manager.endUndoGrouping() }
                    }
                    if !isApart { manager.endUndoGrouping() }
                    let written = "- Tide\n\(indent)\(line)\n\nEnd", story = "\((keys + typed).debugDescription), \(isApart ? "a step for each key" : "one step")"
                    XCTAssertEqual(view.string, written, story)
                    while manager.canUndo { manager.undo() }
                    XCTAssertEqual(view.string, note, "undone: \(story)")
                    while manager.canRedo { manager.redo() }
                    XCTAssertEqual(view.string, written, "redone: \(story)")
                }
            }
        }
    }

    /// Pasted or typed, the same words on an empty line leave the same note.
    func testPastedWordsLandAsTypedOnes() {
        for note in Self.notes {
            for caret in emptyLines(note) {
                let landed = [Way.paste, .letter].map { way in
                    open(note, caret: caret)
                    session.history.manager.beginUndoGrouping()
                    take(way)
                    session.history.manager.endUndoGrouping()
                    return view.string.replacingOccurrences(of: "pasted", with: "x")
                }
                XCTAssertEqual(landed[0], landed[1], "at \(caret) of \(note.debugDescription)")
            }
        }
    }

    /// ⌘B on an empty line, then a word: under a list a break goes in first,
    /// and the caret still stands between the marks.
    func testAMarkOnAnEmptyLineTakesTheWordTypedNext() {
        for note in Self.notes {
            for caret in emptyLines(note) {
                open(note, caret: caret)
                session.history.manager.beginUndoGrouping()
                view.mark(.bold)
                view.insertText("word", replacementRange: NSRange(location: NSNotFound, length: 0))
                session.history.manager.endUndoGrouping()
                XCTAssertTrue(view.string.contains("**word**"), "\(view.string.debugDescription) at \(caret) of \(note.debugDescription)")
            }
        }
    }

    /// Six at a time, by chance; the same ones on every machine.
    func testAnyMixIsUndone() {
        var rng = SeededGenerator(state: 2_193_580)
        for _ in 0..<300 {
            let note = Self.notes.randomElement(using: &rng)!
            let caret = emptyLines(note).randomElement(using: &rng)!
            check((0..<6).map { _ in Way.allCases.randomElement(using: &rng)! }, on: note, caret: caret)
        }
    }

    /// SplitMix64: the same seed, the same choices.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }
}
