import UIKit

/// A probe, never to be joined: who moves the page after a long Indent.
@MainActor
enum PageProbe {
    static var isOn = false
    /// The cure: UIKit's scroll to the caret is dropped while the page is kept.
    static var drops = true
    static func log(_ line: @autoclosure () -> String) {
        guard isOn else { return }
        print("page: \(line())")
    }
}
