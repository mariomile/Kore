import Foundation
import Observation

/// Whether a tab's pages are the ones on screen: a long note behind another
/// tab waits to fill in (`PageFill`). One object for the tab's whole life,
/// which tells the notes itself: a value in the environment that changed with
/// the tab sent every tab change through every text of every page. A view
/// that needs it reads `isFront` and is redrawn alone.
@MainActor @Observable final class TabFront {
    var isFront = true {
        didSet {
            guard isFront != oldValue else { return }
            for fill in fills.allObjects { fill.isActive = isFront }
        }
    }
    private let fills = NSHashTable<PageFill>.weakObjects()

    func add(_ fill: PageFill) {
        fills.add(fill)
        fill.isActive = isFront
    }
}
