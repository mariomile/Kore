import UIKit

/// The one keyboard bar every note shares, as only one note has the keyboard.
/// Made once the first note is on screen, so no tap waits for it.
@MainActor
enum NoteBar {
    private static var bar: FormatBar?
    /// The appearance it was made in: another one needs its own colours.
    private static var revision = 0
    private static weak var holder: AnyObject?

    static func makeAhead() {
        current().makeAhead(width: UIScreen.main.bounds.width)
    }

    /// The bar for the note taking the keyboard; its last one lets go of it.
    static func take(for new: AnyObject, onAction: @escaping (FormatBar.Action) -> Void) -> FormatBar {
        let bar = current()
        bar.finish()
        if holder !== new {
            holder = new
            bar.onAction = onAction
            bar.reset()
        }
        return bar
    }

    /// The bar, for the note that has it.
    static func held(by note: AnyObject) -> FormatBar? {
        holder === note ? bar : nil
    }

    private static func current() -> FormatBar {
        if let bar, revision == AppearanceSignal.shared.revision { return bar }
        let new = FormatBar(whole: false)
        bar = new
        holder = nil
        revision = AppearanceSignal.shared.revision
        return new
    }
}
