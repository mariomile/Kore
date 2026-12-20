import XCTest
import UIKit
@testable import Kore_Native

/// Where a typed key's time goes in the two notes that miss their budget
/// (MD-11: a 10,000-character line, MD-12: a 5,000-line note). Runs only
/// with `KoreTypingProfile=1` (`TEST_RUNNER_KoreTypingProfile=1`): it types
/// for several seconds per note so the CI can sample the process meanwhile.
/// Each phase prints its name first, for the sampler to label its samples.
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
        // The phases the sampler follows: as long as a sample takes.
        profile("longline-sampled", raw: String(repeating: "lorem ", count: 1667), at: nil, keys: 1500)
        profile("bignote-sampled", raw: lines, at: mid, keys: 1500)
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
        var should: [Double] = [], edit: [Double] = [], layout: [Double] = [], total: [Double] = []
        for i in 0..<keys {
            let s = i % 7 == 6 ? " " : "x"
            let t0 = DispatchTime.now().uptimeNanoseconds
            let go = h.coordinator.textView(h.view, shouldChangeTextIn: h.view.selectedRange, replacementText: s)
            let t1 = DispatchTime.now().uptimeNanoseconds
            if go { h.view.insertText(s) }
            let t2 = DispatchTime.now().uptimeNanoseconds
            EditorHarness.spin(0)
            h.view.layoutIfNeeded()
            let t3 = DispatchTime.now().uptimeNanoseconds
            should.append(Double(t1 - t0) / 1e6)
            edit.append(Double(t2 - t1) / 1e6)
            layout.append(Double(t3 - t2) / 1e6)
            total.append(Double(t3 - t0) / 1e6)
        }
        for (step, values) in [("should", should), ("edit", edit), ("layout", layout), ("total", total)] {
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
