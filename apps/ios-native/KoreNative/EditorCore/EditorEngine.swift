#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Which text engine a note opens with, while there are two: TextKit 2, or
/// Kore's own on TextKit 1 with `-KoreTK1 YES`.
enum EditorEngine {
    /// Read once, at the first note; the tests set it to open either engine.
    /// `KoreTK1=1` in the environment does it too (a test run: xcodebuild
    /// passes `TEST_RUNNER_KoreTK1` on as `KoreTK1`).
    static var usesTextKit1 = UserDefaults.standard.bool(forKey: "KoreTK1")
        || ProcessInfo.processInfo.environment["KoreTK1"] == "1"

    /// The TextKit 1 text system, for a text view or for measuring. The
    /// storage holds the rest: keep it.
    static func stack() -> (storage: NSTextStorage, layout: KoreLayoutManager, container: NSTextContainer) {
        let storage = NSTextStorage()
        let layout = KoreLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        return (storage, layout, container)
    }
}
