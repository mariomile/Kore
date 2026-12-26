import XCTest

/// A real, hosted note editor that `EditorFuzz` drives as the keyboard does.
@MainActor
protocol FuzzedEditor: AnyObject {
    var text: String { get }
    /// The text as the note's file holds it: the bullet an empty note opens on is never written.
    var written: String { get }
    /// The text with the caret, or the ends of a selection, marked.
    var marked: String { get }

    /// The keys, one character at a time.
    func type(_ string: String)
    func ret()
    func backspace(_ times: Int)
    func select(_ range: NSRange)
    func tab()
    func shiftTab()
    func toggleTask()
    func checklist()
    func bullets()
    func numbers()
    func heading(_ level: Int)
    func bold()
    func paste(_ string: String)
    func cut()
    /// Types `/query` and picks what the menu finds first, if it opened.
    func slash(_ query: String)
    func moveBlock(up: Bool)
    var canUndo: Bool { get }
    func undo()
    func redo()

    /// What is wrong with the caret where it stands now, if anything.
    func caretFault() -> String?
    /// What is wrong with what stands under the text, if anything: it never
    /// covers the last line, and no gap opens over it.
    func footerFault() -> String?
    /// Saves, waits for the write, and reads the file.
    func save() -> String
    /// The note read again from its file.
    func reopen()
    func close()
}

/// Random edit sequences on fixture notes, the same for both apps. After
/// every step the caret is a full line high inside the text, and what is under
/// the text stands right there. After every sequence: the saved file is the
/// text, the text survives a reopen byte for byte, and undoing everything
/// gives back the original exactly.
///
/// Reproducible: a failure prints its seed; `KORE_FUZZ_SEED=<n>` replays that
/// sequence alone, `KORE_FUZZ_SEQUENCES` sets how many run, `KORE_FUZZ_STEPS`
/// how long each is.
@MainActor
struct EditorFuzz {
    /// SplitMix64: the same seed, the same sequence, on every machine.
    struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
        mutating func int(_ bound: Int) -> Int { bound <= 0 ? 0 : Int(next() % UInt64(bound)) }
        mutating func pick<T>(_ choices: [T]) -> T { choices[int(choices.count)] }
    }

    static let fixtures: [String] = [
        "",
        "x",
        "## Meetings\n- 10:00 Atlas review meeting\n- ggghh\n\n",
        "# Plan\n\nIntro with **bold**, *italic*, `code` and a [[Project Atlas|link]].\n\n- one\n  - nested\n    - deeper\n- [ ] task\n- [x] done\n1. first\n2. second\n\n> quote line\n\n> [!note] Callout\n> body\n\n```\nlet x = 1\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n",
        "---\ntitle: Note\ntags:\n  - one\n---\nBody after frontmatter\n",
        "Emoji 😀 family 👨‍👩‍👧 accent é café\nعربى עברית 中文 日本語\n",
        "\t- tab item\n\t\t- tab nested\n* star\n+ plus\n",
        "No trailing newline at the end",
    ]

    static let words = ["a", "word", "Kore", "😀", "👨‍👩‍👧", "é", "عربى", "中文", "**b**", "[[", "]]", "`", "#", "- ", "- [ ] ", "1. ", "> ", "\t", "  ", "https://example.com/(x)"]

    static let picks = ["heading 1", "todo", "bullet", "numbered", "quote", "code", "table", "warning", "divider", "embed", "link", "today"]

    enum Op: CaseIterable {
        case type, ret, backspace, move, selectType, selectDelete, tab, shiftTab, toggle, checklist, bullets, numbers, heading, bold, paste, cut, undo, redo, moveUp, moveDown, slash
        static let edits = allCases.filter { $0 != .undo && $0 != .redo }
    }

    private static let stopAfter = 20
    /// Opens a fixture in an editor of the app under test.
    let open: (String) throws -> any FuzzedEditor
    private let steps = Self.setting("KORE_FUZZ_STEPS") ?? 25

    init(open: @escaping (String) throws -> any FuzzedEditor) { self.open = open }

    static func setting(_ name: String) -> Int? { ProcessInfo.processInfo.environment[name].flatMap { Int($0) } }

    /// Runs the sequences numbered `numbers`, or the one `KORE_FUZZ_SEED` names.
    func run(_ numbers: Range<Int>) throws {
        let only = Self.setting("KORE_FUZZ_SEED").map { [(0, UInt64($0))] }
        var failures = 0
        for (number, seed) in only ?? numbers.map({ ($0, UInt64($0) &* 7919 &+ 17) }) {
            // An exception ends the run with no message of ours: the last seed printed is the one it stopped on.
            print("fuzz sequence \(number) seed \(seed)")
            guard let fault = try autoreleasepool(invoking: { try play(seed) }) else { continue }
            let failure = "seed \(seed) (sequence \(number)) \(fault)"
            // Unbuffered, before XCTFail: recording a failure can crash the process and lose its message.
            FileHandle.standardError.write(Data("fuzz failure \(failure)\n".utf8))
            XCTFail(failure)
            failures += 1
            if failures >= Self.stopAfter { break }
        }
    }

    /// A sequence's editor, before its first step.
    private func start(_ seed: UInt64) throws -> (editor: any FuzzedEditor, original: String, rng: Rng) {
        var rng = Rng(state: seed)
        let original = rng.pick(Self.fixtures)
        let editor = try open(original)
        editor.select(NSRange(location: rng.int((original as NSString).length + 1), length: 0))
        return (editor, original, rng)
    }

    /// Plays a sequence whole; what went wrong, if anything did.
    private func play(_ seed: UInt64) throws -> String? {
        let (editor, original, started) = try start(seed)
        var rng = started
        defer { editor.close() }
        var log: [String] = []
        func told(_ fault: String) -> String { "fixture \(original.debugDescription): \(fault)\nsteps: \(log.joined(separator: ", "))" }
        for _ in 0..<steps {
            let before = editor.marked
            log.append(Self.apply(rng.pick(Op.allCases), to: editor, rng: &rng))
            if let fault = editor.caretFault() ?? editor.footerFault() { return told("after \(log.last ?? "") on \(before.debugDescription): \(fault)") }
        }
        let file = editor.save(), written = editor.written
        if file != written { return told("file \(file.debugDescription) is not the text \(written.debugDescription)") }
        editor.reopen()
        if editor.written != written { return told("reopen changed \(written.debugDescription) into \(editor.written.debugDescription)") }
        // A reopen clears the history, so this runs on a fresh editor.
        guard let undone = try undoAll(seed, steps: steps) else { return nil }
        let leak = try firstLeak(seed)
        return told("undo all gave \(undone.debugDescription), \(leak)")
    }

    /// Replays a sequence's first `count` edits (no undo or redo) on a fresh
    /// editor and undoes everything: the text, when it is not the original.
    private func undoAll(_ seed: UInt64, steps count: Int) throws -> String? {
        let (editor, original, started) = try start(seed)
        var rng = started
        defer { editor.close() }
        for _ in 0..<count { _ = Self.apply(rng.pick(Op.edits), to: editor, rng: &rng) }
        var left = 2000
        while editor.canUndo, left > 0 { editor.undo(); left -= 1 }
        return editor.written == original ? nil : editor.written
    }

    /// The first step whose undo leaks.
    private func firstLeak(_ seed: UInt64) throws -> String {
        guard let count = try (1...steps).first(where: { try undoAll(seed, steps: $0) != nil }) else { return "but no shorter run leaks" }
        let (editor, _, started) = try start(seed)
        var rng = started
        defer { editor.close() }
        var before = "", step = "", log: [String] = []
        for _ in 0..<count {
            before = editor.marked
            step = Self.apply(rng.pick(Op.edits), to: editor, rng: &rng)
            log.append(step)
        }
        return "first at step \(count), \(step) on \(before.debugDescription) gave \(editor.marked.debugDescription); its edits: \(log.joined(separator: ", "))"
    }

    /// Carries `operation` out and says what it did.
    private static func apply(_ operation: Op, to editor: any FuzzedEditor, rng: inout Rng) -> String {
        let length = (editor.text as NSString).length
        func place(_ rng: inout Rng) -> Int { boundary(editor.text, rng.int(length + 1)) }
        func selectSome(_ rng: inout Rng) -> NSRange {
            let one = place(&rng), other = place(&rng)
            let range = NSRange(location: min(one, other), length: abs(one - other))
            editor.select(range)
            return range
        }
        switch operation {
        case .type:
            let word = rng.pick(words)
            editor.type(word)
            return "type \(word.debugDescription)"
        case .ret: editor.ret(); return "return"
        case .backspace:
            let times = 1 + rng.int(3)
            editor.backspace(times)
            return "backspace \(times)"
        case .move:
            let at = place(&rng)
            editor.select(NSRange(location: at, length: 0))
            return "caret \(at)"
        case .selectType:
            let range = selectSome(&rng), word = rng.pick(words)
            editor.type(word)
            return "select \(range) type \(word.debugDescription)"
        case .selectDelete:
            let range = selectSome(&rng)
            editor.backspace(1)
            return "select \(range) backspace"
        case .tab: editor.tab(); return "tab"
        case .shiftTab: editor.shiftTab(); return "shift-tab"
        case .toggle: editor.toggleTask(); return "toggle done"
        case .checklist: editor.checklist(); return "checklist"
        case .bullets: editor.bullets(); return "bullets"
        case .numbers: editor.numbers(); return "numbers"
        case .heading:
            let level = rng.int(4)
            editor.heading(level)
            return "heading \(level)"
        case .bold:
            let range = selectSome(&rng)
            editor.bold()
            return "bold \(range)"
        case .paste:
            let pasted = rng.pick(["pasted", "two\nlines", "- item\n- item2", "https://example.com", "😀"])
            editor.paste(pasted)
            return "paste \(pasted.debugDescription)"
        case .cut:
            let range = selectSome(&rng)
            editor.cut()
            return "cut \(range)"
        case .undo: editor.undo(); return "undo"
        case .redo: editor.redo(); return "redo"
        case .moveUp: editor.moveBlock(up: true); return "move up"
        case .moveDown: editor.moveBlock(up: false); return "move down"
        case .slash:
            let query = rng.pick(picks), isAfterSpace = rng.int(2) == 0
            if isAfterSpace { editor.type(" ") }
            editor.slash(query)
            return "\(isAfterSpace ? "space, " : "")slash \(query)"
        }
    }

    /// The nearest grapheme boundary at or before `at`: a tap or a click never
    /// lands inside a composed character.
    private static func boundary(_ text: String, _ at: Int) -> Int {
        let text = text as NSString
        guard at > 0, at < text.length else { return max(0, min(at, text.length)) }
        return text.rangeOfComposedCharacterSequence(at: at).location
    }
}
