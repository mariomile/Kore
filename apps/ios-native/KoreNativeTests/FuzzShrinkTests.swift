import XCTest
@testable import Kore_Native

/// Shrinks fuzz undo leaks to minimal step lists (debugging aid).
@MainActor
final class FuzzShrinkTests: XCTestCase {
    static func str(_ s: Substring) -> String {
        (try? JSONDecoder().decode(String.self, from: Data(s.utf8))) ?? String(s.dropFirst().dropLast())
    }

    static func run(_ op: String, on h: EditorHarness) {
        let n = (h.text as NSString).length
        let clamp = { (i: Int) in EditorFuzzTests.boundary(h.text, max(0, min(i, n))) }
        let ints = { (s: String) -> [Int] in s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) } }
        if op.hasPrefix("type ") { h.type(str(op.dropFirst(5))) }
        else if op == "return" { h.ret() }
        else if op.hasPrefix("backspace ") { h.backspace(Int(op.dropFirst(10)) ?? 1) }
        else if op.hasPrefix("caret ") { h.caret(clamp(Int(op.dropFirst(6)) ?? 0)) }
        else if op.hasPrefix("select {") {
            let close = op.firstIndex(of: "}")!
            let v = ints(String(op[..<close]))
            let a = clamp(v[0]), b = clamp(v[0] + v[1])
            h.select(NSRange(location: a, length: b - a))
            let rest = op[op.index(after: close)...].trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("type ") { h.type(str(Substring(rest).dropFirst(5))) } else { h.backspace() }
        }
        else if op == "tab" { h.tab() }
        else if op == "shift-tab" { h.shiftTab() }
        else if op == "toggle done" { h.command(.toggleDone) }
        else if op == "checklist" { h.command(.checklist) }
        else if op == "bullets" { h.command(.bullets) }
        else if op == "numbers" { h.command(.numbers) }
        else if op.hasPrefix("heading ") { h.command(.heading(Int(op.dropFirst(8)) ?? 1)) }
        else if op.hasPrefix("bold ") || op.hasPrefix("cut ") {
            let v = ints(op); let a = clamp(v[0]), b = clamp(v[1])
            h.select(NSRange(location: min(a, b), length: abs(b - a)))
            if op.hasPrefix("bold") { h.command(.format(.bold)) } else { h.cut() }
        }
        else if op.hasPrefix("paste ") { h.paste(str(op.dropFirst(6))) }
        else if op == "move up" { h.command(.moveUp) }
        else if op == "move down" { h.command(.moveDown) }
    }

    static func leaks(_ original: String, _ ops: [String], caret: Int) -> String? {
        let h = EditorHarness(raw: original, selection: NSRange(location: (original as NSString).length, length: 0))
        defer { h.tearDown() }
        h.caret(min(caret, (original as NSString).length))
        for op in ops { run(op, on: h) }
        var g = 0
        while h.view.undoManager?.canUndo == true, g < 500 { h.undo(); g += 1 }
        return NoteEditor.Coordinator.unseeded(h.text) != NoteEditor.Coordinator.unseeded(original) ? h.text : nil
    }

    func testShrink() {
        let seeds: [UInt64] = (ProcessInfo.processInfo.environment["KORE_SHRINK"] ?? "").split(separator: ",").compactMap { UInt64($0) }
        let fuzz = EditorFuzzTests()
        for seed in seeds {
            var rng = EditorFuzzTests.Rng(state: seed)
            let original = rng.pick(EditorFuzzTests.fixtures)
            let caret = rng.int((original as NSString).length + 1)
            guard let (_, ops) = fuzz.undoAll(seed: seed, original: original, steps: 25) else { print("SHRINK \(seed) no leak"); continue }
            guard Self.leaks(original, ops, caret: caret) != nil else { print("SHRINK \(seed) replay does not leak"); continue }
            var cur = ops
            var chunk = max(1, cur.count / 2)
            while chunk >= 1 {
                var i = 0, removed = false
                while i < cur.count {
                    var trial = cur; trial.removeSubrange(i..<min(cur.count, i + chunk))
                    if Self.leaks(original, trial, caret: caret) != nil { cur = trial; removed = true } else { i += chunk }
                }
                if !removed { chunk /= 2 }
            }
            // Smaller fixture too: try the empty note and "x".
            print("SHRINK \(seed) fixture \(original.debugDescription) caret \(caret) steps \(cur) -> \((Self.leaks(original, cur, caret: caret) ?? "").debugDescription)")
        }
    }
}
