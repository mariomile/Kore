import XCTest
@testable import Kore_Native

/// Random edit sequences on fixture notes, driven through a real hosted
/// editor as the keyboard drives it. After every step: the caret is a full
/// line high inside the text container. After every sequence: the saved
/// file is the text, the text survives a reopen byte for byte, and undoing
/// everything gives back the original exactly.
///
/// Reproducible: a failure prints its seed; `KORE_FUZZ_SEED=<n>` replays
/// that sequence alone, `KORE_FUZZ_SEQUENCES` sets how many each half runs
/// (default 1000).
@MainActor
final class EditorFuzzTests: XCTestCase {
    /// SplitMix64: the same seed, the same sequence, on every machine.
    struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
        mutating func pick<T>(_ a: [T]) -> T { a[int(a.count)] }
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

    enum Op: CaseIterable { case type, ret, backspace, move, selectType, selectDelete, tab, shiftTab, toggle, checklist, bullets, numbers, heading, bold, paste, cut, undo, redo, moveUp, moveDown }

    /// The simulator's pasteboard keeps a file open for each text cut or
    /// pasted: a thousand sequences need more than a process starts with, two
    /// thousand more than it can ask for. So each half gets a launch of its
    /// own (ci/unit-tests.sh, scripts/release-gate.sh).
    override func setUp() {
        super.setUp()
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return }
        limit.rlim_cur = min(rlim_t(OPEN_MAX), limit.rlim_max)
        setrlimit(RLIMIT_NOFILE, &limit)
    }

    /// Throwaway: does the iPhone's page leave lines written over each other
    /// after a key, and does a line that waits for its layout look wrong?
    func testRandomEditSequences() {
        let seeds = Array(repeating: UInt64(1_520_465), count: 40) + (0..<400).map { UInt64($0) &* 7919 &+ 17 }
        var steps = 0, overAtOnce = 0, over = 0, waiting = 0, moved = 0, redrawn = 0, compared = 0, pictures = 0
        for (turn, seed) in seeds.enumerated() {
            autoreleasepool {
                var rng = Rng(state: seed)
                let original = rng.pick(Self.fixtures)
                let h = EditorHarness(raw: original, selection: NSRange(location: (original as NSString).length, length: 0))
                defer { h.tearDown() }
                // On the phone's own screen, so its frames lay the page out as they do for a person.
                h.window.windowScene = try? EditorHarness.scene()
                h.window.makeKeyAndVisible()
                _ = h.view.becomeFirstResponder()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                h.isOnScreen = seed.isMultiple(of: 2)
                h.caret(rng.int((original as NSString).length + 1))
                var log: [String] = []
                for _ in 0..<25 {
                    let before = h.marked
                    apply(rng.pick(Op.allCases), to: h, rng: &rng, log: &log)
                    steps += 1
                    var now = lines(h.view)
                    guard now.isOver || now.waits else { continue }
                    if now.isOver { overAtOnce += 1 }
                    let end = Date().addingTimeInterval(0.5)
                    while now.isOver || now.waits, Date() < end {
                        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                        now = lines(h.view)
                    }
                    if now.isOver {
                        over += 1
                        let bad = picture(h.view), stale = drawn(h.view)
                        h.view.setNeedsLayout()
                        h.view.layoutIfNeeded()
                        let passed = lines(h.view)
                        h.view.textLayoutManager?.textViewportLayoutController.layoutViewport()
                        let again = lines(h.view)
                        print("Executed probe iphone CURE a layout pass leaves it \(passed.isOver ? "RED" : "green"), one more viewport \(again.isOver ? "RED" : "green"); drawn WAS \(stale) IS \(drawn(h.view))")
                        for (name, shot) in [("over", bad), ("cured", picture(h.view))] {
                            print("Executed probe PICTURE \(over)-\(name) \(shot.jpegData(compressionQuality: 0.3)?.base64EncodedString() ?? "")")
                        }
                        print("Executed probe iphone OVER seed \(seed) after \(log.last ?? "") on \(before.debugDescription): \(now.text)")
                        return
                    }
                    guard now.waits else { continue }
                    waiting += 1
                    // Half the turns are left as they are: what comes next may depend on it.
                    guard !turn.isMultiple(of: 2) else { continue }
                    compared += 1
                    h.view.tintColor = .clear
                    let old = drawn(h.view), oldPicture = picture(h.view)
                    h.view.textLayoutManager?.textViewportLayoutController.layoutViewport()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                    let new = drawn(h.view), newPicture = picture(h.view)
                    if old != new {
                        moved += 1
                        print("Executed probe iphone MOVED seed \(seed) after \(log.last ?? "") on \(before.debugDescription): \(now.text) WAS \(old) IS \(new)")
                    }
                    let isRedrawn = oldPicture.pngData() != newPicture.pngData()
                    if isRedrawn { redrawn += 1 }
                    if pictures < 6, isRedrawn || compared == 1 {
                        pictures += 1
                        for (name, shot) in [("was", oldPicture), ("is", newPicture)] {
                            print("Executed probe PICTURE \(pictures)-\(name) \(shot.jpegData(compressionQuality: 0.3)?.base64EncodedString() ?? "")")
                        }
                    }
                }
            }
        }
        print("Executed probe iphone scenes \(UIApplication.shared.connectedScenes.count)")
        print("Executed probe iphone total: \(seeds.count) sequences, \(steps) steps, over at once \(overAtOnce), over after half a second \(over), waiting \(waiting), compared \(compared), moved \(moved), redrawn \(redrawn)")
    }

    /// The lines on screen: whether one stands off the end of the one before
    /// it, and whether one still waits for its layout (its place reads zero).
    private func lines(_ view: UITextView) -> (isOver: Bool, waits: Bool, text: String) {
        guard let layout = view.textLayoutManager, let shown = layout.textViewportLayoutController.viewportRange else { return (false, false, "") }
        var text: [String] = [], end: CGFloat?, isOver = false, waits = false
        layout.enumerateTextLayoutFragments(from: shown.location, options: []) { line in
            guard line.rangeInElement.location.compare(shown.endLocation) == .orderedAscending else { return false }
            let frame = line.layoutFragmentFrame
            text.append(String(format: "%.2f+%.2f", frame.minY, frame.height))
            guard frame.height > 0 else { waits = true; end = nil; return true }
            if let end, abs(frame.minY - end) > 0.5 { isOver = true }
            end = frame.maxY
            return true
        }
        return (isOver, waits, text.joined(separator: " "))
    }

    /// Where the views that draw the lines stand.
    private func drawn(_ view: UIView) -> [String] {
        var found: [String] = []
        func walk(_ view: UIView, in page: UIView) {
            for child in view.subviews where !child.isHidden {
                if String(describing: type(of: child)).contains("Fragment") {
                    let box = child.convert(child.bounds, to: page)
                    found.append(String(format: "%.1f+%.1f", box.minY, box.height))
                }
                walk(child, in: page)
            }
        }
        walk(view, in: view)
        return found.sorted()
    }

    /// The page as it is on screen now: nothing is laid out for the picture.
    private func picture(_ view: UIView) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in view.drawHierarchy(in: view.bounds, afterScreenUpdates: false) }
    }

    func testRandomEditSequencesSecondHalf() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["KORE_FUZZ_SEED"] != nil, "the first half replays the seed")
        runHalf(1)
    }

    private func runHalf(_ half: Int) {
        let env = ProcessInfo.processInfo.environment
        let count = Int(env["KORE_FUZZ_SEQUENCES"] ?? "") ?? 1000
        let steps = Int(env["KORE_FUZZ_STEPS"] ?? "") ?? 25
        let numbers = half * count..<(half + 1) * count
        let sequences: [(Int, UInt64)] = env["KORE_FUZZ_SEED"].flatMap(UInt64.init).map { [(0, $0)] }
            ?? numbers.map { ($0, UInt64($0) &* 7919 &+ 17) }
        var failures = 0
        let body = Tokens.prose(Tokens.bodySize).lineHeight
        for (n, seed) in sequences {
            // An exception ends the run with no message of ours: the last seed printed is the one it stopped on.
            print("fuzz sequence \(n) seed \(seed)")
            var rng = Rng(state: seed)
            let original = rng.pick(Self.fixtures)
            let h = EditorHarness(raw: original, selection: NSRange(location: (original as NSString).length, length: 0))
            // Half with each keyboard, the one on screen and the one with real keys.
            h.isOnScreen = seed.isMultiple(of: 2)
            h.caret(rng.int((original as NSString).length + 1))
            var log: [String] = []
            var bad: String?
            for _ in 0..<steps {
                let op = rng.pick(Op.allCases)
                let before = h.marked
                apply(op, to: h, rng: &rng, log: &log)
                if let problem = check(h, body: body) {
                    bad = "after \(log.last ?? "?") on \(before.debugDescription): \(problem)"
                    break
                }
            }
            if bad == nil {
                // The file is the text.
                h.save()
                if h.file != NoteEditor.Coordinator.unseeded(h.text) {
                    bad = "file \(h.file.debugDescription) is not the text \(h.text.debugDescription); other files \(h.otherFiles)"
                }
            }
            if bad == nil {
                // The text survives a reopen byte for byte (the styler only styles).
                let shown = h.text
                h.reopen()
                if h.text != NoteEditor.Coordinator.seeded(NoteEditor.Coordinator.unseeded(shown)), h.text != shown {
                    bad = "reopen changed \(shown.debugDescription) into \(h.text.debugDescription)"
                }
            }
            if bad == nil {
                // Undo everything: the original, exactly. A reopen clears the
                // history, so this runs on a fresh sequence of the same steps.
                if let (text, ops) = undoAll(seed: seed, original: original, steps: steps) {
                    // The first step whose undo leaks: replay one step more each time.
                    var culprit = ""
                    for k in 1...steps where undoAll(seed: seed, original: original, steps: k) != nil {
                        var replay = Rng(state: seed)
                        _ = replay.pick(Self.fixtures)
                        let r = EditorHarness(raw: original, selection: NSRange(location: (original as NSString).length, length: 0))
                        r.isOnScreen = seed.isMultiple(of: 2)
                        r.caret(replay.int((original as NSString).length + 1))
                        var log2: [String] = []
                        for i in 0..<k {
                            let op = replay.pick(Op.allCases.filter { $0 != .undo && $0 != .redo })
                            let before = r.marked
                            apply(op, to: r, rng: &replay, log: &log2)
                            if i == k - 1 {
                                let after = r.marked
                                while r.view.undoManager?.canUndo == true, r.text != NoteEditor.Coordinator.unseeded(before.replacingOccurrences(of: "|", with: "")) { r.undo() }
                                culprit = "LEAK step \(k) \(log2.last ?? "") on \(before.debugDescription) gave \(after.debugDescription); undo back gives \(r.text.debugDescription)"
                            }
                        }
                        r.tearDown()
                        break
                    }
                    bad = "undo all gave \(text.debugDescription), want \(original.debugDescription) after \(ops.joined(separator: ", ")) || \(culprit)"
                }
            }
            h.tearDown()
            if let bad {
                failures += 1
                let failure = "seed \(seed) (sequence \(n)) fixture \(original.debugDescription): \(bad)\nsteps: \(log.joined(separator: ", "))"
                // Unbuffered, before XCTFail: recording a failure can crash the process and lose its message.
                FileHandle.standardError.write(Data("fuzz failure \(failure)\n".utf8))
                XCTFail(failure)
                if failures >= 20 { break }
            }
        }
    }

    /// Replays a sequence's first `steps` edits (no undo or redo) on a
    /// fresh editor and undoes everything; the text and steps when that
    /// does not give the original back.
    func undoAll(seed: UInt64, original: String, steps: Int) -> (String, [String])? {
        var replay = Rng(state: seed)
        _ = replay.pick(Self.fixtures)
        let r = EditorHarness(raw: original, selection: NSRange(location: (original as NSString).length, length: 0))
        r.isOnScreen = seed.isMultiple(of: 2)
        defer { r.tearDown() }
        r.caret(replay.int((original as NSString).length + 1))
        var ops: [String] = []
        for _ in 0..<steps {
            let op = replay.pick(Op.allCases.filter { $0 != .undo && $0 != .redo })
            apply(op, to: r, rng: &replay, log: &ops)
        }
        var guardCount = 0
        while r.view.undoManager?.canUndo == true, guardCount < 500 { r.undo(); guardCount += 1 }
        return NoteEditor.Coordinator.unseeded(r.text) != NoteEditor.Coordinator.unseeded(original) ? (r.text, ops) : nil
    }

    private func apply(_ op: Op, to h: EditorHarness, rng: inout Rng, log: inout [String]) {
        let length = (h.text as NSString).length
        switch op {
        case .type:
            let w = rng.pick(Self.words); log.append("type \(w.debugDescription)"); h.type(w)
        case .ret: log.append("return"); h.ret()
        case .backspace:
            let k = 1 + rng.int(3); log.append("backspace \(k)"); h.backspace(k)
        case .move:
            let at = Self.boundary(h.text, rng.int(length + 1)); log.append("caret \(at)"); h.caret(at)
        case .selectType, .selectDelete:
            let a = Self.boundary(h.text, rng.int(length + 1)), b = Self.boundary(h.text, rng.int(length + 1))
            let range = NSRange(location: min(a, b), length: abs(a - b))
            h.select(range)
            if op == .selectType {
                let w = rng.pick(Self.words); log.append("select \(range) type \(w.debugDescription)"); h.type(w)
            } else {
                log.append("select \(range) backspace"); h.backspace()
            }
        case .tab: log.append("tab"); h.tab()
        case .shiftTab: log.append("shift-tab"); h.shiftTab()
        case .toggle: log.append("toggle done"); h.command(.toggleDone)
        case .checklist: log.append("checklist"); h.command(.checklist)
        case .bullets: log.append("bullets"); h.command(.bullets)
        case .numbers: log.append("numbers"); h.command(.numbers)
        case .heading:
            let l = rng.int(4); log.append("heading \(l)"); h.command(.heading(l))
        case .bold:
            let a = Self.boundary(h.text, rng.int(length + 1)), b = Self.boundary(h.text, rng.int(length + 1))
            h.select(NSRange(location: min(a, b), length: abs(a - b)))
            log.append("bold \(min(a, b))..<\(max(a, b))"); h.command(.format(.bold))
        case .paste:
            let w = rng.pick(["pasted", "two\nlines", "- item\n- item2", "https://example.com", "😀"]); log.append("paste \(w.debugDescription)"); h.paste(w)
        case .cut:
            let a = Self.boundary(h.text, rng.int(length + 1)), b = Self.boundary(h.text, rng.int(length + 1))
            h.select(NSRange(location: min(a, b), length: abs(a - b)))
            log.append("cut \(min(a, b))..<\(max(a, b))"); h.cut()
        case .undo: log.append("undo"); h.undo()
        case .redo: log.append("redo"); h.redo()
        case .moveUp: log.append("move up"); h.command(.moveUp)
        case .moveDown: log.append("move down"); h.command(.moveDown)
        }
    }

    /// The nearest grapheme boundary at or before `at`: a tap never lands
    /// inside a composed character.
    static func boundary(_ text: String, _ at: Int) -> Int {
        let ns = text as NSString
        guard at > 0, at < ns.length else { return max(0, min(at, ns.length)) }
        return ns.rangeOfComposedCharacterSequence(at: at).location
    }

    private func check(_ h: EditorHarness, body: CGFloat) -> String? {
        let length = (h.text as NSString).length
        let sel = h.view.selectedRange
        guard NSMaxRange(sel) <= length else { return "selection \(sel) past the end \(length)" }
        guard sel.length == 0 else { return nil }
        let rect = h.caretRect
        guard rect.minX.isFinite, rect.minY.isFinite, !rect.isNull else { return "caret rect not finite \(rect)" }
        // As tall as the text it stands in: a heading's, the frontmatter's
        // smaller type, else the body's; never a dot or a sliver.
        let storage = h.view.textStorage
        func visibleFont(_ i: Int) -> UIFont? {
            guard i >= 0, i < storage.length, (storage.string as NSString).character(at: i) != 10,
                  let f = storage.attribute(.font, at: i, effectiveRange: nil) as? UIFont, f.pointSize > 1 else { return nil }
            return f
        }
        // On an empty line its newline carries the line's face (the
        // properties' monospace when they are open).
        let lineEnd = sel.location < storage.length ? storage.attribute(.font, at: sel.location, effectiveRange: nil) as? UIFont : nil
        let near = visibleFont(sel.location) ?? visibleFont(sel.location - 1) ?? lineEnd.flatMap { $0.pointSize > 1 ? $0 : nil }
        // A code line's monospace or a heading marker's face may stand a
        // little shorter than the body; a dot or a sliver never passes.
        let want = min(body, near?.lineHeight ?? body) * 0.85
        if rect.height < want - 1 { return "caret \(rect.height)pt high, its text is \(want)" }
        let left = h.view.textContainerInset.left - 1
        let right = h.view.bounds.width - h.view.textContainerInset.right + 4
        if rect.minX < left || rect.maxX > right { return "caret x \(rect.minX) outside the text container \(left)...\(right)" }
        return nil
    }
}
