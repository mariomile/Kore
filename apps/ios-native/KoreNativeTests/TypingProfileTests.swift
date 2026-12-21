import XCTest
import UIKit
@testable import Kore_Native

/// Where a typed key's time goes in the two notes that miss their budget
/// (MD-11: a 10,000-character line, MD-12: a 5,000-line note). Runs only
/// with `KoreTypingProfile=1` (`TEST_RUNNER_KoreTypingProfile=1`).
@MainActor
final class TypingProfileTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUpWithError() throws {
        try XCTSkipUnless(env["KoreTypingProfile"] == "1", "a profile run only")
        UserDefaults.standard.set(false, forKey: "editor.defaultBullet")
    }

    override func tearDown() {
        // The simulator keeps defaults between runs: the next suites start clean.
        UserDefaults.standard.removeObject(forKey: "editor.defaultBullet")
        super.tearDown()
    }

    func testWhereAKeyGoes() {
        mark("warmup")
        profile("longline", raw: String(repeating: "lorem ", count: 1667), at: nil, keys: 40)
        let lines = (0..<5000).map { "Line \($0) of a long synthetic note with some words in it." }.joined(separator: "\n") + "\n"
        let mid = (lines as NSString).range(of: "Line 2500 ").location + 10
        profile("bignote", raw: lines, at: mid, keys: 40)
        profile("longline-again", raw: String(repeating: "lorem ", count: 1667), at: nil, keys: 200)
        profile("bignote-again", raw: lines, at: mid, keys: 200)
        mark("done")
    }

    /// Types `keys` keys at `at` (the end when nil) and prints each step's
    /// median and p95: the delegate's check, the edit with its styling, the
    /// layout pass that follows.
    private func profile(_ name: String, raw: String, at: Int?, keys: Int) {
        let h = EditorHarness(raw: raw, selection: NSRange(location: at ?? (raw as NSString).length, length: 0))
        defer { h.tearDown() }
        EditorHarness.spin(0.3)
        mark(name)
        // The styler's own share of the edit, timed around its storage delegate call.
        let timer = StylingTimer(styler: h.coordinator.styler)
        h.view.textStorage.delegate = timer
        defer { h.view.textStorage.delegate = h.coordinator.styler }
        // The styler's steps, summed per key.
        var steps: [String: [Double]] = [:]
        var key: [String: Double] = [:]
        MarkdownStyler.probe = { name, ms in key[name, default: 0] += ms }
        defer { MarkdownStyler.probe = nil }
        var should: [Double] = [], edit: [Double] = [], layout: [Double] = [], total: [Double] = [], styling: [Double] = [], didChange: [Double] = []
        for i in 0..<keys {
            let s = i % 7 == 6 ? " " : "x"
            let t0 = DispatchTime.now().uptimeNanoseconds
            let go = h.coordinator.textView(h.view, shouldChangeTextIn: h.view.selectedRange, replacementText: s)
            let t1 = DispatchTime.now().uptimeNanoseconds
            timer.ms = 0
            if go { h.view.insertText(s) }
            let t2 = DispatchTime.now().uptimeNanoseconds
            styling.append(timer.ms)
            for (name, ms) in key { steps[name, default: []].append(ms) }
            key = [:]
            // What the delegate does after an edit, timed by calling it once more.
            let d0 = DispatchTime.now().uptimeNanoseconds
            h.coordinator.textViewDidChange(h.view)
            didChange.append(Double(DispatchTime.now().uptimeNanoseconds - d0) / 1e6)
            EditorHarness.spin(0)
            h.view.layoutIfNeeded()
            let t3 = DispatchTime.now().uptimeNanoseconds
            should.append(Double(t1 - t0) / 1e6)
            edit.append(Double(t2 - t1) / 1e6)
            let extra = didChange.last! * 1e6
            layout.append(max(0, Double(t3 - t2) - extra) / 1e6)
            total.append(max(0, Double(t3 - t0) - extra) / 1e6)
        }
        let styled = steps.sorted { $0.key < $1.key }.map { ("styling." + $0.key, $0.value) }
        for (step, values) in [("should", should), ("edit", edit), ("styling", styling)] + styled + [("didChange", didChange), ("layout", layout), ("total", total)] {
            let sorted = values.sorted()
            let median = sorted[sorted.count / 2], p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
            print(String(format: "[typing-profile] %@ %@ median %.2f p95 %.2f max %.2f", name, step, median, p95, sorted.last ?? 0))
        }
    }

    private func mark(_ phase: String) {
        print("[typing-profile] phase \(phase)")
        fflush(stdout)
    }
}

/// Forwards the storage's delegate calls to the styler, timing the one that styles.
private final class StylingTimer: NSObject, NSTextStorageDelegate {
    let styler: MarkdownStyler
    var ms: Double = 0
    init(styler: MarkdownStyler) { self.styler = styler }

    func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorage.EditActions, range editedRange: NSRange, changeInLength delta: Int) {
        styler.textStorage(textStorage, willProcessEditing: editedMask, range: editedRange, changeInLength: delta)
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorage.EditActions, range editedRange: NSRange, changeInLength delta: Int) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        styler.textStorage(textStorage, didProcessEditing: editedMask, range: editedRange, changeInLength: delta)
        ms += Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
    }
}
