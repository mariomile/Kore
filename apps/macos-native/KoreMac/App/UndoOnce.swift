import AppKit

/// A change that both ⌘Z and a notice's Undo can take back: it runs once,
/// whichever asks first.
@MainActor
final class UndoOnce {
    private let name: String
    private let work: @MainActor () -> Void
    private weak var manager: UndoManager?
    private var done = false

    init(named name: String, _ work: @escaping @MainActor () -> Void) {
        self.name = name
        self.work = work
    }

    /// Puts it where ⌘Z goes in the main window: a popover's own manager goes when it closes.
    func register() {
        guard !done, let manager = NSApp.mainWindow.flatMap(EditorHistory.reached) else { return }
        self.manager = manager
        // An undo manager does not hold its targets: the step holds itself.
        manager.registerUndo(withTarget: self) { _ in MainActor.assumeIsolated { self.run() } }
        manager.setActionName(name)
    }

    /// Too late to take it back: ⌘Z passes it by.
    func expire() {
        done = true
        manager?.removeAllActions(withTarget: self)
    }

    func run() {
        guard !done else { return }
        done = true
        manager?.removeAllActions(withTarget: self)
        work()
    }
}
